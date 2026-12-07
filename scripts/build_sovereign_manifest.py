#!/usr/bin/env python3
#
# SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
# SPDX-License-Identifier: Apache-2.0
#
# Rewrites a cloned crDroid 17.0 manifest directory (`android`) into a 100%
# sovereign, self-hosted manifest owned by `--github-user`:
#   1. Adds `<remote name="mygithub" fetch="https://github.com/<USER>/" ... />`
#   2. Generates `snippets/waffle_own.xml` for all 13 OnePlus 12 (`waffle` /
#      `sm8650` / `vendor/extra`) repositories hosted on `<USER>`'s GitHub
#      and includes it from `default.xml`
#   3. Rewrites every mirrored repository in `snippets/crdroid.xml` (and
#      `snippets/lineage.xml` if mirrored) to `remote="mygithub"`
#   4. Pins every remaining non-mirrored repository in `snippets/crdroid.xml`
#      and `snippets/lineage.xml` to its exact 40-character Git commit SHA
#      (`revision="<sha>" upstream="refs/heads/<branch>"`) so upstream force-
#      pushes, thermal throttling commits, or property changes can NEVER alter
#      future `repo sync` builds.
#

import argparse
import concurrent.futures
import os
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

SHA1_RE = re.compile(r"^[0-9a-f]{40}$")

WAFFLE_OWN_PROJECTS = [
    # (path, repo_name_on_mygithub, clone_depth_one)
    ("device/oneplus/waffle", "android_device_oneplus_waffle", False),
    ("device/oneplus/sm8650-common", "android_device_oneplus_sm8650-common", False),
    ("kernel/oneplus/sm8650", "android_kernel_oneplus_sm8650", True),
    ("kernel/oneplus/sm8650-devicetrees", "android_kernel_oneplus_sm8650-devicetrees", False),
    ("kernel/oneplus/sm8650-modules", "android_kernel_oneplus_sm8650-modules", True),
    ("hardware/oplus", "android_hardware_oplus", False),
    ("hardware/pixelworks/interfaces", "android_hardware_pixelworks_interfaces", False),
    ("packages/apps/LunarisDolby", "android_packages_apps_LunarisDolby", False),
    ("vendor/oneplus/dolby", "proprietary_vendor_oneplus_dolby", False),
    ("vendor/oneplus/ir", "proprietary_vendor_oneplus_ir", False),
    ("vendor/oneplus/waffle", "proprietary_vendor_oneplus_waffle", True),
    ("vendor/oneplus/sm8650-common", "proprietary_vendor_oneplus_sm8650-common", True),
    ("vendor/extra", "android_vendor_extra_waffle", False),
]


def indent_xml(elem, level=0):
    i = "\n" + "  " * level
    if len(elem):
        if not elem.text or not elem.text.strip():
            elem.text = i + "  "
        if not elem.tail or not elem.tail.strip():
            elem.tail = i
        for child in elem:
            indent_xml(child, level + 1)
        if not child.tail or not child.tail.strip():
            child.tail = i
    else:
        if level and (not elem.tail or not elem.tail.strip()):
            elem.tail = i


def write_xml(root, out_path):
    indent_xml(root)
    xml_bytes = ET.tostring(root, encoding="utf-8")
    with open(out_path, "wb") as f:
        f.write(b'<?xml version="1.0" encoding="UTF-8"?>\n')
        f.write(xml_bytes)
        f.write(b"\n")


def parse_remotes(default_root):
    remotes = {}
    default_remote = None
    default_rev = None

    for rem in default_root.findall("remote"):
        rname = rem.attrib["name"]
        remotes[rname] = {
            "fetch": rem.attrib.get("fetch", ""),
            "revision": rem.attrib.get("revision", ""),
        }

    def_el = default_root.find("default")
    if def_el is not None:
        default_remote = def_el.attrib.get("remote")
        default_rev = def_el.attrib.get("revision")

    return remotes, default_remote, default_rev


def resolve_git_url_and_branch(proj_el, remotes, default_remote, default_rev):
    rem_name = proj_el.attrib.get("remote") or default_remote
    rem = remotes.get(rem_name, {})
    fetch = rem.get("fetch", "https://github.com/")
    if fetch == "..":
        fetch = "https://github.com/"
    if not fetch.endswith("/"):
        fetch += "/"

    repo_name = proj_el.attrib["name"]
    url = fetch + repo_name
    if not url.endswith(".git"):
        url += ".git"

    rev = (
        proj_el.attrib.get("revision")
        or rem.get("revision")
        or default_rev
        or "refs/heads/lineage-24.0"
    )
    return url, rev


def ls_remote_sha(task):
    key, url, rev = task
    if SHA1_RE.match(rev) or rev.startswith("refs/tags/"):
        return key, rev, None

    branch = rev
    if branch.startswith("refs/heads/"):
        ref = branch
    else:
        ref = f"refs/heads/{branch}"

    for attempt in range(3):
        try:
            out = subprocess.check_output(
                ["git", "ls-remote", url, ref],
                stderr=subprocess.PIPE,
                timeout=30,
            ).decode("utf-8", errors="replace")
            for line in out.splitlines():
                parts = line.split()
                if len(parts) >= 2 and SHA1_RE.match(parts[0]):
                    return key, parts[0], ref
        except Exception as exc:
            if attempt == 2:
                raise RuntimeError(f"git ls-remote failed for {url} ({ref}): {exc}") from exc
    raise RuntimeError(f"Could not resolve ref {ref} in {url}")


def main():
    ap = argparse.ArgumentParser(description="Generate sovereign crDroid 17.0 manifest.")
    ap.add_argument("--manifest-dir", required=True, help="Path to cloned android manifest repo")
    ap.add_argument("--github-user", required=True, help="Owner GitHub username")
    ap.add_argument(
        "--mirrored-list",
        required=True,
        help="Text file with lines: <target_path>|<mygithub_repo_name>",
    )
    ap.add_argument(
        "--pin-remaining",
        action="store_true",
        help="Lock all non-mirrored crdroid.xml & lineage.xml repos to exact 40-char commit SHAs",
    )
    args = ap.parse_args()

    mdir = os.path.abspath(args.manifest_dir)
    default_xml_path = os.path.join(mdir, "default.xml")
    crdroid_xml_path = os.path.join(mdir, "snippets", "crdroid.xml")
    lineage_xml_path = os.path.join(mdir, "snippets", "lineage.xml")
    waffle_xml_path = os.path.join(mdir, "snippets", "waffle_own.xml")

    for p in (default_xml_path, crdroid_xml_path, lineage_xml_path):
        if not os.path.isfile(p):
            sys.exit(f"ERROR: Missing expected manifest file: {p}")

    mirrored = {}
    with open(args.mirrored_list, "r", encoding="utf-8") as f:
        for raw in f:
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            tpath, rname = line.split("|", 1)
            mirrored[tpath.strip("/")] = rname.strip()

    # Always point the manifest project itself (`path="android"`) to `<USER>/android`
    mirrored["android"] = "android"

    default_tree = ET.parse(default_xml_path)
    default_root = default_tree.getroot()
    crdroid_tree = ET.parse(crdroid_xml_path)
    crdroid_root = crdroid_tree.getroot()
    lineage_tree = ET.parse(lineage_xml_path)
    lineage_root = lineage_tree.getroot()

    # Collect remotes from default.xml + snippets
    remotes, default_remote, default_rev = parse_remotes(default_root)
    for snippet_root in (crdroid_root, lineage_root):
        sub_rem, _, _ = parse_remotes(snippet_root)
        remotes.update(sub_rem)

    # 1. Make `github` remote explicit and add `mygithub` remote to default.xml
    for r in default_root.findall("remote"):
        if r.attrib.get("name") == "github" and r.attrib.get("fetch") == "..":
            r.attrib["fetch"] = "https://github.com/"
    existing_my = [
        r for r in default_root.findall("remote") if r.attrib.get("name") == "mygithub"
    ]
    for r in existing_my:
        default_root.remove(r)

    my_rem = ET.Element(
        "remote",
        attrib={
            "name": "mygithub",
            "fetch": f"https://github.com/{args.github_user}/",
            "revision": "refs/heads/17.0",
        },
    )
    default_root.insert(0, my_rem)

    # 2. Build snippets/waffle_own.xml
    waffle_root = ET.Element("manifest")
    waffle_paths = set()
    for tpath, rname, shallow in WAFFLE_OWN_PROJECTS:
        waffle_paths.add(tpath)
        actual_repo = mirrored.get(tpath, rname)
        attrib = {
            "path": tpath,
            "name": actual_repo,
            "remote": "mygithub",
            "revision": "refs/heads/17.0",
        }
        if shallow:
            attrib["clone-depth"] = "1"
        waffle_root.append(ET.Element("project", attrib=attrib))

    write_xml(waffle_root, waffle_xml_path)

    # Ensure `<include name="snippets/waffle_own.xml" />` is in default.xml
    has_inc = any(
        inc.attrib.get("name") == "snippets/waffle_own.xml"
        for inc in default_root.findall("include")
    )
    if not has_inc:
        default_root.append(ET.Element("include", attrib={"name": "snippets/waffle_own.xml"}))

    # 3. Rewrite mirrored projects & optionally SHA-pin remaining projects
    pin_tasks = []
    proj_lookup = {}

    for tag_label, sroot in (("crdroid", crdroid_root), ("lineage", lineage_root)):
        for idx, proj in enumerate(list(sroot.findall("project"))):
            p_path = (proj.attrib.get("path") or proj.attrib["name"]).strip("/")
            if p_path in waffle_paths:
                # Avoid any duplicate path if upstream ever adds a waffle repo
                sroot.remove(proj)
                continue

            if p_path in mirrored:
                proj.attrib["name"] = mirrored[p_path]
                proj.attrib["remote"] = "mygithub"
                proj.attrib["revision"] = "refs/heads/17.0"
                proj.attrib.pop("upstream", None)
            elif args.pin_remaining:
                url, rev = resolve_git_url_and_branch(proj, remotes, default_remote, default_rev)
                key = f"{tag_label}:{idx}:{p_path}"
                proj_lookup[key] = proj
                pin_tasks.append((key, url, rev))

    if pin_tasks:
        print(f"[manifest] Locking {len(pin_tasks)} upstream repos to immutable 40-char commit SHAs...")
        with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
            for key, sha, upstream_ref in pool.map(ls_remote_sha, pin_tasks):
                proj = proj_lookup[key]
                proj.attrib["revision"] = sha
                if upstream_ref:
                    proj.attrib["upstream"] = upstream_ref

    write_xml(default_root, default_xml_path)
    write_xml(crdroid_root, crdroid_xml_path)
    write_xml(lineage_root, lineage_xml_path)

    # 4. Final strict verification: parse all XMLs and ensure 0 duplicate paths
    seen_paths = {}
    for rel_xml in (
        "default.xml",
        "snippets/lineage.xml",
        "snippets/crdroid.xml",
        "snippets/waffle_own.xml",
    ):
        full_xml = os.path.join(mdir, rel_xml)
        root = ET.parse(full_xml).getroot()
        for proj in root.findall("project"):
            p_path = (proj.attrib.get("path") or proj.attrib["name"]).strip("/")
            if p_path in seen_paths:
                sys.exit(
                    f"ERROR: Duplicate project path '{p_path}' in {rel_xml} and {seen_paths[p_path]}"
                )
            seen_paths[p_path] = rel_xml

    print(
        f"[manifest] SUCCESS: Verified {len(seen_paths)} unique projects across sovereign manifest "
        f"(owner: https://github.com/{args.github_user}/)."
    )


if __name__ == "__main__":
    main()

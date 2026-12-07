#!/usr/bin/env bash
#
# SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
# SPDX-License-Identifier: Apache-2.0
#
# Turnkey "My ROM, My Rules" GitHub Sovereignty Bootstrapper for OnePlus 12 (waffle).
#
# Creates standalone, independent repositories (NOT GitHub forks) under YOUR
# personal GitHub account, cleans out upstream maintainer hooks (`crdroid.dependencies`,
# `persist.sys.horae.enable=1`), uploads Git LFS binaries, and generates your own
# sovereign root manifest repository (`https://github.com/<YOUR_USER>/android.git`)
# with every remaining AOSP/LineageOS repo cryptographically pinned to exact
# 40-character Git commit SHAs.
#
# Usage:
#   ./scripts/bootstrap-own-github.sh [options]
#
# Options:
#   --github-user <USER>   Your GitHub username (auto-detected via `gh` if omitted)
#   --all-crdroid          Mirror ALL 64 crDroid repos onto your GitHub (default
#                          mirrors all 13 waffle/sm8650/extra repos + 11 core
#                          crDroid framework/vendor/settings repos + SHA-locks rest)
#   --public               Create public GitHub repositories (default)
#   --private              Create private GitHub repositories
#   --work-dir <DIR>       Temporary staging directory (default: /tmp/waffle_sovereign)
#   --force                Re-snapshot and force-push even if `17.0` already exists
#   --help                 Show this help message
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXTRA_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

GH_USER=""
ALL_CRDROID="0"
VISIBILITY="--public"
WORK_DIR="/tmp/waffle_sovereign"
FORCE_PUSH="0"

usage() {
    sed -n '15,28p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
    case "$1" in
        --github-user)
            GH_USER="${2:-}"
            shift 2
            ;;
        --all-crdroid)
            ALL_CRDROID="1"
            shift
            ;;
        --public)
            VISIBILITY="--public"
            shift
            ;;
        --private)
            VISIBILITY="--private"
            shift
            ;;
        --work-dir)
            WORK_DIR="${2:-}"
            shift 2
            ;;
        --force)
            FORCE_PUSH="1"
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "ERROR: Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

echo "===================================================================="
echo " Waffle 'My ROM, My Rules' -- Sovereign GitHub Setup"
echo "===================================================================="

# ---------------------------------------------------------------------------
# 1. Rootless auto-setup for `gh` & `git-lfs` (works on ServerHive without sudo!)
# ---------------------------------------------------------------------------
mkdir -p "${HOME}/.local/bin"
export PATH="${HOME}/.local/bin:${PATH}"
if [ -f "${HOME}/.bashrc" ] && ! grep -q '\.local/bin' "${HOME}/.bashrc"; then
    echo 'export PATH="$HOME/.local/bin:$PATH"' >> "${HOME}/.bashrc"
fi

if ! command -v gh >/dev/null 2>&1; then
    echo "[setup] Installing GitHub CLI (gh) locally into ~/.local/bin (no sudo required)..."
    GH_TMP="$(mktemp -d)"
    GH_URL="$(python3 -c 'import urllib.request,json; r=json.loads(urllib.request.urlopen(urllib.request.Request("https://api.github.com/repos/cli/cli/releases/latest",headers={"User-Agent":"curl/8.0"}),timeout=20).read().decode()); print([a["browser_download_url"] for a in r["assets"] if a["name"].endswith("_linux_amd64.tar.gz")][0])')"
    curl -fsSL "${GH_URL}" -o "${GH_TMP}/gh.tar.gz"
    tar -xzf "${GH_TMP}/gh.tar.gz" -C "${GH_TMP}"
    cp -f "${GH_TMP}"/gh_*_linux_amd64/bin/gh "${HOME}/.local/bin/gh"
    chmod +x "${HOME}/.local/bin/gh"
    rm -rf "${GH_TMP}"
fi

if ! command -v git-lfs >/dev/null 2>&1; then
    echo "[setup] Installing Git LFS locally into ~/.local/bin (no sudo required)..."
    LFS_TMP="$(mktemp -d)"
    curl -fsSL "https://github.com/git-lfs/git-lfs/releases/download/v3.5.1/git-lfs-linux-amd64-v3.5.1.tar.gz" -o "${LFS_TMP}/lfs.tar.gz"
    tar -xzf "${LFS_TMP}/lfs.tar.gz" -C "${LFS_TMP}"
    cp -f "${LFS_TMP}"/git-lfs-3.5.1/git-lfs "${HOME}/.local/bin/git-lfs"
    chmod +x "${HOME}/.local/bin/git-lfs"
    rm -rf "${LFS_TMP}"
fi

for cmd in git git-lfs python3 gh; do
    if ! command -v "${cmd}" >/dev/null 2>&1; then
        echo "ERROR: Required command '${cmd}' is not installed." >&2
        exit 1
    fi
done

if ! gh auth status >/dev/null 2>&1; then
    if [ -t 0 ]; then
        echo "[setup] Launching GitHub login (choose HTTPS -> Yes -> Login with a web browser)..."
        gh auth login --hostname github.com --git-protocol https
    else
        echo "ERROR: GitHub CLI ('gh') is not logged in yet." >&2
        echo "       Run this once first:  gh auth login --hostname github.com --git-protocol https" >&2
        exit 1
    fi
fi

DETECTED_USER="$(gh api user --jq .login)"
if [ -z "${GH_USER}" ]; then
    GH_USER="${DETECTED_USER}"
fi

echo " GitHub Account  : https://github.com/${GH_USER}"
echo " Repo Visibility : ${VISIBILITY#--}"
if [ "${ALL_CRDROID}" = "1" ]; then
    echo " Mirror Scope    : FULL (all 13 waffle repos + ALL 64 crDroid repos + root manifest)"
else
    echo " Mirror Scope    : CORE+WAFFLE (all 13 waffle repos + 11 core crDroid repos + SHA-locked manifest)"
fi
echo " Staging Folder  : ${WORK_DIR}"
echo "===================================================================="

# Wire `gh` credentials into `git` and activate `git-lfs` filters globally
gh auth setup-git
git lfs install >/dev/null
git config --global http.postBuffer 524288000
git config --global lfs.activitytimeout 300

retry_cmd() {
    local n=1
    local max=3
    until "$@"; do
        if [ "${n}" -ge "${max}" ]; then
            echo "ERROR: Command failed after ${max} attempts: $*" >&2
            return 1
        fi
        echo "    [Retry ${n}/${max}] Network hiccup, retrying in $((n * 5))s..."
        sleep $((n * 5))
        n=$((n + 1))
    done
}

if [ -z "$(git config --global user.name || true)" ]; then
    git config --global user.name "${GH_USER}"
fi
if [ -z "$(git config --global user.email || true)" ]; then
    git config --global user.email "${GH_USER}@users.noreply.github.com"
fi

mkdir -p "${WORK_DIR}"
MIRRORED_LIST="${WORK_DIR}/mirrored_projects.txt"
: > "${MIRRORED_LIST}"

ensure_gh_repo() {
    local repo_name="$1"
    local desc="$2"
    if ! gh repo view "${GH_USER}/${repo_name}" >/dev/null 2>&1; then
        echo "  -> Creating standalone GitHub repo: ${GH_USER}/${repo_name} (${VISIBILITY#--})"
        retry_cmd gh repo create "${GH_USER}/${repo_name}" "${VISIBILITY}" --description "${desc}" >/dev/null
        sleep 2
    fi
}

set_default_branch_17() {
    local repo_name="$1"
    gh api -X PATCH "repos/${GH_USER}/${repo_name}" -f default_branch="17.0" >/dev/null 2>&1 || true
}

remote_has_17() {
    local repo_name="$1"
    git ls-remote --exit-code -h "https://github.com/${GH_USER}/${repo_name}.git" "refs/heads/17.0" >/dev/null 2>&1
}

# ---------------------------------------------------------------------------
# 2. Push `android_vendor_extra_waffle` (`vendor/extra`) to YOUR GitHub
# ---------------------------------------------------------------------------
echo ""
echo "[1/4] Publishing vendor/extra -> https://github.com/${GH_USER}/android_vendor_extra_waffle ..."
ensure_gh_repo "android_vendor_extra_waffle" "Waffle My ROM My Rules (120Hz Lock + Unthrottled Thermal Engine)"

if [ "${FORCE_PUSH}" = "0" ] && remote_has_17 "android_vendor_extra_waffle"; then
    echo "  -> [OK] Branch 17.0 already exists on ${GH_USER}/android_vendor_extra_waffle (use --force to overwrite)"
else
    git -C "${EXTRA_ROOT}" push -f "https://github.com/${GH_USER}/android_vendor_extra_waffle.git" \
        HEAD:refs/heads/17.0 HEAD:refs/heads/lineage-24.0
    set_default_branch_17 "android_vendor_extra_waffle"
    echo "  -> [DONE] Pushed android_vendor_extra_waffle (branches 17.0 & lineage-24.0)"
fi
echo "vendor/extra|android_vendor_extra_waffle" >> "${MIRRORED_LIST}"

# ---------------------------------------------------------------------------
# Helper: Clone upstream tip, clean upstream hooks, create parentless 1-commit
# snapshot on branch `17.0`, upload LFS binaries, and push to YOUR GitHub.
# ---------------------------------------------------------------------------
mirror_standalone_repo() {
    local target_path="$1"
    local src_url="$2"
    local src_branch="$3"
    local dst_repo="$4"
    local desc="$5"

    echo ""
    echo "  * [${target_path}] -> ${GH_USER}/${dst_repo}"

    if [ "${FORCE_PUSH}" = "0" ] && remote_has_17 "${dst_repo}"; then
        echo "    [SKIP] Already hosted on ${GH_USER}/${dst_repo} (branch 17.0 present)"
        echo "${target_path}|${dst_repo}" >> "${MIRRORED_LIST}"
        return 0
    fi

    ensure_gh_repo "${dst_repo}" "${desc}"

    local stage="${WORK_DIR}/stage_${dst_repo}"
    rm -rf "${stage}"

    echo "    Cloning upstream snapshot (${src_url} @ ${src_branch})..."
    retry_cmd bash -c "rm -rf '${stage}' && git clone --quiet --depth=1 --branch '${src_branch}' '${src_url}' '${stage}'"

    if [ -f "${stage}/.gitattributes" ] && grep -q "filter=lfs" "${stage}/.gitattributes"; then
        echo "    Pulling Git LFS binary blobs..."
        retry_cmd git -C "${stage}" lfs pull
    fi

    # Sovereign device-tree cleanups:
    # 1) Strip `crdroid.dependencies` to `[]` so `roomservice.py` never phones home
    if [ -f "${stage}/crdroid.dependencies" ]; then
        printf '[]\n' > "${stage}/crdroid.dependencies"
        echo "    Cleaned crdroid.dependencies -> [] (100% offline roomservice)"
    fi
    if [ -f "${stage}/lineage.dependencies" ]; then
        printf '[]\n' > "${stage}/lineage.dependencies"
    fi

    # 2) Flip `persist.sys.horae.enable=1` -> `0` directly in sm8650-common source
    if [ "${target_path}" = "device/oneplus/sm8650-common" ] && [ -f "${stage}/properties/system_ext.prop" ]; then
        sed -i 's/^persist\.sys\.horae\.enable=1$/persist.sys.horae.enable=0/' "${stage}/properties/system_ext.prop"
        echo "    Disabled OnePlus horae directly in sm8650-common/properties/system_ext.prop"
    fi

    # 3) Safeguard against GitHub's 100 MiB non-LFS file limit on any repo
    local tracked_new_lfs="0"
    while IFS= read -r -d '' bigfile; do
        local rel="${bigfile#${stage}/}"
        if ! git -C "${stage}" check-attr filter -- "${rel}" | grep -q "filter: lfs"; then
            echo "    Auto-tracking >95 MiB file via Git LFS: ${rel}"
            git -C "${stage}" lfs track "${rel}" >/dev/null
            git -C "${stage}" rm --cached --quiet -- "${rel}" || true
            tracked_new_lfs="1"
        fi
    done < <(find "${stage}" -not -path "${stage}/.git*" -type f -size +95M -print0)

    git -C "${stage}" add -A
    local tree_oid
    tree_oid="$(git -C "${stage}" write-tree)"
    local root_commit
    root_commit="$(git -C "${stage}" commit-tree "${tree_oid}" -m "Sovereign crDroid 17.0 baseline (${dst_repo})")"

    git -C "${stage}" checkout --quiet -B 17.0 "${root_commit}"
    rm -f "${stage}/.git/shallow"
    git -C "${stage}" remote remove origin
    git -C "${stage}" remote add origin "https://github.com/${GH_USER}/${dst_repo}.git"

    if { [ -f "${stage}/.gitattributes" ] && grep -q "filter=lfs" "${stage}/.gitattributes"; } || [ "${tracked_new_lfs}" = "1" ]; then
        echo "    Uploading Git LFS objects to ${GH_USER}/${dst_repo}..."
        retry_cmd git -C "${stage}" lfs push --all origin 17.0
    fi

    echo "    Pushing clean standalone branch 17.0..."
    retry_cmd git -C "${stage}" push --quiet -f -u origin refs/heads/17.0:refs/heads/17.0
    set_default_branch_17 "${dst_repo}"

    rm -rf "${stage}"
    echo "${target_path}|${dst_repo}" >> "${MIRRORED_LIST}"
    echo "    [DONE] https://github.com/${GH_USER}/${dst_repo} (branch 17.0)"
}

# ---------------------------------------------------------------------------
# 3. Mirror all 12 OnePlus 12 (`waffle` / `sm8650`) Device/Kernel/Vendor Repos
# ---------------------------------------------------------------------------
echo ""
echo "[2/4] Mirroring all 12 OnePlus 12 (waffle / sm8650) repositories to ${GH_USER}..."

WAFFLE_REPOS=(
    "device/oneplus/waffle|https://github.com/crdroidandroid/android_device_oneplus_waffle.git|17.0|android_device_oneplus_waffle"
    "device/oneplus/sm8650-common|https://github.com/crdroidandroid/android_device_oneplus_sm8650-common.git|17.0|android_device_oneplus_sm8650-common"
    "kernel/oneplus/sm8650|https://github.com/crdroidandroid/android_kernel_oneplus_sm8650.git|17.0|android_kernel_oneplus_sm8650"
    "kernel/oneplus/sm8650-devicetrees|https://github.com/crdroidandroid/android_kernel_oneplus_sm8650-devicetrees.git|17.0|android_kernel_oneplus_sm8650-devicetrees"
    "kernel/oneplus/sm8650-modules|https://github.com/crdroidandroid/android_kernel_oneplus_sm8650-modules.git|17.0|android_kernel_oneplus_sm8650-modules"
    "hardware/oplus|https://github.com/crdroidandroid/android_hardware_oplus.git|17.0|android_hardware_oplus"
    "hardware/pixelworks/interfaces|https://github.com/LineageOS/android_hardware_pixelworks_interfaces.git|lineage-24.0|android_hardware_pixelworks_interfaces"
    "packages/apps/LunarisDolby|https://github.com/crdroidandroid/android_packages_apps_LunarisDolby.git|17.0|android_packages_apps_LunarisDolby"
    "vendor/oneplus/dolby|https://gitlab.com/crdroidandroid/proprietary_vendor_oneplus_dolby.git|17.0|proprietary_vendor_oneplus_dolby"
    "vendor/oneplus/ir|https://gitlab.com/crdroidandroid/proprietary_vendor_oneplus_ir.git|17.0|proprietary_vendor_oneplus_ir"
    "vendor/oneplus/waffle|https://github.com/TheMuppets/proprietary_vendor_oneplus_waffle.git|lineage-24.0|proprietary_vendor_oneplus_waffle"
    "vendor/oneplus/sm8650-common|https://github.com/TheMuppets/proprietary_vendor_oneplus_sm8650-common.git|lineage-24.0|proprietary_vendor_oneplus_sm8650-common"
)

for entry in "${WAFFLE_REPOS[@]}"; do
    IFS='|' read -r tpath surl sbranch drepo <<< "${entry}"
    mirror_standalone_repo "${tpath}" "${surl}" "${sbranch}" "${drepo}" "Sovereign Waffle crDroid 17.0 (${tpath})"
done

# ---------------------------------------------------------------------------
# 4. Mirror Core (or ALL 64) crDroid OS Repositories to YOUR GitHub
# ---------------------------------------------------------------------------
echo ""
echo "[3/4] Preparing crDroid OS repositories & manifest template..."

MANIFEST_STAGE="${WORK_DIR}/android_manifest"
rm -rf "${MANIFEST_STAGE}"
git clone --quiet --depth=1 --branch 17.0 "https://github.com/crdroidandroid/android.git" "${MANIFEST_STAGE}"

if [ "${ALL_CRDROID}" = "1" ]; then
    mapfile -t CR_ENTRIES < <(python3 - "${MANIFEST_STAGE}/snippets/crdroid.xml" << 'PY'
import sys, xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
for p in root.findall("project"):
    path = p.attrib["path"]
    if path == "android":
        continue
    name = p.attrib["name"]
    rem = p.attrib.get("remote", "crdroid")
    host = "https://gitlab.com/" if rem == "crdroid-gitlab" else "https://github.com/"
    short_repo = name.split("/")[-1]
    rev = p.attrib.get("revision", "17.0").replace("refs/heads/", "")
    print(f"{path}|{host}{name}.git|{rev}|{short_repo}")
PY
)
else
    CR_ENTRIES=(
        "vendor/lineage|https://github.com/crdroidandroid/android_vendor_crdroid.git|17.0|android_vendor_crdroid"
        "build/make|https://github.com/crdroidandroid/android_build.git|17.0|android_build"
        "build/soong|https://github.com/crdroidandroid/android_build_soong.git|17.0|android_build_soong"
        "device/lineage/sepolicy|https://github.com/crdroidandroid/android_device_crdroid_sepolicy.git|17.0|android_device_crdroid_sepolicy"
        "frameworks/base|https://github.com/crdroidandroid/android_frameworks_base.git|17.0|android_frameworks_base"
        "frameworks/native|https://github.com/crdroidandroid/android_frameworks_native.git|17.0|android_frameworks_native"
        "packages/apps/Settings|https://github.com/crdroidandroid/android_packages_apps_Settings.git|17.0|android_packages_apps_Settings"
        "packages/apps/crDroidSettings|https://github.com/crdroidandroid/android_packages_apps_crDroidSettings.git|17.0|android_packages_apps_crDroidSettings"
        "packages/apps/GameSpace|https://github.com/crdroidandroid/android_packages_apps_GameSpace.git|17.0|android_packages_apps_GameSpace"
        "packages/apps/LineageParts|https://github.com/crdroidandroid/android_packages_apps_LineageParts.git|17.0|android_packages_apps_LineageParts"
        "vendor/addons|https://github.com/crdroidandroid/android_vendor_addons.git|17.0|android_vendor_addons"
    )
fi

for entry in "${CR_ENTRIES[@]}"; do
    IFS='|' read -r tpath surl sbranch drepo <<< "${entry}"
    mirror_standalone_repo "${tpath}" "${surl}" "${sbranch}" "${drepo}" "Sovereign crDroid 17.0 (${tpath})"
done

# ---------------------------------------------------------------------------
# 5. Generate & Push Your Sovereign Root Manifest (`<YOUR_USER>/android`)
# ---------------------------------------------------------------------------
echo ""
echo "[4/4] Building & publishing sovereign root manifest -> https://github.com/${GH_USER}/android ..."

python3 "${SCRIPT_DIR}/build_sovereign_manifest.py" \
    --manifest-dir "${MANIFEST_STAGE}" \
    --github-user "${GH_USER}" \
    --mirrored-list "${MIRRORED_LIST}" \
    --pin-remaining

ensure_gh_repo "android" "Sovereign crDroid 17.0 Manifest for OnePlus 12 (waffle) -- My ROM, My Rules"

git -C "${MANIFEST_STAGE}" add -A
M_TREE="$(git -C "${MANIFEST_STAGE}" write-tree)"
M_COMMIT="$(git -C "${MANIFEST_STAGE}" commit-tree "${M_TREE}" -m "Sovereign crDroid 17.0 manifest for ${GH_USER} (SHA-locked + self-hosted waffle)")"
git -C "${MANIFEST_STAGE}" checkout --quiet -B 17.0 "${M_COMMIT}"
rm -f "${MANIFEST_STAGE}/.git/shallow"
git -C "${MANIFEST_STAGE}" remote remove origin
git -C "${MANIFEST_STAGE}" remote add origin "https://github.com/${GH_USER}/android.git"
git -C "${MANIFEST_STAGE}" push --quiet -f -u origin refs/heads/17.0:refs/heads/17.0
set_default_branch_17 "android"

echo ""
echo "===================================================================="
echo " SOVEREIGN GITHUB SETUP COMPLETE!"
echo "===================================================================="
echo " All of your repositories + root manifest now live independently at:"
echo "   https://github.com/${GH_USER}/android (branch: 17.0)"
echo ""
echo " To sync and build your 100% independent crDroid 17.0 ROM on ANY PC:"
echo "   mkdir -p ~/crdroid && cd ~/crdroid"
echo "   repo init -u https://github.com/${GH_USER}/android.git -b 17.0 --git-lfs --depth=1"
echo "   repo sync -c --force-sync --optimized-fetch --no-tags --no-clone-bundle --prune -j8"
echo "   repo forall -g lfs -c 'git lfs pull'"
echo "   ./vendor/extra/scripts/verify-rom-tree.sh"
echo "   source build/envsetup.sh && brunch waffle"
echo "===================================================================="

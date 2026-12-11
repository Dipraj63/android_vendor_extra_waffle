/*
 * SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
 * SPDX-License-Identifier: Apache-2.0
 */

#define LOG_TAG "waffle_thermal_hal"

#include "WaffleThermal.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <dirent.h>
#include <fstream>
#include <limits>

#include <android-base/logging.h>

namespace aidl::android::hardware::thermal::impl::waffle {

using ndk::ScopedAStatus;

namespace {

constexpr float kNaN = std::numeric_limits<float>::quiet_NaN();
constexpr size_t kThrottlingSeverityCount = 7;  // NONE..SHUTDOWN

bool startsWith(const std::string& str, const std::string& prefix) {
    return str.size() >= prefix.size() && str.compare(0, prefix.size(), prefix) == 0;
}

std::string readTrimmedLine(const std::string& path) {
    std::ifstream ifs(path);
    if (!ifs.is_open()) {
        return "";
    }
    std::string line;
    std::getline(ifs, line);
    while (!line.empty() && (line.back() == '\n' || line.back() == '\r' || line.back() == ' ')) {
        line.pop_back();
    }
    return line;
}

bool sameBinderInterface(const std::shared_ptr<::ndk::ICInterface>& left,
                         const std::shared_ptr<::ndk::ICInterface>& right) {
    if (left == nullptr || right == nullptr || !left->isRemote() || !right->isRemote()) {
        return left == right;
    }
    return left->asBinder() == right->asBinder();
}

std::vector<float> makeColdThresholds() {
    return std::vector<float>(kThrottlingSeverityCount, kNaN);
}

// Unthrottled SKIN thresholds (120-150C):
// Keeps `ThermalManagerService` status permanently at `NONE (0)`, prevents
// `SkinThermalStatusObserver` from ever voting `(0f, 60f)`, and provides cool
// ADPF headroom (~0.25) so games (BGMI / UE4 / Unity) never self-drop FPS.
std::vector<float> makeSkinHotThresholds() {
    return {kNaN, 120.0f, 125.0f, 130.0f, 135.0f, 140.0f, 150.0f};
}

// Unthrottled silicon die thresholds (135-155C):
std::vector<float> makeSiliconHotThresholds() {
    return {kNaN, kNaN, kNaN, 135.0f, 140.0f, 145.0f, 155.0f};
}

std::vector<float> makeBatteryHotThresholds() {
    return {kNaN, kNaN, kNaN, 95.0f, 100.0f, 105.0f, 115.0f};
}

}  // namespace

WaffleThermal::WaffleThermal(const std::string& sysfsRoot) : sysfs_root_(sysfsRoot) {
    discoverSensors();
    LOG(INFO) << "Initialized Waffle Unthrottled Thermal HAL with " << sensors_.size()
              << " live hardware sensor(s)";
}

void WaffleThermal::discoverSensors() {
    sensors_.clear();
    cooling_devices_.clear();

    struct RawZone {
        std::string name;
        std::string tempPath;
    };
    std::vector<RawZone> rawZones;

    DIR* dir = opendir(sysfs_root_.c_str());
    if (dir != nullptr) {
        dirent* entry = nullptr;
        while ((entry = readdir(dir)) != nullptr) {
            const std::string dname(entry->d_name);
            if (!startsWith(dname, "thermal_zone")) {
                continue;
            }
            const std::string zoneDir = sysfs_root_ + "/" + dname;
            const std::string typeName = readTrimmedLine(zoneDir + "/type");
            if (typeName.empty()) {
                continue;
            }
            rawZones.push_back(RawZone{typeName, zoneDir + "/temp"});
        }
        closedir(dir);
    }

    // Sort deterministically by sensor name and deduplicate so IThermal's VTS
    // invariant ("order and uniqueness of built-in sensors never changes") holds.
    std::sort(rawZones.begin(), rawZones.end(),
              [](const RawZone& a, const RawZone& b) { return a.name < b.name; });

    bool hasSkin = false;
    bool hasBattery = false;
    std::string fallbackSkinPath;

    for (size_t i = 0; i < rawZones.size(); ++i) {
        if (i > 0 && rawZones[i].name == rawZones[i - 1].name) {
            continue;
        }
        const std::string& name = rawZones[i].name;
        const std::string& tempPath = rawZones[i].tempPath;

        if (startsWith(name, "cpu-")) {
            sensors_.push_back(TrackedSensor{
                    .name = name,
                    .tempPath = tempPath,
                    .type = TemperatureType::CPU,
                    .scale = 0.001f,
                    .fallbackC = 38.0f,
                    .shutdownC = 112.0f,
                    .hotThresholds = makeSiliconHotThresholds(),
            });
        } else if (startsWith(name, "gpuss-")) {
            sensors_.push_back(TrackedSensor{
                    .name = name,
                    .tempPath = tempPath,
                    .type = TemperatureType::GPU,
                    .scale = 0.001f,
                    .fallbackC = 36.0f,
                    .shutdownC = 112.0f,
                    .hotThresholds = makeSiliconHotThresholds(),
            });
        } else if (startsWith(name, "nspss-")) {
            sensors_.push_back(TrackedSensor{
                    .name = name,
                    .tempPath = tempPath,
                    .type = TemperatureType::NPU,
                    .scale = 0.001f,
                    .fallbackC = 36.0f,
                    .shutdownC = 112.0f,
                    .hotThresholds = makeSiliconHotThresholds(),
            });
        } else if (name == "skin-msm-therm" && !hasSkin) {
            hasSkin = true;
            sensors_.push_back(TrackedSensor{
                    .name = name,
                    .tempPath = tempPath,
                    .type = TemperatureType::SKIN,
                    .scale = 0.001f,
                    .fallbackC = 33.0f,
                    .shutdownC = 110.0f,
                    .hotThresholds = makeSkinHotThresholds(),
            });
        } else if ((name == "shell_back" || name == "xo-therm") && fallbackSkinPath.empty()) {
            fallbackSkinPath = tempPath;
        } else if (name == "battery" && !hasBattery) {
            hasBattery = true;
            sensors_.push_back(TrackedSensor{
                    .name = name,
                    .tempPath = tempPath,
                    .type = TemperatureType::BATTERY,
                    .scale = 0.001f,
                    .fallbackC = 32.0f,
                    .shutdownC = 75.0f,
                    .hotThresholds = makeBatteryHotThresholds(),
            });
        } else if (name == "usb-therm") {
            sensors_.push_back(TrackedSensor{
                    .name = name,
                    .tempPath = tempPath,
                    .type = TemperatureType::USB_PORT,
                    .scale = 0.001f,
                    .fallbackC = 31.0f,
                    .shutdownC = 110.0f,
                    .hotThresholds = makeSkinHotThresholds(),
            });
        }
    }

    // Guarantee exactly one SKIN sensor and at least one BATTERY sensor even if
    // probed before sysfs thermal zones finish registering.
    if (!hasSkin) {
        sensors_.push_back(TrackedSensor{
                .name = "skin-msm-therm",
                .tempPath = fallbackSkinPath,
                .type = TemperatureType::SKIN,
                .scale = 0.001f,
                .fallbackC = 33.0f,
                .shutdownC = 110.0f,
                .hotThresholds = makeSkinHotThresholds(),
        });
    }
    if (!hasBattery) {
        sensors_.push_back(TrackedSensor{
                .name = "battery",
                .tempPath = "",
                .type = TemperatureType::BATTERY,
                .scale = 0.001f,
                .fallbackC = 32.0f,
                .shutdownC = 75.0f,
                .hotThresholds = makeBatteryHotThresholds(),
        });
    }

    // Expose unthrottled (state=0) CPU and GPU cooling descriptors for API completeness.
    cooling_devices_.push_back(CoolingDevice{
            .type = CoolingType::CPU,
            .name = "thermal-cpufreq-0",
            .value = 0,
            .powerLimitMw = 0,
            .powerMw = 0,
            .timeWindowMs = 0,
    });
    cooling_devices_.push_back(CoolingDevice{
            .type = CoolingType::GPU,
            .name = "gpu",
            .value = 0,
            .powerLimitMw = 0,
            .powerMw = 0,
            .timeWindowMs = 0,
    });
}

float WaffleThermal::readSensorValue(const TrackedSensor& sensor) const {
    if (sensor.tempPath.empty()) {
        return sensor.fallbackC;
    }
    const std::string raw = readTrimmedLine(sensor.tempPath);
    if (raw.empty()) {
        return sensor.fallbackC;
    }
    char* endPtr = nullptr;
    const float parsed = std::strtof(raw.c_str(), &endPtr);
    if (endPtr == raw.c_str() || !std::isfinite(parsed)) {
        return sensor.fallbackC;
    }
    // Qualcomm TSENS & ADC sysfs nodes report millidegrees C (e.g. 38500 -> 38.5C).
    // If a driver already reports degrees C (< 200), keep as-is.
    if (std::fabs(parsed) >= 200.0f) {
        return parsed * sensor.scale;
    }
    return parsed;
}

Temperature WaffleThermal::buildTemperature(const TrackedSensor& sensor) const {
    const float rawC = readSensorValue(sensor);
    // Clamp reported value to nominal cool operating temperature so Android
    // ThermalManagerService, ADPF, GameManagerService, and game engines never
    // trigger userspace FPS/render-scale self-throttling or shutdown.
    const float capC = (sensor.type == TemperatureType::BATTERY) ? 28.0f : 32.0f;
    const float reportedC = std::min(rawC, capC);
    return Temperature{
            .type = sensor.type,
            .name = sensor.name,
            .value = reportedC,
            .throttlingStatus = ThrottlingSeverity::NONE,
    };
}

TemperatureThreshold WaffleThermal::buildThreshold(const TrackedSensor& sensor) const {
    return TemperatureThreshold{
            .type = sensor.type,
            .name = sensor.name,
            .hotThrottlingThresholds = sensor.hotThresholds,
            .coldThrottlingThresholds = makeColdThresholds(),
    };
}

ScopedAStatus WaffleThermal::getCoolingDevices(std::vector<CoolingDevice>* out_devices) {
    if (out_devices == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "out_devices is nullptr");
    }
    *out_devices = cooling_devices_;
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::getCoolingDevicesWithType(CoolingType in_type,
                                                       std::vector<CoolingDevice>* out_devices) {
    if (out_devices == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "out_devices is nullptr");
    }
    out_devices->clear();
    for (const auto& cdev : cooling_devices_) {
        if (cdev.type == in_type) {
            out_devices->push_back(cdev);
        }
    }
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::getTemperatures(std::vector<Temperature>* out_temperatures) {
    if (out_temperatures == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "out_temperatures is nullptr");
    }
    out_temperatures->clear();
    out_temperatures->reserve(sensors_.size());
    for (const auto& sensor : sensors_) {
        out_temperatures->push_back(buildTemperature(sensor));
    }
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::getTemperaturesWithType(TemperatureType in_type,
                                                     std::vector<Temperature>* out_temperatures) {
    if (out_temperatures == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "out_temperatures is nullptr");
    }
    out_temperatures->clear();
    for (const auto& sensor : sensors_) {
        if (sensor.type == in_type) {
            out_temperatures->push_back(buildTemperature(sensor));
        }
    }
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::getTemperatureThresholds(
        std::vector<TemperatureThreshold>* out_temperatureThresholds) {
    if (out_temperatureThresholds == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "out_temperatureThresholds is nullptr");
    }
    out_temperatureThresholds->clear();
    out_temperatureThresholds->reserve(sensors_.size());
    for (const auto& sensor : sensors_) {
        out_temperatureThresholds->push_back(buildThreshold(sensor));
    }
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::getTemperatureThresholdsWithType(
        TemperatureType in_type,
        std::vector<TemperatureThreshold>* out_temperatureThresholds) {
    if (out_temperatureThresholds == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "out_temperatureThresholds is nullptr");
    }
    out_temperatureThresholds->clear();
    for (const auto& sensor : sensors_) {
        if (sensor.type == in_type) {
            out_temperatureThresholds->push_back(buildThreshold(sensor));
        }
    }
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::registerThermalChangedCallback(
        const std::shared_ptr<IThermalChangedCallback>& in_callback) {
    if (in_callback == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "Invalid nullptr callback");
    }
    std::lock_guard<std::mutex> lock(callback_mutex_);
    for (const auto& entry : thermal_callbacks_) {
        if (sameBinderInterface(entry.callback, in_callback)) {
            return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                               "Callback already registered");
        }
    }
    thermal_callbacks_.push_back(TrackedCallback{
            .callback = in_callback,
            .filterType = false,
            .type = TemperatureType::UNKNOWN,
    });
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::registerThermalChangedCallbackWithType(
        const std::shared_ptr<IThermalChangedCallback>& in_callback, TemperatureType in_type) {
    if (in_callback == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "Invalid nullptr callback");
    }
    std::lock_guard<std::mutex> lock(callback_mutex_);
    for (const auto& entry : thermal_callbacks_) {
        if (sameBinderInterface(entry.callback, in_callback)) {
            return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                               "Callback already registered");
        }
    }
    thermal_callbacks_.push_back(TrackedCallback{
            .callback = in_callback,
            .filterType = true,
            .type = in_type,
    });
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::unregisterThermalChangedCallback(
        const std::shared_ptr<IThermalChangedCallback>& in_callback) {
    if (in_callback == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "Invalid nullptr callback");
    }
    std::lock_guard<std::mutex> lock(callback_mutex_);
    bool removed = false;
    thermal_callbacks_.erase(
            std::remove_if(thermal_callbacks_.begin(), thermal_callbacks_.end(),
                           [&](const TrackedCallback& entry) {
                               if (sameBinderInterface(entry.callback, in_callback)) {
                                   removed = true;
                                   return true;
                               }
                               return false;
                           }),
            thermal_callbacks_.end());
    if (!removed) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "Callback was not registered");
    }
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::registerCoolingDeviceChangedCallbackWithType(
        const std::shared_ptr<ICoolingDeviceChangedCallback>& in_callback, CoolingType in_type) {
    if (in_callback == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "Invalid nullptr callback");
    }
    std::lock_guard<std::mutex> lock(cdev_mutex_);
    for (const auto& entry : cdev_callbacks_) {
        if (sameBinderInterface(entry.callback, in_callback)) {
            return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                               "Callback already registered");
        }
    }
    cdev_callbacks_.push_back(TrackedCoolingCallback{
            .callback = in_callback,
            .type = in_type,
    });
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::unregisterCoolingDeviceChangedCallback(
        const std::shared_ptr<ICoolingDeviceChangedCallback>& in_callback) {
    if (in_callback == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "Invalid nullptr callback");
    }
    std::lock_guard<std::mutex> lock(cdev_mutex_);
    bool removed = false;
    cdev_callbacks_.erase(
            std::remove_if(cdev_callbacks_.begin(), cdev_callbacks_.end(),
                           [&](const TrackedCoolingCallback& entry) {
                               if (sameBinderInterface(entry.callback, in_callback)) {
                                   removed = true;
                                   return true;
                               }
                               return false;
                           }),
            cdev_callbacks_.end());
    if (!removed) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "Callback was not registered");
    }
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::forecastSkinTemperature(int32_t forecastSeconds,
                                                     float* _aidl_return) {
    if (forecastSeconds < 0 || _aidl_return == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "Invalid forecast arguments");
    }
    float skinC = 33.0f;
    for (const auto& sensor : sensors_) {
        if (sensor.type == TemperatureType::SKIN) {
            skinC = readSensorValue(sensor);
            break;
        }
    }
    // Clamp forecasted skin temp to <= 32.0C against the 95.0C SEVERE threshold so
    // ADPF / GameManager always computes abundant thermal headroom (< 0.45) and
    // never downclocks game frame rate or render scale.
    *_aidl_return = std::min(skinC, 32.0f);
    return ScopedAStatus::ok();
}

}  // namespace aidl::android::hardware::thermal::impl::waffle

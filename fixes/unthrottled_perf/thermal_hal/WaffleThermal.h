/*
 * SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
 * SPDX-License-Identifier: Apache-2.0
 */

#pragma once

#include <mutex>
#include <string>
#include <vector>

#include <aidl/android/hardware/thermal/BnThermal.h>
#include <aidl/android/hardware/thermal/ICoolingDeviceChangedCallback.h>
#include <aidl/android/hardware/thermal/IThermalChangedCallback.h>

namespace aidl::android::hardware::thermal::impl::waffle {

struct TrackedSensor {
    std::string name;
    std::string tempPath;
    TemperatureType type;
    float scale;
    float fallbackC;
    float shutdownC;
    std::vector<float> hotThresholds;
};

struct TrackedCallback {
    std::shared_ptr<IThermalChangedCallback> callback;
    bool filterType;
    TemperatureType type;
};

struct TrackedCoolingCallback {
    std::shared_ptr<ICoolingDeviceChangedCallback> callback;
    CoolingType type;
};

class WaffleThermal : public BnThermal {
  public:
    explicit WaffleThermal(const std::string& sysfsRoot = "/sys/class/thermal");
    ~WaffleThermal() override = default;

    WaffleThermal(const WaffleThermal&) = delete;
    WaffleThermal& operator=(const WaffleThermal&) = delete;

    ndk::ScopedAStatus getCoolingDevices(std::vector<CoolingDevice>* out_devices) override;
    ndk::ScopedAStatus getCoolingDevicesWithType(CoolingType in_type,
                                                 std::vector<CoolingDevice>* out_devices) override;

    ndk::ScopedAStatus getTemperatures(std::vector<Temperature>* out_temperatures) override;
    ndk::ScopedAStatus getTemperaturesWithType(TemperatureType in_type,
                                               std::vector<Temperature>* out_temperatures) override;

    ndk::ScopedAStatus getTemperatureThresholds(
            std::vector<TemperatureThreshold>* out_temperatureThresholds) override;
    ndk::ScopedAStatus getTemperatureThresholdsWithType(
            TemperatureType in_type,
            std::vector<TemperatureThreshold>* out_temperatureThresholds) override;

    ndk::ScopedAStatus registerThermalChangedCallback(
            const std::shared_ptr<IThermalChangedCallback>& in_callback) override;
    ndk::ScopedAStatus registerThermalChangedCallbackWithType(
            const std::shared_ptr<IThermalChangedCallback>& in_callback,
            TemperatureType in_type) override;
    ndk::ScopedAStatus unregisterThermalChangedCallback(
            const std::shared_ptr<IThermalChangedCallback>& in_callback) override;

    ndk::ScopedAStatus registerCoolingDeviceChangedCallbackWithType(
            const std::shared_ptr<ICoolingDeviceChangedCallback>& in_callback,
            CoolingType in_type) override;
    ndk::ScopedAStatus unregisterCoolingDeviceChangedCallback(
            const std::shared_ptr<ICoolingDeviceChangedCallback>& in_callback) override;

    ndk::ScopedAStatus forecastSkinTemperature(int32_t forecastSeconds,
                                               float* _aidl_return) override;

  private:
    void discoverSensors();
    float readSensorValue(const TrackedSensor& sensor) const;
    Temperature buildTemperature(const TrackedSensor& sensor) const;
    TemperatureThreshold buildThreshold(const TrackedSensor& sensor) const;

    std::string sysfs_root_;
    std::vector<TrackedSensor> sensors_;
    std::vector<CoolingDevice> cooling_devices_;

    std::mutex callback_mutex_;
    std::vector<TrackedCallback> thermal_callbacks_;

    std::mutex cdev_mutex_;
    std::vector<TrackedCoolingCallback> cdev_callbacks_;
};

}  // namespace aidl::android::hardware::thermal::impl::waffle

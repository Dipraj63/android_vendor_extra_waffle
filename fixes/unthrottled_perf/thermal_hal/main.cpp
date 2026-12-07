/*
 * SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
 * SPDX-License-Identifier: Apache-2.0
 */

#define LOG_TAG "waffle_thermal_hal"

#include "WaffleThermal.h"

#include <cstdlib>
#include <string>

#include <android-base/logging.h>
#include <android/binder_manager.h>
#include <android/binder_process.h>

using aidl::android::hardware::thermal::impl::waffle::WaffleThermal;

int main() {
    LOG(INFO) << "Starting Waffle Unthrottled Thermal AIDL V3 HAL...";
    ABinderProcess_setThreadPoolMaxThreadCount(0);

    std::shared_ptr<WaffleThermal> service = ndk::SharedRefBase::make<WaffleThermal>();
    const std::string instance = std::string(WaffleThermal::descriptor) + "/default";

    const binder_status_t status =
            AServiceManager_addService(service->asBinder().get(), instance.c_str());
    CHECK_EQ(status, STATUS_OK) << "Failed to register " << instance;

    LOG(INFO) << "Registered " << instance << " successfully.";
    ABinderProcess_joinThreadPool();
    return EXIT_FAILURE;
}

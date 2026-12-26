#include <IOKit/IOKitLib.h>
#include <IOKit/hid/IOHIDManager.h>
#include "Recenter.h"

// HIDAPI is bundled with the official macOS SDK.
extern "C" int hid_init(void);
extern "C" void hid_darwin_set_open_exclusive(int open_exclusive);
#include <CoreFoundation/CoreFoundation.h>
#include <unistd.h>
#include <cstdio>
#include <atomic>
#include <csignal>
#include <cmath>
#include <sstream>
#include <string>
#include "viture_device.h"
#include "viture_glasses_provider.h"
#include "viture_protocol_public.h"
#include "viture_result.h"

static int number(io_object_t service, CFStringRef key) {
    auto property = IORegistryEntryCreateCFProperty(service, key, nullptr, 0);
    int value = 0;
    if (property) {
        if (CFGetTypeID(property) == CFNumberGetTypeID())
            CFNumberGetValue((CFNumberRef)property, kCFNumberIntType, &value);
        CFRelease(property);
    }
    return value;
}

static int beastID() {
    io_iterator_t devices;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &devices) != KERN_SUCCESS)
        return 0;
    int count = 0, result = 0;
    while (auto device = IOIteratorNext(devices)) {
        int pid = number(device, CFSTR("idProduct"));
        if (number(device, CFSTR("idVendor")) == 0x35ca && (pid == 0x1201 || pid == 0x1211)) {
            result = pid;
            ++count;
        }
        IOObjectRelease(device);
    }
    IOObjectRelease(devices);
    return count == 1 ? result : 0;
}

static volatile sig_atomic_t stopping = 0;
static int poseOutput;
static void stopTracking(int) { stopping = 1; }

static std::atomic<bool> recenterPending{false};
static std::atomic<bool> leftAnchor{false};
static void onState(int state, int value) {
    if (state == VITURE_CALLBACK_ID_NATIVE_DOF && value != VITURE_NATIVE_DOF_3)
        leftAnchor.store(true);
}

static void onControl(void*, IOReturn result, void*, IOHIDReportType type,
                      uint32_t, uint8_t* report, CFIndex length) {
    if (result == kIOReturnSuccess && type == kIOHIDReportTypeInput &&
        isBeastRecenter(report, length)) recenterPending.store(true);
}

class ControlListener {
    IOHIDManagerRef manager = nullptr;
public:
    bool start(int pid) {
        manager = IOHIDManagerCreate(kCFAllocatorDefault, kIOHIDOptionsTypeNone);
        if (!manager) return false;
        auto filter = CFDictionaryCreateMutable(nullptr, 0, &kCFTypeDictionaryKeyCallBacks,
                                                &kCFTypeDictionaryValueCallBacks);
        auto match = [&](CFStringRef key, int value) {
            auto n = CFNumberCreate(nullptr, kCFNumberIntType, &value);
            CFDictionarySetValue(filter, key, n);
            CFRelease(n);
        };
        match(CFSTR("VendorID"), 0x35ca);
        match(CFSTR("ProductID"), pid);
        match(CFSTR("PrimaryUsagePage"), 0xff00);
        IOHIDManagerSetDeviceMatching(manager, filter);
        CFRelease(filter);
        IOHIDManagerRegisterInputReportCallback(manager, onControl, nullptr);
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
        if (IOHIDManagerOpen(manager, kIOHIDOptionsTypeNone) != kIOReturnSuccess) return false;
        auto devices = IOHIDManagerCopyDevices(manager);
        bool found = devices && CFSetGetCount(devices) == 1;
        if (devices) CFRelease(devices);
        return found;
    }
    ~ControlListener() {
        if (!manager) return;
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
        IOHIDManagerClose(manager, kIOHIDOptionsTypeNone);
        CFRelease(manager);
    }
};

static void onPose(float* data, uint64_t) {
    if (!data || stopping) return;
    for (int i = 0; i < 3; ++i) if (!std::isfinite(data[i])) return;
    const bool switched = leftAnchor.exchange(false);
    const char* prefix = recenterPending.exchange(false) ? "center " : (switched ? "exit " : "");
    if (dprintf(poseOutput, "%s%.6f %.6f %.6f\n", prefix, data[0], data[1], data[2]) < 0)
        stopping = 1;
}

static int execute(int argc, char **argv, std::ostringstream& response) {
    if (argc != 2) return 1;
    std::string cmd = argv[1];
    int pid = beastID();
    if (!pid || !xr_device_provider_is_product_id_valid(pid)) {
        response << "Connect one Beast directly via USB-C.";
        return 1;
    }
    if (cmd == "pose") { hid_init(); hid_darwin_set_open_exclusive(0); }
    auto device = xr_device_provider_create(pid);
    if (!device) { response << "USB connection unavailable."; return 1; }
    if (cmd == "pose" || cmd == "host") {
        signal(SIGTERM, stopTracking);
        signal(SIGPIPE, SIG_IGN);
        xr_device_provider_register_imu_pose_callback(device, onPose);
        if (cmd == "pose") xr_device_provider_register_state_callback(device, onState);
    }
    int rc = xr_device_provider_initialize(device, nullptr, nullptr);
    if (rc == VITURE_GLASSES_SUCCESS) {
        rc = xr_device_provider_start(device);
        if (rc == VITURE_GLASSES_SUCCESS) {
            if (cmd == "pose" || cmd == "host") {
                // Keep the same SDK session alive across the switch and IMU stream.
                const bool host = cmd == "host";
                int previous = 0, tracking = 0;
                bool switched = false;
                if (host) {
                    previous = xr_device_provider_native_get_display_mode(device);
                    tracking = xr_device_provider_native_get_dof(device);
                    if (xr_device_provider_native_get_mode(device) != 1 || tracking < 0 || tracking > 2 ||
                        (previous != VITURE_NATIVE_DISPLAY_MODE_1920_1200_60HZ &&
                         previous != VITURE_NATIVE_DISPLAY_MODE_ULTRAWIDE_3840_1200_60HZ)) {
                        rc = -1;
                    } else {
                        rc = xr_device_provider_native_set_mode(device, 0);
                        switched = rc == VITURE_GLASSES_SUCCESS;
                        if (switched) rc = xr_device_provider_set_display_mode(device, VITURE_DISPLAY_MODE_1920_1200_60HZ);
                        if (rc == VITURE_GLASSES_SUCCESS && xr_device_provider_native_get_mode(device) != 0) rc = -1;
                    }
                }
                if (rc == VITURE_GLASSES_SUCCESS)
                    rc = xr_device_provider_open_imu(device, VITURE_IMU_MODE_POSE, VITURE_IMU_FREQUENCY_MEDIUM);
                if (rc == VITURE_GLASSES_SUCCESS) {
                    ControlListener listener;
                    const bool listening = !host && listener.start(pid);
                    if (!host) dprintf(poseOutput, listening ? "listening\n" : "unavailable\n");
                    while (!stopping && getppid() != 1) {
                        if (listening) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, false);
                        else usleep(20000);
                    }
                    xr_device_provider_close_imu(device, VITURE_IMU_MODE_POSE);
                }
                if (switched) {
                    int restore = xr_device_provider_native_set_mode(device, 1);
                    if (restore == VITURE_GLASSES_SUCCESS)
                        restore = xr_device_provider_native_set_display_mode(device, previous);
                    if (restore == VITURE_GLASSES_SUCCESS)
                        restore = xr_device_provider_native_set_dof(device, tracking);
                    if (restore != VITURE_GLASSES_SUCCESS) rc = restore;
                }
            } else if (cmd == "native") {
                rc = xr_device_provider_native_set_mode(device, 1);
                if (rc == VITURE_GLASSES_SUCCESS)
                    rc = xr_device_provider_native_set_display_mode(device, VITURE_NATIVE_DISPLAY_MODE_1920_1200_60HZ);
            } else if (xr_device_provider_native_get_mode(device) != 1) {
                response << "Return the glasses to native mode and reconnect.";
                rc = -1;
            } else if (cmd == "tracking") {
                response << xr_device_provider_native_get_dof(device);
            } else if (cmd == "read") {
                response << xr_device_provider_native_get_display_mode(device);
            } else if (cmd == "sbs1200") {
                rc = xr_device_provider_native_set_display_mode(device, VITURE_NATIVE_DISPLAY_MODE_3D_SBS_3840_1200_60HZ);
            } else if (cmd == "single" || cmd == "wide") {
                int target = cmd == "single" ? VITURE_NATIVE_DISPLAY_MODE_1920_1200_60HZ :
                    VITURE_NATIVE_DISPLAY_MODE_ULTRAWIDE_3840_1200_60HZ;
                rc = xr_device_provider_native_set_display_mode(device, target);
            } else if (cmd == "center") {
                rc = xr_device_provider_native_recenter_dof(device);
            } else if (cmd == "anchor") {
                rc = xr_device_provider_native_set_dof(device, VITURE_NATIVE_DOF_3);
            } else if (cmd == "follow") {
                rc = xr_device_provider_native_set_dof(device, VITURE_NATIVE_DOF_SMOOTH_FOLLOW);
            } else if (cmd == "fixed") {
                rc = xr_device_provider_native_set_dof(device, VITURE_NATIVE_DOF_0);
            } else if (cmd.size() == 5 && cmd.substr(0,4) == "size" && cmd[4] >= '0' && cmd[4] <= '4') {
                rc = xr_device_provider_native_set_display_size(device, cmd[4]-'0');
            } else if (cmd.size() == 5 && cmd.substr(0,4) == "dist" && cmd[4] >= '0' && cmd[4] <= '9') {
                rc = xr_device_provider_native_set_display_distance(device, cmd[4]-'0'+1);
            } else rc = -1;
            xr_device_provider_stop(device);
        }
        xr_device_provider_shutdown(device);
    }
    xr_device_provider_destroy(device);
    if (rc != VITURE_GLASSES_SUCCESS) { response << " SDK result " << rc; return 1; }
    return 0;
}

int main(int argc, char **argv) {
    // Keep SDK diagnostics out of the response consumed by the app.
    int reply = dup(STDOUT_FILENO);
    if (reply < 0 || dup2(STDERR_FILENO, STDOUT_FILENO) < 0) return 1;
    poseOutput = reply;
    std::ostringstream response;
    int status = execute(argc, argv, response);
    dprintf(reply, "%s\n", response.str().c_str());
    close(reply);
    return status;
}

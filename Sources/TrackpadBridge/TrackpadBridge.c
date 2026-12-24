#include "TrackpadBridge.h"

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <dlfcn.h>
#include <math.h>
#include <stddef.h>
#include <pthread.h>

typedef CFTypeRef Device;

// Undocumented Apple ABI. References are listed in the README.
typedef struct {
    float x, y;
} ContactPoint;

typedef struct {
    int32_t frame;
    double timestamp;
    int32_t path, state, finger, hand;
    ContactPoint position, velocity;
    float pressure;
    int32_t reserved1;
    float angle, majorAxis, minorAxis;
    ContactPoint absolutePosition, absoluteVelocity;
    int32_t reserved2, reserved3;
    float density;
} Contact;

_Static_assert(sizeof(Contact) == 96 && offsetof(Contact, position) == 32, "Unexpected contact layout");

typedef void (*FrameCallback)(Device, const Contact *, size_t, double, size_t);

static struct {
    CFArrayRef (*createList)(void);
    bool (*isBuiltIn)(Device);
    int (*getID)(Device, uint64_t *);
    int (*getSurfaceDimensions)(Device, int *, int *);
    void (*registerFrame)(Device, FrameCallback);
    void (*unregisterFrame)(Device, FrameCallback);
    int (*start)(Device, int);
    int (*stop)(Device);
} mt;

static CFMutableArrayRef startedDevices;
static pthread_mutex_t callbackLock = PTHREAD_MUTEX_INITIALIZER;
static TPFrameHandler frameHandler;
static void *frameContext;

static bool loadFramework(void) {
    static void *framework;
    if (!framework) {
        framework = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport",
                           RTLD_LOCAL | RTLD_NOW);
    }
    if (!framework) return false;

    mt.createList = dlsym(framework, "MTDeviceCreateList");
    mt.isBuiltIn = dlsym(framework, "MTDeviceIsBuiltIn");
    mt.getID = dlsym(framework, "MTDeviceGetDeviceID");
    mt.getSurfaceDimensions = dlsym(framework, "MTDeviceGetSensorSurfaceDimensions");
    mt.registerFrame = dlsym(framework, "MTRegisterContactFrameCallback");
    mt.unregisterFrame = dlsym(framework, "MTUnregisterContactFrameCallback");
    mt.start = dlsym(framework, "MTDeviceStart");
    mt.stop = dlsym(framework, "MTDeviceStop");
    return mt.createList && mt.isBuiltIn && mt.getID && mt.getSurfaceDimensions && mt.registerFrame &&
           mt.unregisterFrame && mt.start && mt.stop;
}

static bool isTrackpad(Device device) {
    if (mt.isBuiltIn(device)) return true;

    uint64_t id;
    if (mt.getID(device, &id) != 0) return false;

    // Match the Multitouch ID and product together. A Magic Mouse also sends
    // contact frames, so the presence of a multitouch device alone is insufficient.
    io_iterator_t devices;
    kern_return_t result = IOServiceGetMatchingServices(kIOMainPortDefault,
        IOServiceMatching("AppleMultitouchDevice"), &devices);
    if (result != KERN_SUCCESS) return false;

    bool found = false;
    io_registry_entry_t entry;
    while (!found && (entry = IOIteratorNext(devices))) {
        CFTypeRef entryID = IORegistryEntryCreateCFProperty(entry, CFSTR("Multitouch ID"), NULL, 0);
        CFTypeRef product = IORegistryEntrySearchCFProperty(entry, kIOServicePlane, CFSTR("Product"),
                                                           NULL, kIORegistryIterateParents);
        int64_t value = 0;
        found = entryID && CFGetTypeID(entryID) == CFNumberGetTypeID() &&
                CFNumberGetValue(entryID, kCFNumberSInt64Type, &value) && (uint64_t)value == id &&
                product && CFGetTypeID(product) == CFStringGetTypeID() &&
                CFStringHasSuffix(product, CFSTR("Trackpad"));
        if (entryID) CFRelease(entryID);
        if (product) CFRelease(product);
        IOObjectRelease(entry);
    }
    IOObjectRelease(devices);
    return found;
}

static void receiveFrame(Device device, const Contact *contacts, size_t count,
                         double timestamp, size_t frame) {
    // Treat implausible records as an ambiguous gesture so filtering stops.
    int active = count > 32 || (!contacts && count) ? 2 : 0;
    const Contact *single = NULL;
    if (!active) {
        for (size_t index = 0; index < count; index++) {
            const Contact *touch = &contacts[index];
            if (touch->state < 0 || touch->state > 7) {
                active = 2;
                break;
            }
            if (touch->state == 3 || touch->state == 4) {
                active++;
                single = touch;
            }
        }
    }

    if (active == 1 && (!isfinite(single->position.x) || !isfinite(single->position.y) ||
                        single->position.x < -0.05f || single->position.x > 1.05f ||
                        single->position.y < -0.05f || single->position.y > 1.05f)) {
        active = 2;
    }

    pthread_mutex_lock(&callbackLock);
    if (frameHandler) {
        if (active == 1) {
            frameHandler(frameContext, (uintptr_t)device, 1, single->finger,
                         single->position.x, single->position.y, single->state == 3);
        } else {
            frameHandler(frameContext, (uintptr_t)device, active, 0, 0, 0, false);
        }
    }
    pthread_mutex_unlock(&callbackLock);
}

int TPStart(TPFrameHandler handler, TPSurfaceHandler surface, void *context) {
    TPStop();
    if (!loadFramework()) return -1;

    CFArrayRef devices = mt.createList();
    if (!devices) return 0;

    startedDevices = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    pthread_mutex_lock(&callbackLock);
    frameHandler = handler;
    frameContext = context;
    pthread_mutex_unlock(&callbackLock);

    for (CFIndex index = 0; index < CFArrayGetCount(devices); index++) {
        Device device = CFArrayGetValueAtIndex(devices, index);
        if (!isTrackpad(device)) continue;
        // MultitouchSupport reports the usable sensor dimensions in hundredths of a millimeter.
        int width = 0, height = 0;
        if (mt.getSurfaceDimensions(device, &width, &height) != 0 ||
            width < 3000 || width > 30000 || height < 3000 || height > 20000) continue;
        mt.registerFrame(device, receiveFrame);
        if (mt.start(device, 0) == 0) {
            CFArrayAppendValue(startedDevices, device);
            if (surface) surface(context, (uintptr_t)device, width / 100.0f, height / 100.0f);
        } else {
            mt.unregisterFrame(device, receiveFrame);
        }
    }

    CFRelease(devices);
    return (int)CFArrayGetCount(startedDevices);
}

void TPStop(void) {
    pthread_mutex_lock(&callbackLock);
    frameHandler = NULL;
    frameContext = NULL;
    pthread_mutex_unlock(&callbackLock);

    if (!startedDevices) return;
    for (CFIndex index = 0; index < CFArrayGetCount(startedDevices); index++) {
        Device device = CFArrayGetValueAtIndex(startedDevices, index);
        mt.unregisterFrame(device, receiveFrame);
        mt.stop(device);
    }
    CFRelease(startedDevices);
    startedDevices = NULL;
}

#ifndef TRACKPAD_BRIDGE_H
#define TRACKPAD_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>

typedef void (*TPFrameHandler)(void *context, uintptr_t device, int contacts,
                               int finger, float x, float y, bool began);
typedef void (*TPSurfaceHandler)(void *context, uintptr_t device,
                                float widthMillimeters, float heightMillimeters);

// Start and stop on the main thread. Frame handlers run on a driver thread.
// Returns a device count, or -1 when the framework ABI is unavailable.
int TPStart(TPFrameHandler handler, TPSurfaceHandler surface, void *context);
void TPStop(void);

#endif

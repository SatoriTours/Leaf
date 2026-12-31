#ifndef LEAF_FRAME_PROBE_H
#define LEAF_FRAME_PROBE_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// Return 0 when no trustworthy cadence is available. Never throws.
int32_t leaf_frame_composition_refresh_hz(void);
int32_t leaf_frame_monitor_refresh_hz(void *window);
#ifdef __cplusplus
}
#endif
#endif

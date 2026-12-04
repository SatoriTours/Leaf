#ifndef LEAF_UIKIT_BRIDGE_H
#define LEAF_UIKIT_BRIDGE_H
#include <stddef.h>
#include <stdint.h>

/* UIKit -> Nim: all calls synchronous on the main thread. */
int leaf_ui_connect(uint64_t id, void *owner, char *bundle,
                    double width, double height, double scale);
void leaf_ui_activate(uint64_t id, uint64_t epoch);
void leaf_ui_suspend(uint64_t id, uint64_t epoch);
int leaf_ui_action(uint64_t id, uint64_t epoch,
                   uint64_t handle, uint64_t binding);
/* 1: schedule another turn; 0: idle/stale; -1: terminal mount, retry on activation. */
int leaf_ui_turn(uint64_t id, uint64_t epoch, double width, double height);
void leaf_ui_disconnect(uint64_t id);

/* Nim -> UIKit: controls and the scene controller have explicit +1 ownership. */
int leaf_ui_main_thread(void);
void leaf_ui_retain(void *owner);
void leaf_ui_release(void *owner);
void leaf_ui_log(const char *message);
int leaf_ui_main(int argc, char **argv);
void *leaf_ui_create(void *owner, int button, uint64_t handle, uint64_t binding);
int leaf_ui_write(void *view, const char *text, size_t length, double font,
                      int enabled, int primary, int single_line);
void leaf_ui_measure(void *view, double available_width, double *width, double *height);
void leaf_ui_place(void *owner, void *view, size_t index,
                       double x, double y, double w, double h,
                       double cx, double cy, double cw, double ch);
void leaf_ui_drop(void *view);
#endif

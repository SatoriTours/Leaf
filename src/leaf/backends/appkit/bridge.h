#ifndef LEAF_APPKIT_BRIDGE_H
#define LEAF_APPKIT_BRIDGE_H
#include <stddef.h>
#include <stdint.h>

/* Main-thread only. Object ownership crosses the bridge only as +1 handles. */
int leaf_appkit_main_thread(void);
void *leaf_appkit_open(const char *title, size_t length, double width, double height);
void leaf_appkit_neutral(void *owner, int dark, uint32_t canvas, uint32_t ink,
                         uint32_t accent, uint32_t pressed, uint32_t on_accent,
                         double font, double height, double radius);
void leaf_appkit_content(void *owner, double *width, double *height, double *scale);
void leaf_appkit_show(void *owner);
/* Both return 1 for open, 0 for closed, -1 for input overflow (even if closed).
 * status only reads the owner; it cannot pump events or invoke callbacks. */
int leaf_appkit_status(void *owner);
int leaf_appkit_step(void *owner);
int leaf_appkit_click(void *owner, uint64_t *handle, uint64_t *binding);
void leaf_appkit_close(void *owner);

void *leaf_appkit_create(void *owner, int button, uint64_t handle, uint64_t binding);
int leaf_appkit_write(void *view, const char *text, size_t length, double font,
                      int enabled, int primary, int single_line);
void leaf_appkit_measure(void *view, double available_width, double *width, double *height);
void leaf_appkit_place(void *owner, void *view, size_t index,
                       double x, double y, double w, double h,
                       double cx, double cy, double cw, double ch);
void leaf_appkit_drop(void *view);
#endif

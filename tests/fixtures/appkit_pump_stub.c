/* ABI double only: all dispatch, state, layout, and cleanup run in Nim. */
#include "../../src/leaf/backends/appkit/bridge.h"
#include <assert.h>
#include <stdlib.h>
#include <string.h>

enum { Batch, CloseOnShow, CloseInStep, OverflowAndClose, WriteAndRestoreFail, OverflowDuringTurn };
enum { Steps, Imported, Views, Created, Dropped, Windows, Caption, WritesFailed, Shows, Neutral };

typedef struct {
    uint64_t handle, binding;
    int closed, overflow, pending;
} Window;
static Window *active;
static int mode, counts[Neutral + 1];

void leaf_probe_begin(int choice) {
    assert(!active && !counts[Views] && !counts[Windows]);
    memset(counts, 0, sizeof counts);
    mode = choice;
}
int leaf_probe_count(int key) { return counts[key]; }

static void record_close(Window *window) {
    assert(window == active);
    window->closed = 1;
    window->pending = 0;
}
void leaf_probe_close(void) {
    if (mode == OverflowDuringTurn) active->overflow = 1;
    record_close(active);
}

int leaf_appkit_main_thread(void) { return 1; }
void *leaf_appkit_open(const char *title, size_t length, double width, double height) {
    (void)title; (void)length; (void)width; (void)height;
    assert(!active);
    active = calloc(1, sizeof *active);
    assert(active);
    ++counts[Windows];
    return active;
}
void leaf_appkit_neutral(void *owner, int dark, uint32_t canvas, uint32_t ink,
                         uint32_t accent, uint32_t pressed, uint32_t on_accent,
                         double font, double height, double radius) {
    assert(owner == active && !counts[Views]);
    assert(canvas == (dark ? 0x0a0a0a : 0xffffff));
    assert(ink != canvas && accent != on_accent && accent != pressed);
    assert(font == 14 && height == 36 && radius == 6);
    counts[Neutral] = dark ? 2 : 1;
}
void leaf_appkit_content(void *owner, double *width, double *height, double *scale) {
    assert(owner == active);
    *width = 400; *height = 300; *scale = 2;
}
void leaf_appkit_show(void *owner) {
    ++counts[Shows];
    if (mode == CloseOnShow) record_close(owner);
}
int leaf_appkit_status(void *owner) {
    Window *window = owner;
    assert(window == active);
    return window->overflow ? -1 : !window->closed;
}
int leaf_appkit_step(void *owner) {
    Window *window = owner;
    assert(window == active);
    ++counts[Steps];
    if (mode == OverflowAndClose) {
        window->overflow = 1;
        record_close(window);
        return -1;
    }
    if (window->closed || mode == CloseInStep || counts[Steps] > 1) {
        record_close(window);
        return 0;
    }
    assert(window->handle && window->binding);
    window->pending = 2;
    return 1;
}
int leaf_appkit_click(void *owner, uint64_t *handle, uint64_t *binding) {
    Window *window = owner;
    assert(window == active);
    if (window->closed || !window->pending) return 0;
    --window->pending;
    ++counts[Imported];
    *handle = window->handle; *binding = window->binding;
    return 1;
}
void leaf_appkit_close(void *owner) {
    assert(owner == active && !counts[Views] && !active->pending);
    free(active);
    active = NULL;
    --counts[Windows];
}

void *leaf_appkit_create(void *owner, int button, uint64_t handle, uint64_t binding) {
    assert(owner == active);
    if (button) {
        active->handle = handle;
        active->binding = binding;
    }
    void *view = malloc(1);
    assert(view);
    ++counts[Created];
    ++counts[Views];
    return view;
}
int leaf_appkit_write(void *view, const char *text, size_t length, double font,
                      int enabled, int primary, int single_line) {
    (void)font; (void)enabled; (void)primary; (void)single_line;
    assert(view && active);
    if (mode == WriteAndRestoreFail && active->closed) {
        ++counts[WritesFailed];
        return 0;
    }
    if (length == 8 && memcmp(text, "Count: ", 7) == 0)
        counts[Caption] = text[7] - '0';
    return 1;
}
void leaf_appkit_measure(void *view, double available, double *width, double *height) {
    (void)available;
    assert(view && active);
    *width = 84; *height = 24;
}
void leaf_appkit_place(void *owner, void *view, size_t index,
                       double x, double y, double w, double h,
                       double cx, double cy, double cw, double ch) {
    (void)index; (void)x; (void)y; (void)w; (void)h;
    (void)cx; (void)cy; (void)cw; (void)ch;
    assert(owner == active && view);
}
void leaf_appkit_drop(void *view) {
    assert(view && active && counts[Views] > 0);
    free(view);
    --counts[Views];
    ++counts[Dropped];
}

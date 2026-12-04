#ifndef LEAF_GALLERY_RICHEDIT_H
#define LEAF_GALLERY_RICHEDIT_H
#include <stdint.h>
/* Raw HWND/HDC handles are borrowed for the duration of each call. */
typedef struct LeafRichSpan {
    int32_t first, last, style;
    uint32_t color;
} LeafRichSpan;
void *leaf_rich_load(void);
int32_t leaf_rich_unload(void *module);
int32_t leaf_rich_read(void *window, uint16_t *text, int32_t capacity);
int32_t leaf_rich_replace(void *window, const uint16_t *text, int32_t readonly, int32_t undo_mode);
int32_t leaf_rich_format(void *window, int32_t length, const LeafRichSpan *spans, int32_t count,
    uint32_t foreground, uint32_t background, int32_t mode, int32_t font_points);
int32_t leaf_rich_gutter(void *window, void *editor, void *dc, const int32_t *starts, int32_t count,
    const LeafRichSpan *hidden, int32_t hidden_count, uint32_t ink, uint32_t paper, int32_t gap);
#endif

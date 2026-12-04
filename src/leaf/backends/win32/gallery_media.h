#ifndef LEAF_GALLERY_MEDIA_H
#define LEAF_GALLERY_MEDIA_H
#include <windows.h>

/* Format is Leaf's png/jpeg/bmp ordinal. Release returned bytes with leaf_gallery_free. */
int leaf_gallery_decode(const BYTE *bytes, UINT length, int format,
    UINT source_edge, UINT source_pixels, UINT target_w, UINT target_h,
    int cover, UINT capacity, void **output, UINT *width, UINT *height);
void leaf_gallery_free(void *output);
int leaf_gallery_blend(HDC dc, int x, int y, int w, int h,
    int src_w, int src_h, const BYTE *pixels, int fail_blend);
#endif

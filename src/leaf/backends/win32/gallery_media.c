#define COBJMACROS
#include "gallery_media.h"
#include <objbase.h>
#include <initguid.h>
#include <wincodec.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

int leaf_gallery_decode(const BYTE *bytes, UINT length, int format,
    UINT source_edge, UINT source_pixels, UINT target_w, UINT target_h,
    int cover, UINT capacity, void **output, UINT *width, UINT *height)
{
    const GUID *container = format == 0 ? &GUID_ContainerFormatPng :
        format == 1 ? &GUID_ContainerFormatJpeg : &GUID_ContainerFormatBmp;
    IWICImagingFactory *factory = NULL;
    IWICStream *stream = NULL;
    IWICBitmapDecoder *decoder = NULL;
    IWICBitmapFrameDecode *frame = NULL;
    IWICBitmapClipper *clipper = NULL;
    IWICFormatConverter *converter = NULL;
    IWICBitmapScaler *scaler = NULL;
    IWICBitmapSource *source;
    UINT sw = 0, sh = 0, frames = 0, w = target_w, h = target_h;
    BYTE *pixels = NULL;
    int ok = 0;
    HRESULT init = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
    /* S_FALSE adds a reference. An existing MTA belongs to its caller. */
    if (FAILED(init) && init != RPC_E_CHANGED_MODE)
        return 0;

    if (FAILED(CoCreateInstance(&CLSID_WICImagingFactory, NULL, CLSCTX_INPROC_SERVER,
                &IID_IWICImagingFactory, (void **)&factory)) ||
        FAILED(IWICImagingFactory_CreateStream(factory, &stream)) ||
        FAILED(IWICStream_InitializeFromMemory(stream, (BYTE *)bytes, length)) ||
        FAILED(IWICImagingFactory_CreateDecoder(factory, container, &GUID_VendorMicrosoft, &decoder)) ||
        FAILED(IWICBitmapDecoder_Initialize(decoder, (IStream *)stream, WICDecodeMetadataCacheOnDemand)) ||
        FAILED(IWICBitmapDecoder_GetFrameCount(decoder, &frames)) || frames != 1 ||
        FAILED(IWICBitmapDecoder_GetFrame(decoder, 0, &frame)) ||
        FAILED(IWICBitmapFrameDecode_GetSize(frame, &sw, &sh)) ||
        !sw || !sh || sw > source_edge || sh > source_edge ||
        (uint64_t)sw * sh > source_pixels || !w || !h)
        goto done;

    source = (IWICBitmapSource *)frame;
    if (cover) {
        WICRect crop = {0, 0, (INT)sw, (INT)sh};
        if ((uint64_t)sw * h > (uint64_t)sh * w) {
            crop.Width = (INT)((uint64_t)sh * w / h);
            if (!crop.Width) crop.Width = 1;
            crop.X = ((INT)sw - crop.Width) / 2;
        } else {
            crop.Height = (INT)((uint64_t)sw * h / w);
            if (!crop.Height) crop.Height = 1;
            crop.Y = ((INT)sh - crop.Height) / 2;
        }
        if (crop.Width != (INT)sw || crop.Height != (INT)sh) {
            if (FAILED(IWICImagingFactory_CreateBitmapClipper(factory, &clipper)) ||
                FAILED(IWICBitmapClipper_Initialize(clipper, source, &crop)))
                goto done;
            source = (IWICBitmapSource *)clipper;
        }
    } else if ((uint64_t)sw * h > (uint64_t)sh * w) {
        h = (UINT)(((uint64_t)sh * w + sw / 2) / sw);
        if (!h) h = 1;
    } else {
        w = (UINT)(((uint64_t)sw * h + sh / 2) / sh);
        if (!w) w = 1;
    }
    if ((uint64_t)w * h * 4 > capacity ||
        FAILED(IWICImagingFactory_CreateFormatConverter(factory, &converter)) ||
        FAILED(IWICFormatConverter_Initialize(converter, source, &GUID_WICPixelFormat32bppPBGRA,
            WICBitmapDitherTypeNone, NULL, 0, WICBitmapPaletteTypeCustom)))
        goto done;
    source = (IWICBitmapSource *)converter;
    if (FAILED(IWICImagingFactory_CreateBitmapScaler(factory, &scaler)) ||
        FAILED(IWICBitmapScaler_Initialize(scaler, source, w, h,
            (w <= sw && h <= sh) ? WICBitmapInterpolationModeFant : WICBitmapInterpolationModeLinear)))
        goto done;
    pixels = (BYTE *)malloc(w * h * 4);
    if (!pixels || FAILED(IWICBitmapScaler_CopyPixels(scaler, NULL, w * 4, w * h * 4, pixels)))
        goto done;

    *output = pixels;
    *width = w;
    *height = h;
    ok = 1;
done:
    if (!ok) free(pixels);
    if (scaler) IWICBitmapScaler_Release(scaler);
    if (converter) IWICFormatConverter_Release(converter);
    if (clipper) IWICBitmapClipper_Release(clipper);
    if (frame) IWICBitmapFrameDecode_Release(frame);
    if (decoder) IWICBitmapDecoder_Release(decoder);
    if (stream) IWICStream_Release(stream);
    if (factory) IWICImagingFactory_Release(factory);
    if (SUCCEEDED(init)) CoUninitialize();
    return ok;
}

void leaf_gallery_free(void *output) { free(output); }

int leaf_gallery_blend(HDC dc, int x, int y, int w, int h,
    int src_w, int src_h, const BYTE *pixels, int fail_blend)
{
    BITMAPINFO info = {0};
    void *bits = NULL;
    HBITMAP bitmap;
    HGDIOBJ previous;
    HDC src;
    int ok = 0;
    BLENDFUNCTION mode = {AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = src_w;
    info.bmiHeader.biHeight = -src_h;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;

    src = CreateCompatibleDC(dc);
    if (!src) return 0;
    bitmap = CreateDIBSection(src, &info, DIB_RGB_COLORS, &bits, NULL, 0);
    if (bitmap && bits) {
        memcpy(bits, pixels, (size_t)src_w * src_h * 4);
        previous = SelectObject(src, bitmap);
        if (previous && previous != HGDI_ERROR) {
            if (!fail_blend) ok = AlphaBlend(dc, x, y, w, h, src, 0, 0, src_w, src_h, mode);
            SelectObject(src, previous);
        }
    }
    DeleteDC(src);
    if (bitmap) DeleteObject(bitmap);
    return ok;
}

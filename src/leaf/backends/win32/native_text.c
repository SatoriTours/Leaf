// DirectWrite presentation for native captions and stock EDIT text.
#define COBJMACROS
#include <windows.h>
#include <d2d1.h>
#include <dwrite.h>
#include <stdlib.h>
#include <math.h>

#define CALL(p, method, ...) ((p)->lpVtbl->method((p), ##__VA_ARGS__))
#define RELEASE(p) do { if (p) CALL((IUnknown *)(p), Release); } while (0)
typedef struct {
  ID2D1Factory *factory;
  IDWriteFactory *write;
  IDWriteGdiInterop *gdi;
  IDWriteRenderingParams *params;
  ID2D1DCRenderTarget *dc;
  ID2D1SolidColorBrush *brush;
  ID2D1BitmapRenderTarget *samples;
  UINT32 sampleWidth;
} CaptionPainter;

static void resetTarget(CaptionPainter *p) {
  RELEASE(p->samples); p->samples = NULL;
  p->sampleWidth = 0;
  RELEASE(p->brush); p->brush = NULL;
  RELEASE(p->dc); p->dc = NULL;
}
void leaf_caption_close(void *handle) {
  CaptionPainter *p = handle;
  if (!p) return;
  resetTarget(p);
  RELEASE(p->params);
  RELEASE(p->gdi);
  RELEASE(p->write);
  RELEASE(p->factory);
  free(p);
}
void *leaf_caption_open(void) {
  static const GUID d2d = {0x06152247,0x6f50,0x465a,{0x92,0x45,0x11,0x8b,0xfd,0x3b,0x60,0x07}};
  static const GUID dw = {0xb859ee5a,0xd838,0x4b5b,{0xa2,0xe8,0x1a,0xdc,0x7d,0x93,0xdb,0x48}};
  CaptionPainter *p = calloc(1, sizeof(*p));
  if (p && (FAILED(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, &d2d, NULL, (void **)&p->factory)) ||
            FAILED(DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, &dw, (IUnknown **)&p->write)) ||
            FAILED(CALL(p->write, CreateCustomRenderingParams, 2.2f, 1.f, 0.f,
                        DWRITE_PIXEL_GEOMETRY_FLAT, DWRITE_RENDERING_MODE_NATURAL_SYMMETRIC, &p->params)))) {
    leaf_caption_close(p);
    return NULL;
  }
  return p;
}
static D2D1_COLOR_F color(COLORREF rgb) {
  return (D2D1_COLOR_F){GetRValue(rgb)/255.f, GetGValue(rgb)/255.f, GetBValue(rgb)/255.f, 1.f};
}
static int prepare(CaptionPainter *p) {
  if (p->dc) return 1;
  D2D1_RENDER_TARGET_PROPERTIES props = {0};
  props.type = D2D1_RENDER_TARGET_TYPE_SOFTWARE;
  props.pixelFormat.format = DXGI_FORMAT_B8G8R8A8_UNORM;
  props.pixelFormat.alphaMode = D2D1_ALPHA_MODE_IGNORE;
  props.dpiX = props.dpiY = 96.f;
  D2D1_COLOR_F ink = color(0);
  if (FAILED(CALL(p->factory, CreateDCRenderTarget, &props, &p->dc)) ||
      FAILED(CALL((ID2D1RenderTarget *)p->dc, CreateSolidColorBrush, &ink, NULL, &p->brush))) {
    resetTarget(p);
    return 0;
  }
  return 1;
}

// Keep one bounded, device-compatible scratch surface per painter. Grow by
// powers of two so a list of different captions doesn't churn allocations.
static ID2D1BitmapRenderTarget *sampleTarget(CaptionPainter *p, UINT32 width) {
  if (width > p->sampleWidth) {
    D2D1_SIZE_U size = {256, 96};
    while (size.width < width) size.width *= 2;
    ID2D1BitmapRenderTarget *next = NULL;
    if (FAILED(CALL((ID2D1RenderTarget *)p->dc, CreateCompatibleRenderTarget, NULL, &size,
                    NULL, D2D1_COMPATIBLE_RENDER_TARGET_OPTIONS_NONE, &next))) return NULL;
    RELEASE(p->samples);
    p->samples = next;
    p->sampleWidth = size.width;
  }
  return p->samples;
}

static int copySamples(CaptionPainter *p, ID2D1BitmapRenderTarget *samples,
                       const D2D1_RECT_F *src, int width, int height) {
  ID2D1Bitmap *bitmap = NULL;
  if (FAILED(CALL(samples, GetBitmap, &bitmap))) return 0;
  ID2D1RenderTarget *rt = (ID2D1RenderTarget *)p->dc;
  D2D1_RECT_F dest = {0, 0, (float)width, (float)height};
  D2D1_MATRIX_3X2_F identity = {1,0,0,1,0,0};
  CALL(rt, BeginDraw);
  CALL(rt, SetTransform, &identity);
  CALL(rt, DrawBitmap, bitmap, &dest, 1.f, D2D1_BITMAP_INTERPOLATION_MODE_LINEAR, src);
  int ok = SUCCEEDED(CALL(rt, EndDraw, NULL, NULL));
  RELEASE(bitmap);
  return ok;
}

static int renderLine(CaptionPainter *p, ID2D1RenderTarget *rt, IDWriteTextLayout *layout,
                      D2D1_POINT_2F origin, float scale, float density, D2D1_COLOR_F bg,
                      const D2D1_RECT_F *clip) {
  D2D1_MATRIX_3X2_F matrix = {scale*density,0,0,density,0,0};
  CALL(rt, BeginDraw);
  if (clip) {
    D2D1_MATRIX_3X2_F identity = {1,0,0,1,0,0};
    CALL(rt, SetTransform, &identity);
    CALL(rt, PushAxisAlignedClip, clip, D2D1_ANTIALIAS_MODE_ALIASED);
  }
  CALL(rt, Clear, &bg);
  CALL(rt, SetTransform, &matrix);
  CALL(rt, SetTextAntialiasMode, D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
  CALL(rt, SetTextRenderingParams, p->params);
  CALL(rt, DrawTextLayout, origin, layout, (ID2D1Brush *)p->brush, D2D1_DRAW_TEXT_OPTIONS_NONE);
  if (clip) CALL(rt, PopAxisAlignedClip);
  return SUCCEEDED(CALL(rt, EndDraw, NULL, NULL));
}

int leaf_caption_draw(void *handle, HDC dc, const WCHAR *text, int count,
                      const RECT *box, unsigned flags, COLORREF background) {
  CaptionPainter *p = handle;
  LOGFONTW font;
  SIZE extent;
  // Leave native wrapping, ellipsizing and accelerator handling intact.
  if (!p || !dc || count <= 0 || count > 16384 ||
      !GetObjectW(GetCurrentObject(dc, OBJ_FONT), sizeof(font), &font) || font.lfHeight >= 0 ||
      !GetTextExtentPoint32W(dc, text, count, &extent) ||
      extent.cx <= 0 || extent.cx > box->right - box->left ||
      extent.cy <= 0 || extent.cy > box->bottom - box->top) return 0;
  for (int i = 0; i < count; ++i)
    if (text[i] < 32 || (text[i] == '&' && !(flags & DT_NOPREFIX))) return 0;
  if (!prepare(p)) return 0;
  IDWriteTextFormat *format = NULL;
  IDWriteTextLayout *layout = NULL;
  DWRITE_TEXT_METRICS m;
  int ok = 0;
  if (FAILED(CALL(p->write, CreateTextFormat, font.lfFaceName, NULL, (DWRITE_FONT_WEIGHT)font.lfWeight,
                  DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL, -(float)font.lfHeight, L"", &format)) ||
      FAILED(CALL(format, SetWordWrapping, DWRITE_WORD_WRAPPING_NO_WRAP)) ||
      FAILED(CALL(p->write, CreateTextLayout, text, count, format, (float)extent.cx, (float)extent.cy, &layout)) ||
      FAILED(CALL(layout, GetMetrics, &m)) || m.lineCount != 1 || m.height > extent.cy + 1.f) goto done;

  // Bind only the caption's flat interior. The control's rounded outline and
  // focus ring are outside it. A partial invalidation never changes alignment.
  RECT r = *box;
  int spare = r.right - r.left - extent.cx;
  if (flags & DT_CENTER) r.left += spare / 2;
  else if (flags & DT_RIGHT) r.left += spare;
  if (flags & DT_VCENTER) r.top += (r.bottom - r.top - extent.cy) / 2;
  r.right = r.left + extent.cx;
  r.bottom = r.top + extent.cy;
  float scale = m.widthIncludingTrailingWhitespace > extent.cx ?
    extent.cx / m.widthIncludingTrailingWhitespace : 1.f;
  if (scale < .9f || FAILED(CALL(p->dc, BindDC, dc, &r))) goto done;
  ID2D1RenderTarget *rt = (ID2D1RenderTarget *)p->dc;
  D2D1_COLOR_F fg = color(GetTextColor(dc)), bg = color(background);
  D2D1_POINT_2F origin = {0, (extent.cy - m.height) * .5f};
  if (flags & DT_CENTER) origin.x = (extent.cx - m.widthIncludingTrailingWhitespace * scale) * .5f;
  else if (flags & DT_RIGHT) origin.x = extent.cx - m.widthIncludingTrailingWhitespace * scale;
  CALL(p->brush, SetColor, &fg);
  // Small physical type can quantize to just 17 grayscale levels. At exactly
  // 2:1, linear interpolation at the pixel center averages the four samples.
  if (font.lfHeight >= -28 && extent.cx <= 2048 && extent.cy <= 48) {
    ID2D1BitmapRenderTarget *samples = sampleTarget(p, 2 * extent.cx);
    D2D1_RECT_F src = {0, 0, 2.f*extent.cx, 2.f*extent.cy};
    if (samples && renderLine(p, (ID2D1RenderTarget *)samples, layout, origin, scale, 2.f, bg, &src))
      ok = copySamples(p, samples, &src, extent.cx, extent.cy);
  }
  if (!ok) ok = renderLine(p, rt, layout, origin, scale, 1.f, bg, NULL);
  if (!ok) resetTarget(p);
done:
  RELEASE(layout);
  RELEASE(format);
  return ok;
}

enum { EditLineLimit = 2048 };

static int simpleEditChar(WCHAR ch) {
  // These ranges have independent LTR cells. Leave shaping, combining
  // marks, bidi and font fallback to EDIT.
  return (ch >= 0x20 && ch < 0x7f) || (ch >= 0xa0 && ch <= 0xff && ch != 0xad) ||
    (ch >= 0x2010 && ch <= 0x2027) || (ch >= 0x3000 && ch <= 0x301f) ||
    (ch >= 0x3041 && ch <= 0x3096) || (ch >= 0x30a1 && ch <= 0x30fc) ||
    (ch >= 0x3400 && ch <= 0x9fff) || (ch >= 0xac00 && ch <= 0xd7a3) ||
    (ch >= 0xff01 && ch <= 0xff60);
}

// Return -1 if presentation may have touched the destination before failing.
static int drawEditLine(CaptionPainter *p, HWND edit, HDC dc, IDWriteFontFace *face,
                        const TEXTMETRICW *metric, RECT row, int start, int count,
                        const WCHAR *text, DWORD first, DWORD last, COLORREF background) {
  UINT32 codes[EditLineLimit];
  UINT16 glyphs[EditLineLimit];
  FLOAT advances[EditLineLimit];
  int x[EditLineLimit + 1];
  for (int i = 0; i < count; ++i) {
    if (text[i] != L'\t' && !simpleEditChar(text[i])) return 0;
    codes[i] = text[i] == L'\t' ? L' ' : text[i];
    LRESULT pos = SendMessageW(edit, EM_POSFROMCHAR, start + i, 0);
    if (pos == -1 || (short)HIWORD(pos) != row.top) return 0;
    x[i] = (short)LOWORD(pos);
    if (i && x[i] <= x[i - 1]) return 0;
  }
  LRESULT end = SendMessageW(edit, EM_POSFROMCHAR, start + count, 0);
  if (end != -1 && (short)HIWORD(end) == row.top && (short)LOWORD(end) > x[count - 1]) {
    x[count] = (short)LOWORD(end);
  } else {
    SIZE size;
    if (text[count - 1] == L'\t' ||
        !GetTextExtentPoint32W(dc, text + count - 1, 1, &size) || size.cx <= 0) return 0;
    x[count] = x[count - 1] + size.cx;
  }
  if (x[count] <= row.left || x[0] >= row.right) return 0;
  if (FAILED(CALL(face, GetGlyphIndices, codes, count, glyphs))) return 0;
  for (int i = 0; i < count; ++i) {
    if (!glyphs[i]) return 0;
    advances[i] = (FLOAT)(x[i + 1] - x[i]);
  }

  int selectedStart = 0, selectedEnd = 0;
  if (first < last && first < (DWORD)(start + count) && last > (DWORD)start) {
    selectedStart = max(row.left, x[max((int)first, start) - start]);
    selectedEnd = min(row.right, x[min((int)last, start + count) - start]);
  }
  // Keep EDIT's highlight for a selected CR/LF (or a wholly blank EOL).
  if (first < last && first <= (DWORD)(start + count) && last > (DWORD)(start + count))
    row.right = min(row.right, x[count]);
  int width = row.right - row.left, height = row.bottom - row.top;
  if (width <= 0 || width > 4096 || height <= 0 || height > 96) return 0;
  int density = width <= 2048 && height <= 48 ? 2 : 1;
  if (FAILED(CALL(p->dc, BindDC, dc, &row))) return 0;
  ID2D1BitmapRenderTarget *samples = sampleTarget(p, density * width);
  if (!samples) return 0;
  ID2D1RenderTarget *rt = (ID2D1RenderTarget *)samples;
  D2D1_RECT_F src = {0, 0, (FLOAT)(width * density), (FLOAT)(height * density)};
  D2D1_MATRIX_3X2_F transform = {(FLOAT)density,0,0,(FLOAT)density,0,0};
  D2D1_COLOR_F bg = color(background), fg = color(GetTextColor(dc));
  D2D1_POINT_2F origin = {(FLOAT)(x[0] - row.left), (FLOAT)metric->tmAscent};
  DWRITE_GLYPH_RUN run = {face, (FLOAT)(metric->tmHeight - metric->tmInternalLeading),
                          (UINT32)count, glyphs, advances, NULL, FALSE, 0};
  CALL(rt, BeginDraw);
  CALL(rt, SetTransform, &transform);
  CALL(rt, SetTextAntialiasMode, D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
  CALL(rt, SetTextRenderingParams, p->params);
  D2D1_RECT_F clip = {0, 0, (FLOAT)width, (FLOAT)height};
  CALL(rt, PushAxisAlignedClip, &clip, D2D1_ANTIALIAS_MODE_ALIASED);
  CALL(rt, Clear, &bg);
  CALL(p->brush, SetColor, &fg);
  CALL(rt, DrawGlyphRun, origin, &run, (ID2D1Brush *)p->brush, DWRITE_MEASURING_MODE_NATURAL);
  if (selectedStart < selectedEnd) {
    D2D1_RECT_F selection = {(FLOAT)(selectedStart - row.left), 0,
                            (FLOAT)(selectedEnd - row.left), (FLOAT)height};
    D2D1_COLOR_F highlight = color(GetSysColor(COLOR_HIGHLIGHT));
    D2D1_COLOR_F ink = color(GetSysColor(COLOR_HIGHLIGHTTEXT));
    CALL(rt, PushAxisAlignedClip, &selection, D2D1_ANTIALIAS_MODE_ALIASED);
    CALL(rt, Clear, &highlight);
    CALL(p->brush, SetColor, &ink);
    CALL(rt, DrawGlyphRun, origin, &run, (ID2D1Brush *)p->brush, DWRITE_MEASURING_MODE_NATURAL);
    CALL(rt, PopAxisAlignedClip);
  }
  CALL(rt, PopAxisAlignedClip);
  if (FAILED(CALL(rt, EndDraw, NULL, NULL))) {
    resetTarget(p);
    return 0;
  }
  if (copySamples(p, samples, &src, width, height)) return 1;
  resetTarget(p);
  return -1;
}

int leaf_edit_draw(void *handle, HWND edit, HDC dc, COLORREF background) {
  CaptionPainter *p = handle;
  LONG style = GetWindowLongW(edit, GWL_STYLE);
  LONG exStyle = GetWindowLongW(edit, GWL_EXSTYLE);
  RECT client, format = {0}, clip;
  TEXTMETRICW metric;
  if (!p || (style & (ES_CENTER | ES_RIGHT | ES_PASSWORD)) ||
      (exStyle & (WS_EX_RTLREADING | WS_EX_LAYOUTRTL)) || SendMessageW(edit, EM_GETPASSWORDCHAR, 0, 0) ||
      GetMapMode(dc) != MM_TEXT || GetDeviceCaps(dc, TECHNOLOGY) != DT_RASDISPLAY ||
      !GetClientRect(edit, &client) || GetClipBox(dc, &clip) <= NULLREGION ||
      !GetTextMetricsW(dc, &metric) || metric.tmItalic || metric.tmOverhang ||
      metric.tmUnderlined || metric.tmStruckOut || metric.tmHeight <= metric.tmInternalLeading ||
      !prepare(p)) return 0;
  SendMessageW(edit, EM_GETRECT, 0, (LPARAM)&format);
  if (!IntersectRect(&format, &client, &format) || IntersectClipRect(dc, format.left,
      format.top, format.right, format.bottom) <= NULLREGION) return 0;
  if (!p->gdi && FAILED(CALL(p->write, GetGdiInterop, &p->gdi))) return 0;
  IDWriteFontFace *face = NULL;
  if (FAILED(CALL(p->gdi, CreateFontFaceFromHdc, dc, &face))) return 0;

  DWORD first = 0, last = 0;
  if (IsWindowEnabled(edit) && (GetFocus() == edit || (style & ES_NOHIDESEL)))
    SendMessageW(edit, EM_GETSEL, (WPARAM)&first, (LPARAM)&last);
  int multiline = style & ES_MULTILINE;
  int line = multiline ? (int)SendMessageW(edit, EM_GETFIRSTVISIBLELINE, 0, 0) : 0;
  int firstChar = multiline ? 0 : (int)SendMessageW(edit, EM_GETFIRSTVISIBLELINE, 0, 0);
  int lineCount = multiline ? (int)SendMessageW(edit, EM_GETLINECOUNT, 0, 0) : 1;
  int visible = (format.bottom - format.top) / metric.tmHeight + 2;
  int drawn = 0;
  for (; line < lineCount && visible > 0; ++line, --visible) {
    int start = multiline ? (int)SendMessageW(edit, EM_LINEINDEX, line, 0) : 0;
    if (start < 0 || firstChar < 0) break;
    start += firstChar;
    LRESULT pos = SendMessageW(edit, EM_POSFROMCHAR, start, 0);
    if (pos == -1) continue;
    RECT row = format;
    row.top = (short)HIWORD(pos);
    row.bottom = row.top + metric.tmHeight;
    if (row.top >= min(format.bottom, clip.bottom)) break;
    if (row.bottom <= max(format.top, clip.top)) continue;
    WCHAR text[EditLineLimit + 1] = {EditLineLimit + 1};
    int count = (int)SendMessageW(edit, EM_GETLINE, line, (LPARAM)text);
    if (count > EditLineLimit) continue;
    while (multiline && count > 0 && (text[count - 1] == L'\r' || text[count - 1] == L'\n')) --count;
    if (count <= firstChar) continue;
    int painted = drawEditLine(p, edit, dc, face, &metric, row, start, count - firstChar,
                               text + firstChar, first, last, background);
    if (painted < 0) {
      drawn = -1;
      break;
    }
    drawn += painted;
    if (!p->dc) break;
  }
  RELEASE(face);
  return drawn;
}

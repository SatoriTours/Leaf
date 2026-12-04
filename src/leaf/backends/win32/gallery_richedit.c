#define COBJMACROS
#ifndef _RICHEDIT_VER
#define _RICHEDIT_VER 0x0800
#endif
#include <windows.h>
#include <unknwn.h>
#include <richedit.h>
#include <tom.h>
#include "gallery_richedit.h"

/* No COM activation, network, OLE object or file data import. The HWND
   exposes its already-owned TOM document only to suspend/resume Undo. */
static const IID leaf_iid_document = { 0x8cc497c0, 0xa1df, 0x11ce,
                                      {0x80,0x98,0x00,0xaa,0x00,0x47,0xbe,0x5d} };
static ITextDocument *suspend_undo(HWND window) {
    IUnknown *native = NULL;
    ITextDocument *text = NULL;
    long steps = 0;
    if (!SendMessageW(window, EM_GETOLEINTERFACE, 0, (LPARAM)&native) || !native) return NULL;
    HRESULT hr = IUnknown_QueryInterface(native, &leaf_iid_document, (void **)&text);
    IUnknown_Release(native);
    if (FAILED(hr) || !text) return NULL;
    if (FAILED(ITextDocument_Undo(text, tomSuspend, &steps))) {
        ITextDocument_Release(text);
        return NULL;
    }
    return text;
}
static BOOL resume_undo(ITextDocument *text) {
    long steps = 0;
    HRESULT hr = ITextDocument_Undo(text, tomResume, &steps);
    ITextDocument_Release(text);
    return SUCCEEDED(hr);
}

void *leaf_rich_load(void) {
    /* Use only the system's RichEdit. Never search cwd, PATH or user dirs. */
    return LoadLibraryExW(L"msftedit.dll", NULL, 0x00000800); /* LOAD_LIBRARY_SEARCH_SYSTEM32 */
}
int32_t leaf_rich_unload(void *module) {
    return FreeLibrary((HMODULE)module) != 0;
}
int32_t leaf_rich_read(void *window, uint16_t *text, int32_t capacity) {
    if (capacity < 2) return -1;
    GETTEXTEX request = {0};
    request.cb = (DWORD)capacity * sizeof(WCHAR);
    request.flags = GT_DEFAULT; /* include folded text, CR only */
    request.codepage = 1200;
    return (int32_t)SendMessageW((HWND)window, EM_GETTEXTEX, (WPARAM)&request, (LPARAM)text);
}
int32_t leaf_rich_replace(void *window, const uint16_t *text, int32_t readonly, int32_t undo_mode) {
    HWND w = (HWND)window;
    BOOL ok = TRUE;
    /* mode 0: no new Undo record; mode 1: ordinary undoable program update;
       mode 2: explicit reset/initial display (clear the Undo history). */
    ITextDocument *doc = undo_mode == 0 ? suspend_undo(w) : NULL;
    if (undo_mode == 0 && !doc) return 0;
    if (readonly && !SendMessageW(w, EM_SETREADONLY, FALSE, 0)) ok = FALSE;
    if (ok) {
        CHARRANGE all = {0, -1};
        SendMessageW(w, EM_EXSETSEL, 0, (LPARAM)&all);
        /* EM_REPLACESEL consumes plain Unicode, never auto-detects an RTF header. */
        SendMessageW(w, EM_REPLACESEL, TRUE, (LPARAM)text);
    }
    if (readonly && !SendMessageW(w, EM_SETREADONLY, TRUE, 0)) ok = FALSE;
    if (doc && !resume_undo(doc)) ok = FALSE;
    if (undo_mode == 2) SendMessageW(w, EM_EMPTYUNDOBUFFER, 0, 0);
    return ok;
}

static BOOL format_one(HWND w, LONG first, LONG last, const CHARFORMAT2W *format) {
    CHARRANGE range = {first,last};
    SendMessageW(w, EM_EXSETSEL, 0, (LPARAM)&range);
    return SendMessageW(w, EM_SETCHARFORMAT, SCF_SELECTION, (LPARAM)format) != 0;
}
int32_t leaf_rich_format(void *window, int32_t length, const LeafRichSpan *spans, int32_t count,
    uint32_t foreground, uint32_t background, int32_t mode, int32_t font_points) {
    HWND w = (HWND)window;
    ITextDocument *text = suspend_undo(w);
    if (!text) return 0;
    CHARRANGE selection = {0,0};
    POINT scroll = {0,0};
    SendMessageW(w, EM_EXGETSEL, 0, (LPARAM)&selection);
    SendMessageW(w, EM_GETSCROLLPOS, 0, (LPARAM)&scroll);
    LRESULT mask = SendMessageW(w, EM_SETEVENTMASK, 0, 0);
    BOOL visible = (GetWindowLongPtrW(w, GWL_STYLE) & WS_VISIBLE) != 0;
    if (visible) SendMessageW(w, WM_SETREDRAW, FALSE, 0);
    SendMessageW(w, EM_SETBKGNDCOLOR, FALSE, background);

    CHARFORMAT2W format = {0};
    format.cbSize = sizeof(format);
    format.dwMask = CFM_BOLD | CFM_ITALIC | CFM_LINK | CFM_HIDDEN | CFM_FACE | CFM_SIZE | CFM_COLOR;
    format.crTextColor = foreground;
    format.yHeight = font_points * 20;
    lstrcpynW(format.szFaceName, mode == 1 ? L"Consolas" : L"Segoe UI", LF_FACESIZE);
    BOOL ok = format_one(w, 0, length, &format);
    for (int i=0; ok && i<count; ++i) {
        const LeafRichSpan *s = &spans[i];
        format.dwMask = format.dwEffects = 0;
        switch (s->style) {
        case 0: format.dwMask=CFM_BOLD; format.dwEffects=CFE_BOLD; break;
        case 1: format.dwMask=CFM_ITALIC; format.dwEffects=CFE_ITALIC; break;
        case 2:
            format.dwMask=CFM_FACE; lstrcpynW(format.szFaceName,L"Consolas",LF_FACESIZE);
            break;
        case 3: format.dwMask=CFM_BOLD|CFM_SIZE; format.dwEffects=CFE_BOLD;
            format.yHeight=(font_points+3)*20; break;
        case 4: format.dwMask=CFM_COLOR; break;
        case 5: format.dwMask=CFM_LINK|CFM_COLOR; format.dwEffects=CFE_LINK; break;
        case 11: format.dwMask=CFM_HIDDEN; format.dwEffects=CFE_HIDDEN; break;
        default: format.dwMask=CFM_COLOR; break;
        }
        format.crTextColor = s->color;
        ok = format_one(w, s->first, s->last, &format);
    }
    SendMessageW(w, EM_EXSETSEL, 0, (LPARAM)&selection);
    SendMessageW(w, EM_SETSCROLLPOS, 0, (LPARAM)&scroll);
    if (visible) SendMessageW(w, WM_SETREDRAW, TRUE, 0);
    SendMessageW(w, EM_SETEVENTMASK, 0, mask);
    if (!resume_undo(text)) ok = FALSE;
    if (!InvalidateRect(w,NULL,TRUE)) ok = FALSE;
    return ok;
}

int32_t leaf_rich_gutter(void *window, void *editor, void *dc, const int32_t *starts, int32_t count,
    const LeafRichSpan *hidden, int32_t hidden_count, uint32_t ink, uint32_t paper, int32_t gap) {
    HWND w = (HWND)window, edit = (HWND)editor;
    HDC hdc = (HDC)dc;
    RECT rect = {0};
    if (!GetClientRect(w,&rect)) return 0;
    int saved = SaveDC(hdc);
    if (!saved) return 0;
    SetDCBrushColor(hdc,paper);
    BOOL ok = FillRect(hdc,&rect,(HBRUSH)GetStockObject(DC_BRUSH));
    if (edit && count > 0 && rect.right > gap) {
        SelectObject(hdc,(HGDIOBJ)SendMessageW(w,WM_GETFONT,0,0));
        SetTextColor(hdc,ink);
        SetBkMode(hdc,TRANSPARENT);
        LONG first = (LONG)SendMessageW(edit,EM_GETFIRSTVISIBLELINE,0,0);
        LONG index = (LONG)SendMessageW(edit,EM_LINEINDEX,first,0);
        int row = 0, hide = 0;
        while (row+1 < count && starts[row+1] <= index) ++row;
        long last_y = -10000;
        for (; ok && row < count; ++row) {
            while (hide < hidden_count && hidden[hide].last <= starts[row]) ++hide;
            if (hide < hidden_count && hidden[hide].first <= starts[row]) continue;
            POINTL pt = {0};
            SendMessageW(edit,EM_POSFROMCHAR,(WPARAM)&pt,(LPARAM)starts[row]);
            if (pt.y >= rect.bottom) break;
            if (pt.y <= last_y) continue;
            last_y = pt.y;
            WCHAR digits[16];
            int size = wsprintfW(digits,L"%d",row+1);
            RECT line={0,pt.y,rect.right-gap,rect.bottom};
            ok = DrawTextW(hdc,digits,size,&line,DT_RIGHT|DT_SINGLELINE|DT_NOPREFIX) != 0;
        }
    }
    if (!RestoreDC(hdc,saved)) ok=FALSE;
    return ok;
}

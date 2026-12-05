/* Test-only exact logical range inspection. EM_EXSETSEL may relocate a
   visible selection away from hidden characters; TOM Range does not. */
#define COBJMACROS
#include <windows.h>
#include <richedit.h>
#include <tom.h>
#include <stdint.h>

int32_t leaf_test_rich_range_hidden(HWND w, int32_t first, int32_t last) {
    static const IID document_id={0x8cc497c0,0xa1df,0x11ce,
        {0x80,0x98,0x00,0xaa,0x00,0x47,0xbe,0x5d}};
    IUnknown *native = NULL;
    ITextDocument *doc = NULL;
    ITextRange *range = NULL;
    ITextFont *font = NULL;
    long hidden = 1; /* neither tomTrue nor tomFalse */
    if (!SendMessageW(w,EM_GETOLEINTERFACE,0,(LPARAM)&native) || !native) return 1;
    HRESULT hr = IUnknown_QueryInterface(native,&document_id,(void **)&doc);
    IUnknown_Release(native);
    if (FAILED(hr) || !doc) return 1;
    if (SUCCEEDED(ITextDocument_Range(doc,first,last,&range)) && range &&
        SUCCEEDED(ITextRange_GetFont(range,&font)) && font &&
        FAILED(ITextFont_GetHidden(font,&hidden))) hidden = 1;
    if (font) ITextFont_Release(font);
    if (range) ITextRange_Release(range);
    ITextDocument_Release(doc);
    return (int32_t)hidden;
}

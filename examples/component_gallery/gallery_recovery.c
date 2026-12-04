/* Independent UI for explicit cleanup only. No app runtime or audio operations. */
#include <windows.h>
#include <windowsx.h>
#include <commctrl.h>
#include "gallery_recovery.h"

#define MAX_IDENTITIES 4096
#define WAKE_REQUEST (WM_APP + 51)
#define PROBE_REQUEST (WM_APP + 52)
#define RETRY_COMMAND_BASE 200

struct LeafGalleryRecovery {
    HINSTANCE instance;
    const WCHAR *class_name;
    HWND window, message, button;
    HWND issued[MAX_IDENTITIES];
    size_t count;
    DWORD births;
    UINT command;
    BOOL accepting, signalled, dispatching, mouse_down, key_down;
    LeafRecoveryAuthorization offered, captured;
#ifdef LEAF_GALLERY_RECOVERY_PROBES
    LeafRecoveryProbe probe;
    void *probe_data;
#endif
};

/* MSG.time and GetTickCount use the same wrapping millisecond clock.
   Equal ticks and the ambiguous half range are deliberately not fresh. */
static BOOL fresh(DWORD produced, DWORD birth) {
    const uint32_t age = (uint32_t)produced - (uint32_t)birth;
    return age != 0 && age < UINT32_C(0x80000000);
}

static void clear_gesture(LeafGalleryRecovery *s) {
    s->mouse_down = s->key_down = FALSE;
    if (s->button) {
        if (GetCapture() == s->button) ReleaseCapture();
        SendMessageW(s->button, BM_SETSTATE, FALSE, 0);
    }
}

static void authorize(LeafGalleryRecovery *s, HWND source, UINT id) {
    if (!s->accepting || source != s->button || id != s->command || s->signalled)
        return;
    s->accepting = FALSE;
    s->captured = s->offered; /* Captured at the source, before cleanup. */
    s->signalled = TRUE;
    clear_gesture(s);
    EnableWindow(s->button, FALSE);
    PostMessageW(s->window, WAKE_REQUEST, 0, 0);
}

static LRESULT CALLBACK retry_button(HWND w, UINT m, WPARAM wp, LPARAM lp,
                                    UINT_PTR id, DWORD_PTR data) {
    LeafGalleryRecovery *s = (LeafGalleryRecovery *)data;
    if (m == WM_NCDESTROY) RemoveWindowSubclass(w, retry_button, id);
    if (m == BM_CLICK) {
        /* Stock accessible Invoke reaches the exact current button by a sent
           command. Posted BM_CLICK and commands from dispatch are not Invoke. */
        if (!s->dispatching) authorize(s, w, (UINT)GetDlgCtrlID(w));
        return 0;
    }
    if (m == WM_CAPTURECHANGED || m == WM_CANCELMODE || m == WM_KILLFOCUS) {
        if (w == s->button) clear_gesture(s);
    }
    /* Never run the stock Button's mouse/keyboard paths; only the pump can
       certify original HWND, event creation time and a complete gesture. */
    if ((m >= WM_KEYFIRST && m <= WM_KEYLAST) || (m >= WM_MOUSEFIRST && m <= WM_MOUSELAST))
        return 0;
    return DefSubclassProc(w, m, wp, lp);
}

static void arrange(LeafGalleryRecovery *s) {
    RECT r;
    if (!s->window || !GetClientRect(s->window, &r)) return;
    if (s->message) MoveWindow(s->message, 22, 20, r.right > 44 ? r.right - 44 : 1,
        r.bottom > 100 ? r.bottom - 100 : 1, TRUE);
    if (s->button) MoveWindow(s->button, 22, r.bottom > 62 ? r.bottom - 62 : 1, 178, 38, TRUE);
}

static LRESULT CALLBACK recovery_window(HWND w, UINT m, WPARAM wp, LPARAM lp) {
    LeafGalleryRecovery *s = (LeafGalleryRecovery *)GetWindowLongPtrW(w, GWLP_USERDATA);
    if (m == WM_NCCREATE) {
        s = (LeafGalleryRecovery *)((CREATESTRUCTW *)lp)->lpCreateParams;
        SetLastError(0);
        if (!SetWindowLongPtrW(w, GWLP_USERDATA, (LONG_PTR)s) && GetLastError()) return FALSE;
        s->window = w;
    }
    if (!s) return DefWindowProcW(w, m, wp, lp);
    switch (m) {
    case WM_CLOSE:
        return 0; /* Neither X, Alt+F4 nor WM_CLOSE grant a retry. */
    case WM_SYSCOMMAND:
        if ((wp & 0xfff0) == SC_CLOSE) return 0;
        break;
    case WM_COMMAND:
        if (!s->dispatching && HIWORD(wp) == BN_CLICKED)
            authorize(s, (HWND)lp, LOWORD(wp));
        return 0;
    case WM_SIZE:
        arrange(s);
        return 0;
    case WM_ACTIVATE:
        if (LOWORD(wp) == WA_INACTIVE) clear_gesture(s);
        break;
    case WM_NCDESTROY:
        SetWindowLongPtrW(w, GWLP_USERDATA, 0);
        s->window = s->message = s->button = NULL;
        s->accepting = FALSE;
        break;
    }
    return DefWindowProcW(w, m, wp, lp);
}

static BOOL inside(HWND w, LPARAM packed) {
    RECT r;
    POINT p = {GET_X_LPARAM(packed), GET_Y_LPARAM(packed)};
    return GetClientRect(w, &r) && PtInRect(&r, p);
}

static BOOL newest_key(LPARAM flags) {
    return ((uintptr_t)flags & (UINT32_C(1) << 30)) == 0;
}

static BOOL gesture(LeafGalleryRecovery *s, const MSG *m) {
    if (m->hwnd != s->button && m->hwnd != s->window) return FALSE;
    if (m->message == WM_COMMAND || m->message == BM_CLICK) return TRUE;
    if (m->message == WM_KEYDOWN && m->wParam == VK_TAB) {
        /* Tab is navigation, never authorization. No dialog-manager
           retargeting, default Enter, accelerator translation or auto-click. */
        if (s->accepting && fresh(m->time, s->births) && newest_key(m->lParam))
            SetFocus(s->button);
        return TRUE;
    }
    if (!s->accepting || m->hwnd != s->button || !fresh(m->time, s->births))
        return s->button == m->hwnd && ((m->message >= WM_KEYFIRST && m->message <= WM_KEYLAST) ||
            (m->message >= WM_MOUSEFIRST && m->message <= WM_MOUSELAST));
    switch (m->message) {
    case WM_LBUTTONDOWN:
        if (inside(s->button, m->lParam) && !s->key_down) {
            SetFocus(s->button);
            SetCapture(s->button);
            s->mouse_down = GetCapture() == s->button;
            if (s->mouse_down) SendMessageW(s->button, BM_SETSTATE, TRUE, 0);
        }
        return TRUE;
    case WM_LBUTTONUP: {
        BOOL complete = s->mouse_down && GetCapture() == s->button && inside(s->button, m->lParam);
        clear_gesture(s);
        if (complete) authorize(s, m->hwnd, s->command);
        return TRUE;
    }
    case WM_KEYDOWN:
        if (m->wParam == VK_SPACE && newest_key(m->lParam) &&
            GetFocus() == s->button && !s->mouse_down &&
            GetKeyState(VK_MENU) >= 0 && GetKeyState(VK_CONTROL) >= 0) {
            s->key_down = TRUE;
            SendMessageW(s->button, BM_SETSTATE, TRUE, 0);
        }
        return TRUE;
    case WM_KEYUP:
        if (m->wParam == VK_SPACE) {
            BOOL complete = s->key_down && GetFocus() == s->button;
            clear_gesture(s);
            if (complete) authorize(s, m->hwnd, s->command);
        }
        return TRUE;
    default:
        return FALSE;
    }
}

LeafGalleryRecovery *leaf_gallery_recovery_new(void) {
    return HeapAlloc(GetProcessHeap(), HEAP_ZERO_MEMORY, sizeof(LeafGalleryRecovery));
}

int leaf_gallery_recovery_open(LeafGalleryRecovery *s, const uint16_t *title, int compact) {
    if (s->window || s->class_name) return FALSE;
    s->instance = GetModuleHandleW(NULL);
    const WCHAR *name = compact ? L"LeafGalleryRecoveryFallback" : L"LeafGalleryRecovery";
    WNDCLASSEXW cls = {0};
    cls.cbSize = sizeof(cls);
    cls.hInstance = s->instance;
    cls.lpfnWndProc = recovery_window;
    cls.lpszClassName = name;
    cls.hCursor = LoadCursorW(NULL, MAKEINTRESOURCEW(32512)); /* IDC_ARROW */
    cls.hbrBackground = (HBRUSH)(COLOR_BTNFACE + 1);
    if (!RegisterClassExW(&cls)) return FALSE;
    s->class_name = name;
    if (!CreateWindowExW(WS_EX_DLGMODALFRAME, name, (const WCHAR *)title,
        WS_CAPTION | WS_SYSMENU, CW_USEDEFAULT, CW_USEDEFAULT, compact ? 440 : 560,
        compact ? 210 : 242, NULL, NULL, s->instance, s)) return FALSE;
    s->message = CreateWindowExW(0, L"STATIC", L"", WS_CHILD | WS_VISIBLE | SS_NOPREFIX,
        0, 0, 1, 1, s->window, NULL, s->instance, NULL);
    if (!s->message) return FALSE;
    SendMessageW(s->message, WM_SETFONT, (WPARAM)GetStockObject(DEFAULT_GUI_FONT), FALSE);
    return TRUE;
}

int leaf_gallery_recovery_present(LeafGalleryRecovery *s, LeafRecoveryAuthorization token,
    const uint16_t *message, const uint16_t *label) {
    s->accepting = s->signalled = FALSE;
    clear_gesture(s);
    if (s->button) {
        HWND old = s->button;
        EnableWindow(old, FALSE);
        if (!DestroyWindow(old)) return FALSE;
        s->button = NULL;
    }
    if (!s->window || !s->message || s->count >= MAX_IDENTITIES ||
        !SetWindowTextW(s->message, (const WCHAR *)message)) return FALSE;
    s->command = (UINT)(RETRY_COMMAND_BASE + s->count);
    HWND button = CreateWindowExW(0, L"BUTTON", (const WCHAR *)label, WS_CHILD | WS_TABSTOP | BS_PUSHBUTTON,
        0, 0, 1, 1, s->window, (HMENU)(UINT_PTR)s->command, s->instance, NULL);
    if (!button) return FALSE;
    s->button = button; /* Retain child ownership even if preparation fails. */
    for (size_t i = 0; i < s->count; ++i)
        if (s->issued[i] == button) return FALSE; /* Never re-authorize a reused HWND. */
    s->issued[s->count++] = button;
    if (!SetWindowSubclass(button, retry_button, 1, (DWORD_PTR)s)) return FALSE;
    SendMessageW(button, WM_SETFONT, (WPARAM)GetStockObject(DEFAULT_GUI_FONT), FALSE);
    arrange(s);
    ShowWindow(s->window, SW_SHOWNORMAL);
    ShowWindow(button, SW_SHOW);
    SetFocus(button);
    s->offered = token;
    s->births = GetTickCount();
    s->accepting = TRUE;
#ifdef LEAF_GALLERY_RECOVERY_PROBES
    if (s->probe && !s->probe(s->probe_data, s->window, s->button, 0)) return FALSE;
#endif
    return TRUE;
}

int leaf_gallery_recovery_wait(LeafGalleryRecovery *s, LeafRecoveryAuthorization *event) {
    while (s->window && !s->signalled) {
        MSG m;
        BOOL status = GetMessageW(&m, NULL, 0, 0);
        if (status == -1) return FALSE;
        if (s->signalled) break; /* A sent Invoke may arrive inside GetMessage. */
        if (status == 0) continue; /* WM_QUIT is not release or authorization. */
        if (m.hwnd != s->window && m.hwnd != s->button && m.hwnd != s->message)
            continue; /* Never pump the failed business Host. */
#ifdef LEAF_GALLERY_RECOVERY_PROBES
        if (m.hwnd == s->window && m.message == PROBE_REQUEST && s->probe) {
            if (!s->probe(s->probe_data, s->window, s->button, (int)m.wParam)) return FALSE;
            continue;
        }
#endif
        if (gesture(s, &m)) continue;
        s->dispatching = TRUE;
        DispatchMessageW(&m); /* Intentionally no TranslateMessage/IsDialogMessage. */
        s->dispatching = FALSE;
    }
    if (!s->window || !s->signalled) return FALSE;
    *event = s->captured;
    s->signalled = FALSE;
    return TRUE;
}

int leaf_gallery_recovery_close(LeafGalleryRecovery *s) {
    s->accepting = FALSE;
    s->signalled = FALSE;
    clear_gesture(s);
    if (s->window && !DestroyWindow(s->window)) return FALSE;
    if (s->class_name && !UnregisterClassW(s->class_name, s->instance)) return FALSE;
    s->class_name = NULL;
    return TRUE;
}

void leaf_gallery_recovery_free(LeafGalleryRecovery *s) {
    if (s && !s->window && !s->class_name) HeapFree(GetProcessHeap(), 0, s);
}

#ifdef LEAF_GALLERY_RECOVERY_PROBES
void leaf_gallery_recovery_probe(LeafGalleryRecovery *s, LeafRecoveryProbe probe, void *data) {
    s->probe = probe;
    s->probe_data = data;
}
int leaf_gallery_recovery_fresh(uint32_t event, uint32_t epoch) { return fresh(event, epoch); }
#endif

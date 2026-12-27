"""Native window/input and resource sampling for scripts/test_desktop.py."""

import ctypes as c
from ctypes import wintypes as w
import os
from pathlib import Path
import subprocess
import sys


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def api(library, name, result, *args):
    call = getattr(library, name)
    call.restype = result
    call.argtypes = args
    return call


class XClientMessage(c.Structure):
    _fields_ = [
        ("type", c.c_int), ("serial", c.c_ulong), ("send_event", c.c_int),
        ("display", c.c_void_p), ("window", c.c_ulong), ("message_type", c.c_ulong),
        ("format", c.c_int), ("data", c.c_long * 5),
    ]


class XEvent(c.Union):
    _fields_ = [("client", XClientMessage), ("padding", c.c_long * 24)]


class X11:
    def window(self, pid, title):
        result = self.xdo("search", "--onlyvisible", "--all", "--pid", pid, "--name", title,
                          optional=True)
        return int(result.splitlines()[0]) if result else None

    def xdo(self, *args, optional=False):
        proc = subprocess.run(["xdotool", *map(str, args)], capture_output=True, text=True, timeout=5)
        if optional and proc.returncode == 1 and not proc.stderr:
            return ""
        require(proc.returncode == 0, f"xdotool {args}: {proc.stderr.strip()}")
        return proc.stdout

    def prepare(self, window, scale):
        self.xdo("windowmove", window, 24, 24)
        self.xdo("windowfocus", window)

    def size(self, window):
        geometry = dict(
            line.split("=", 1) for line in
            self.xdo("getwindowgeometry", "--shell", window).splitlines() if "=" in line
        )
        return int(geometry["WIDTH"]), int(geometry["HEIGHT"])

    def resize(self, window, width, height):
        self.xdo("windowsize", window, width, height)

    def mouse(self, window, x, y, button=1, count=1):
        self.xdo("mousemove", "--window", window, x, y, "click", "--repeat", count, button)

    def key(self, keys):
        self.xdo("key", "--clearmodifiers", keys)

    def type(self, text):
        self.xdo("type", "--clearmodifiers", text)

    def close(self, window):
        # Xvfb has no window manager to translate a shortcut into WM_DELETE_WINDOW.
        x11 = c.CDLL("libX11.so.6")
        p, ul, i = c.c_void_p, c.c_ulong, c.c_int
        display = api(x11, "XOpenDisplay", p, c.c_char_p)(None)
        require(display, "XOpenDisplay failed")
        try:
            atom = api(x11, "XInternAtom", ul, p, c.c_char_p, i)
            event = XEvent()
            event.client = XClientMessage(33, 0, 1, display, window,
                                          atom(display, b"WM_PROTOCOLS", 0), 32,
                                          (c.c_long * 5)(atom(display, b"WM_DELETE_WINDOW", 0)))
            send = api(x11, "XSendEvent", i, p, ul, i, c.c_long, c.POINTER(XEvent))
            require(send(display, window, 0, 0, c.byref(event)), "WM_DELETE_WINDOW send failed")
        finally:
            api(x11, "XCloseDisplay", i, p)(display)

    def resources(self, process):
        directory = Path("/proc") / str(process.pid)
        status = dict(line.split(":", 1) for line in (directory / "status").read_text().splitlines())
        stat = (directory / "stat").read_text().rsplit(")", 1)[1].split()
        return {
            "cpu_ms": round((int(stat[11]) + int(stat[12])) * 1000 / os.sysconf("SC_CLK_TCK"), 3),
            "rss_bytes": int(status["VmRSS"].split()[0]) * 1024,
            "peak_rss_bytes": int(status["VmHWM"].split()[0]) * 1024,
            "threads": int(status["Threads"]),
            "fds": len(list((directory / "fd").iterdir())),
        }


class MemoryCounters(c.Structure):
    _fields_ = [("cb", w.DWORD), ("faults", w.DWORD)] + [
        (name, c.c_size_t) for name in (
            "peak", "rss", "peak_paged", "paged", "peak_nonpaged", "nonpaged",
            "pagefile", "peak_pagefile",
        )
    ]


class Win32:
    def __init__(self):
        self.user = u = c.WinDLL("user32", use_last_error=True)
        self.kernel = k = c.WinDLL("kernel32", use_last_error=True)
        hwnd, dword, b = w.HWND, w.DWORD, w.BOOL
        di, pi = c.c_int, c.c_void_p
        self.callback = c.WINFUNCTYPE(b, hwnd, w.LPARAM)
        self.enum_windows = api(u, "EnumWindows", b, self.callback, w.LPARAM)
        self.enum_children = api(u, "EnumChildWindows", b, hwnd, self.callback, w.LPARAM)
        self.visible = api(u, "IsWindowVisible", b, hwnd)
        self.window_pid = api(u, "GetWindowThreadProcessId", dword, hwnd, c.POINTER(dword))
        self.title = api(u, "GetWindowTextW", di, hwnd, w.LPWSTR, di)
        self.class_name = api(u, "GetClassNameW", di, hwnd, w.LPWSTR, di)
        self.control_text = api(u, "SendMessageTimeoutW", w.LPARAM, hwnd, w.UINT,
                                w.WPARAM, w.LPARAM, w.UINT, w.UINT, c.POINTER(c.c_size_t))
        self.foreground = api(u, "GetForegroundWindow", hwnd)
        self.activate = api(u, "SetForegroundWindow", b, hwnd)
        self.dpi = api(u, "GetDpiForWindow", w.UINT, hwnd)
        self.rect = api(u, "GetClientRect", b, hwnd, c.POINTER(w.RECT))
        self.outer = api(u, "GetWindowRect", b, hwnd, c.POINTER(w.RECT))
        self.to_screen = api(u, "ClientToScreen", b, hwnd, c.POINTER(w.POINT))
        self.position = api(u, "SetWindowPos", b, hwnd, hwnd, di, di, di, di, w.UINT)
        self.cursor = api(u, "SetCursorPos", b, di, di)
        self.mouse_event = api(u, "mouse_event", None, dword, dword, dword, dword, c.c_size_t)
        self.key_event = api(u, "keybd_event", None, w.BYTE, w.BYTE, dword, c.c_size_t)
        self.map_key = api(u, "VkKeyScanW", c.c_short, w.WCHAR)
        self.post = api(u, "PostMessageW", b, hwnd, w.UINT, w.WPARAM, w.LPARAM)
        self.gui_resources = api(u, "GetGuiResources", dword, w.HANDLE, dword)
        self.handles = api(k, "GetProcessHandleCount", b, w.HANDLE, c.POINTER(dword))
        self.times = api(k, "GetProcessTimes", b, w.HANDLE, *[pi] * 4)
        self.memory = api(c.WinDLL("psapi", use_last_error=True), "GetProcessMemoryInfo",
                          b, w.HANDLE, c.POINTER(MemoryCounters), dword)
        require(api(u, "SetProcessDpiAwarenessContext", b, pi)(pi(-4)),
                "PMv2 process DPI awareness is unavailable")

    def window(self, pid, title):
        found = []

        @self.callback
        def visit(window, _):
            owner = w.DWORD()
            self.window_pid(window, c.byref(owner))
            if owner.value == pid and self.visible(window):
                name = c.create_unicode_buffer(256)
                self.title(window, name, len(name))
                if name.value == title:
                    found.append(window)
            return True

        require(self.enum_windows(visit, 0), "EnumWindows failed")
        return found[0] if found else None

    def prepare(self, window, scale):
        require(self.dpi(window) == round(scale * 96),
                f"desktop DPI is {self.dpi(window)}, requested {round(scale * 96)}")
        require(self.position(window, None, 24, 24, 0, 0, 0x0001 | 0x0004),
                "cannot move native window")
        self.activate(window)
        require(self.foreground() == window, "interactive desktop could not focus the test window")

    def size(self, window):
        rect = w.RECT()
        require(self.rect(window, c.byref(rect)), "GetClientRect failed")
        return rect.right, rect.bottom

    def control_point(self, window, kind, caption):
        found = []

        @self.callback
        def visit(child, _):
            name = c.create_unicode_buffer(64)
            self.class_name(child, name, len(name))
            if not self.visible(child) or name.value.upper() != kind:
                return True
            if caption is not None:
                text = c.create_unicode_buffer(256)
                result = c.c_size_t()
                if not self.control_text(child, 0x000D, len(text), c.addressof(text), 2, 100,
                                         c.byref(result)) or text.value != caption:
                    return True
            rect = w.RECT()
            origin = w.POINT()
            if self.outer(child, c.byref(rect)) and self.to_screen(window, c.byref(origin)):
                found.append(((rect.left + rect.right) // 2 - origin.x,
                              (rect.top + rect.bottom) // 2 - origin.y))
            return False

        self.enum_children(window, visit, 0)
        require(found, f"native {kind} control not found: {caption!r}")
        return found[0]

    def resize(self, window, width, height):
        rect = w.RECT()
        require(self.outer(window, c.byref(rect)), "GetWindowRect failed")
        client_width, client_height = self.size(window)
        require(self.position(window, None, 0, 0, rect.right - rect.left + width - client_width,
                              rect.bottom - rect.top + height - client_height,
                              0x0002 | 0x0004), "cannot resize native window")

    def mouse(self, window, x, y, button=1, count=1):
        require(self.foreground() == window, "test window lost keyboard focus")
        point = w.POINT(x, y)
        require(self.to_screen(window, c.byref(point)) and self.cursor(point.x, point.y),
                "cannot position pointer in the test window")
        for _ in range(count):
            if button == 1:
                self.mouse_event(0x0002, 0, 0, 0, 0)
                self.mouse_event(0x0004, 0, 0, 0, 0)
            else:
                self.mouse_event(0x0800, 0, 0, 120 if button == 4 else -120, 0)

    def key(self, keys):
        names = {"ctrl": 0x11, "a": 0x41, "BackSpace": 8, "Tab": 9, "Escape": 27}
        sequence = [names[key] for key in keys.split("+")]
        for key in sequence:
            self.key_event(key, 0, 0, 0)
        for key in reversed(sequence):
            self.key_event(key, 0, 2, 0)

    def type(self, text):
        for char in text:
            key = self.map_key(char)
            require(0 <= key <= 0xff, f"requires an unmodified Latin key for {char!r}")
            self.key_event(key, 0, 0, 0)
            self.key_event(key, 0, 2, 0)

    def close(self, window):
        require(self.post(window, 0x0010, 0, 0), "WM_CLOSE send failed")

    def resources(self, process):
        handle = int(process._handle)
        memory = MemoryCounters()
        memory.cb = c.sizeof(memory)
        times = [c.c_uint64() for _ in range(4)]
        handles = w.DWORD()
        require(self.memory(handle, c.byref(memory), memory.cb)
                and self.times(handle, *map(c.byref, times))
                and self.handles(handle, c.byref(handles)), "process resource sample failed")
        return {
            "cpu_ms": (times[2].value + times[3].value) / 10_000,
            "rss_bytes": memory.rss,
            "peak_rss_bytes": memory.peak,
            "handles": handles.value,
            "gdi_objects": self.gui_resources(handle, 0),
            "user_objects": self.gui_resources(handle, 1),
        }


def native_host():
    if sys.platform == "win32":
        return Win32()
    require(sys.platform == "linux" and os.environ.get("DISPLAY"),
            "launch on Windows or under a private Linux Xvfb display")
    require(os.environ.get("GDK_BACKEND", "x11") == "x11", "the desktop input driver requires X11")
    return X11()

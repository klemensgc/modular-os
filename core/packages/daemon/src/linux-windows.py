"""Windows on an X11 desktop, for linux-terminal.ts. Reads the list the window manager keeps and asks it to raise one.

list         -> "windows" when a window manager keeps the list, then one line per window: <window id> <process id> <name>
find <mark>  -> the id of the window whose name comes to hold the mark within a second, else nothing
gone <mark>  -> nothing once no window name holds the mark, else the name that still does after half a second
raise <id>   -> "ok" once the window manager says the window is active, else "no"
"""
import ctypes, sys, time

X = ctypes.CDLL("libX11.so.6")
W, L = ctypes.c_ulong, ctypes.c_long
X.XOpenDisplay.restype = ctypes.c_void_p
X.XDefaultRootWindow.argtypes, X.XDefaultRootWindow.restype = [ctypes.c_void_p], W
X.XInternAtom.argtypes, X.XInternAtom.restype = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int], W
X.XFree.argtypes = X.XFlush.argtypes = [ctypes.c_void_p]
P = ctypes.POINTER
X.XGetWindowProperty.argtypes = [ctypes.c_void_p, W, W, L, L, ctypes.c_int, W, P(W), P(ctypes.c_int), P(W), P(W), P(P(W))]
X.XSendEvent.argtypes = [ctypes.c_void_p, W, ctypes.c_int, L, ctypes.c_void_p]
HANDLER = ctypes.CFUNCTYPE(ctypes.c_int, ctypes.c_void_p, ctypes.c_void_p)
ignore = HANDLER(lambda display, event: 0)  # a window may close between two questions
X.XSetErrorHandler(ignore)


class Message(ctypes.Structure):
    _fields_ = [("type", ctypes.c_int), ("serial", W), ("send_event", ctypes.c_int), ("display", ctypes.c_void_p),
                ("window", W), ("message_type", W), ("format", ctypes.c_int), ("data", L * 5), ("pad", L * 24)]


display = X.XOpenDisplay(None)
if not display:
    sys.exit(1)
root = X.XDefaultRootWindow(display)


def atom(name):
    return X.XInternAtom(display, name, 0)


def read(window, name):
    kind, fmt, count, left, data = W(), ctypes.c_int(), W(), W(), P(W)()
    X.XGetWindowProperty(display, window, atom(name), 0, 4096, 0, 0, kind, fmt, count, left, data)
    if not data:
        return []
    out = [data[i] for i in range(count.value)] if fmt.value == 32 else ctypes.string_at(data, count.value) if fmt.value == 8 else []
    X.XFree(data)
    return out


def name(window):
    text = read(window, b"_NET_WM_NAME") or read(window, b"WM_NAME") or b""
    return " ".join(bytes(text).decode("utf8", "replace").split())


def holding(mark):
    return [w for w in read(root, b"_NET_CLIENT_LIST") if mark in name(w)]


if sys.argv[1] == "list":
    if read(root, b"_NET_SUPPORTING_WM_CHECK"):
        print("windows")
    for window in read(root, b"_NET_CLIENT_LIST"):
        print(window, (read(window, b"_NET_WM_PID") or [0])[0], name(window))
elif sys.argv[1] in ("find", "gone"):
    mark, wanted = sys.argv[2], sys.argv[1] == "find"
    for _ in range(20 if wanted else 10):
        if bool(holding(mark)) == wanted:
            break
        time.sleep(0.05)
    for window in holding(mark)[:1]:
        print(window if wanted else name(window))
else:
    target = int(sys.argv[2])
    event = Message(type=33, window=target, message_type=atom(b"_NET_ACTIVE_WINDOW"), format=32)
    event.data[0] = 2  # sent for the person, like a taskbar
    X.XSendEvent(display, root, 0, 0x180000, ctypes.byref(event))
    X.XFlush(display)
    for _ in range(20):
        if read(root, b"_NET_ACTIVE_WINDOW")[:1] == [target]:
            print("ok")
            sys.exit(0)
        time.sleep(0.05)
    print("no")

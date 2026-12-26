// Deterministic regression for the XID lifetime race found in the clean-install test.
// Run only on a disposable Xvfb server (sets EWMH root properties).
#include "../src/x11scan.hpp"
#include <gtk/gtk.h>
#include <cassert>
#include <cstdio>
#include <cstring>

int main(int argc, char** argv) {
    bool inject = argc == 2 && std::strcmp(argv[1], "--inject") == 0;
    gtk_init(nullptr, nullptr);
    auto* d = gdk_x11_get_default_xdisplay();
    X11Scanner scan;
    scan.init(d);
    const auto active = scan.a("_NET_ACTIVE_WINDOW");
    const auto stack = scan.a("_NET_CLIENT_LIST_STACKING");
    const auto pidAtom = scan.a("_NET_WM_PID");
    Window w = XCreateSimpleWindow(d, scan.root, 10, 10, 200, 100, 0, 0, 0);
    unsigned long pid = 4242;
    XChangeProperty(d, w, pidAtom, XA_CARDINAL, 32, PropModeReplace, reinterpret_cast<unsigned char*>(&pid), 1);
    XMapWindow(d, w);
    XChangeProperty(d, scan.root, active, XA_WINDOW, 32, PropModeReplace, reinterpret_cast<unsigned char*>(&w), 1);
    XChangeProperty(d, scan.root, stack, XA_WINDOW, 32, PropModeReplace, reinterpret_cast<unsigned char*>(&w), 1);
    XSync(d, False);
    if (!inject) {
        auto front = scan.frontInfo();
        assert(front.pid && *front.pid == 4242);
        assert(scan.scan({{0, 0, 1280, 800}}).size() == 1);
    }
    // A real window manager may retain its last active/stack XID until its
    // next event. Make that interval deterministic instead of racing the WM.
    XDestroyWindow(d, w);
    XSync(d, False);
    if (inject) {
        std::puts("Injected destroyed active/stack XID");
        return 0;
    }
    for (int i = 0; i < 20; ++i) {
        const auto front = scan.frontInfo();
        assert(!front.pid && front.system);
        assert(scan.scan({{0, 0, 1280, 800}}).empty());
    }
    XDeleteProperty(d, scan.root, active);
    XDeleteProperty(d, scan.root, stack);
    XSync(d, False);
    std::puts("PASS X11 live/stale active and stack queries (20 repetitions)");
    return 0;
}

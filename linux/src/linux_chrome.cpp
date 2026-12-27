#include "linux_app.hpp"
#include <pango/pangofc-fontmap.h>

static bool loadDialogueFont() {
    auto* map = pango_cairo_font_map_get_default();
    if (!PANGO_IS_FC_FONT_MAP(map)) return false;
    auto* fc = PANGO_FC_FONT_MAP(map);
    auto* config = pango_fc_font_map_get_config(fc);
    if (!config) config = FcConfigGetCurrent();
    auto file = exeDir() + "/fonts/NaikaiFont-Regular.ttf";
    if (!g_file_test(file.c_str(), G_FILE_TEST_IS_REGULAR))
        file = exeDir() + "/../macos/fonts/NaikaiFont-Regular.ttf";
    if (!FcConfigAppFontAddFile(config, reinterpret_cast<const FcChar8*>(file.c_str()))) return false;
    pango_fc_font_map_config_changed(fc);
    return true;
}

PangoLayout* hintLayout(GtkWidget* widget, const std::string& text, bool dialogue) {
    auto* layout = gtk_widget_create_pango_layout(widget, text.c_str());
    if (dialogue) {
        static const bool loaded = loadDialogueFont();
        if (loaded) {
            auto* desc = pango_font_description_new();
            pango_font_description_set_family(desc, "NaikaiFont");
            pango_layout_set_font_description(layout, desc);
            pango_font_description_free(desc);
        }
    }
    return layout;
}

void canvasToSurface(const Canvas& c, cairo_surface_t*& surf) {
    if (!surf || cairo_image_surface_get_width(surf) != c.w || cairo_image_surface_get_height(surf) != c.h) {
        if (surf) cairo_surface_destroy(surf);
        surf = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, c.w, c.h);
    }
    unsigned char* dst = cairo_image_surface_get_data(surf);
    int stride = cairo_image_surface_get_stride(surf);
    for (int y = 0; y < c.h; y++) {
        auto* row = reinterpret_cast<uint32_t*>(dst + y * stride);
        for (int x = 0; x < c.w; x++) {
            const uint8_t* p = c.px.data() + (size_t(y) * c.w + x) * 4;
            row[x] = (uint32_t(p[3]) << 24) | (uint32_t(p[2]) << 16) | (uint32_t(p[1]) << 8) | p[0];
        }
    }
    cairo_surface_mark_dirty(surf);
}

gboolean onDraw(GtkWidget*, cairo_t* cr, gpointer data) {
    auto* app = static_cast<LinuxApp*>(data);
    app->pet.render(app->canvas);
    canvasToSurface(app->canvas, app->frame);
    cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
    cairo_set_source_rgba(cr, 0, 0, 0, 0);
    cairo_paint(cr);
    if (app->frame) {
        cairo_set_operator(cr, CAIRO_OPERATOR_OVER);
        cairo_set_source_surface(cr, app->frame, 0, 0);
        cairo_paint(cr);
    }
    if (app->audit) {
        std::fprintf(app->audit, "t=%.2f state=%s pos=%.1f,%.1f\n", mono() - app->start, app->pet.activityName().c_str(),
                     app->pet.position.x, app->pet.position.y);
        std::fflush(app->audit);
    }
    return FALSE;
}

gboolean onHoverDraw(GtkWidget*, cairo_t* cr, gpointer data) {
    auto* app = static_cast<LinuxApp*>(data);
    Canvas c; c.resize(Product::kHoverBarWidth, Product::kHoverBarHeight);
    drawHoverBar(c, app->hoverIndex, app->pet.passThrough());
    cairo_surface_t* s = nullptr;
    canvasToSurface(c, s);
    cairo_set_source_surface(cr, s, 0, 0);
    cairo_paint(cr);
    cairo_surface_destroy(s);
    return FALSE;
}

gboolean onHintDraw(GtkWidget* w, cairo_t* cr, gpointer data) {
    auto* app = static_cast<LinuxApp*>(data);
    int width = 240, height = 30;
    gtk_window_get_size(GTK_WINDOW(w), &width, &height);
    Canvas c; c.resize(width, height);
    drawHintPill(c, app->hintText, app->hintBattery, app->hintFrac);
    cairo_surface_t* s = nullptr;
    canvasToSurface(c, s);
    cairo_set_source_surface(cr, s, 0, 0);
    cairo_paint(cr);
    cairo_surface_destroy(s);
    PangoLayout* layout = hintLayout(w, app->hintText, app->dialogueFont);
    cairo_set_source_rgb(cr, 0.94, 0.94, 0.92);
    cairo_move_to(cr, app->hintBattery ? 30 : 12, 7);
    pango_cairo_show_layout(cr, layout);
    g_object_unref(layout);
    return FALSE;
}

void placeChrome(LinuxApp* app) {
    if (!app->hover || !app->panel) return;
    int px, py, pw, ph;
    gtk_window_get_position(GTK_WINDOW(app->panel), &px, &py);
    gtk_window_get_size(GTK_WINDOW(app->panel), &pw, &ph);
    const auto& work = app->pet.screen.visible;
    const int left = int(std::ceil(work.minX())), right = int(std::floor(work.maxX()));
    const int top = int(std::ceil(app->rootH - work.maxY())), bottom = int(std::floor(app->rootH - work.minY()));
    const int hw = Product::kHoverBarWidth, hh = Product::kHoverBarHeight;
    int hx = px + pw / 2 - hw / 2, hy = py - hh - 6;
    if (hy < top + 2) {
        // Keep the bar near the upper part of the character, not over the
        // window controls underneath a seated character.
        if (px + pw + 8 + hw <= right) { hx = px + pw + 8; hy = py + 6; }
        else if (px - hw - 8 >= left) { hx = px - hw - 8; hy = py + 6; }
        else { hx = px + pw / 2 - hw / 2; hy = py + ph + 6; }
    }
    hx = std::clamp(hx, left, std::max(left, right - hw));
    hy = std::clamp(hy, top, std::max(top, bottom - hh));
    gtk_window_move(GTK_WINDOW(app->hover), hx, hy);
    if (app->hint && !app->talking && gtk_widget_get_visible(app->hint)) {
        const auto& area = app->pet.screen.visible;
        int x = int(clampd(px + (pw - app->hintWidth) / 2, area.minX(), area.maxX() - app->hintWidth));
        gtk_window_move(GTK_WINDOW(app->hint), x, std::clamp(hy - 34, top, std::max(top, bottom - 30)));
    }
}

void LinuxHost::syncChrome() {
    if (!app->panel) return;
    Pt c = cursor();
    bool near = app->pet.position.insetBy(-14, -14).contains(c.x, c.y);
    auto overlay = Safety::resolveOverlay(app->pet.lockClickThrough,
                                          app->pet.temporaryUntil && app->pet.host && app->pet.host->unixNow() < *app->pet.temporaryUntil,
                                          false, !app->pet.interactive(), app->pet.hoverChrome, app->pet.interactive(),
                                          app->pet.held.has_value(), app->pet.menuOpen);
    placeChrome(app);
    int hx = 0, hy = 0, hw = Product::kHoverBarWidth, hh = Product::kHoverBarHeight;
    if (app->hover) gtk_window_get_position(GTK_WINDOW(app->hover), &hx, &hy);
    bool onBar = app->hover && gtk_widget_get_visible(app->hover) &&
                 c.x >= hx && c.x <= hx + hw && (app->rootH - c.y) >= hy && (app->rootH - c.y) <= hy + hh;
    int px = 0, py = 0, pw = 0, ph = 0;
    if (app->panel) {
        gtk_window_get_position(GTK_WINDOW(app->panel), &px, &py);
        gtk_window_get_size(GTK_WINDOW(app->panel), &pw, &ph);
    }
    bool toward = Product::towardToolbar(c.x, c.y, px + pw / 2.0, app->rootH - py, hx, app->rootH - (hy + hh), hx + hw, app->rootH - hy);
    Product::HoverSample sample;
    sample.now = app->pet.host ? app->pet.host->uptime() : 0;
    sample.allowed = overlay.showHoverBar && !app->pet.dragged && !app->ownWindowOverlap;
    sample.nearCharacter = near;
    sample.onBar = onBar;
    sample.towardBar = toward;
    bool show = Product::updateHover(app->pet.hoverMachine, sample);
    if (show) {
        gtk_widget_show(app->hover);
        shapePass(app->hover, overlay.hoverIgnoresMouse);
        placeChrome(app);
    } else gtk_widget_hide(app->hover);
    shapePass(app->hint, true);
    if (!app->pet.interactive() && app->hint) gtk_widget_hide(app->hint);
    if (app->tray) {
        Canvas icon; icon.resize(19, 18);
        drawTrayIcon(icon, app->pet.trayIndicator());
        cairo_surface_t* s = nullptr;
        canvasToSurface(icon, s);
        GdkPixbuf* pb = gdk_pixbuf_get_from_surface(s, 0, 0, 19, 18);
        gtk_status_icon_set_from_pixbuf(app->tray, pb);
        g_object_unref(pb);
        cairo_surface_destroy(s);
        gtk_status_icon_set_tooltip_text(app->tray, (std::string(DEREQINA_VERSION_LABEL) + " · " + app->pet.activityName()).c_str());
    }
}

// A popup pet is override-redirect and can otherwise paint over its own
// normal GTK settings window, even when the WM reports settings as active.
// Lower only our pet when geometrically overlapping a mapped own normal window.
static void keepOwnWindowsUsable(LinuxApp* app) {
    bool overlap = false;
    if (!app->pet.held) {
        // Settings, file picker and reminder dialogs are ordinary GtkWindows,
        // unlike the transparent popup pet, menu and hint. Include transient
        // dialogs too so the sprite cannot cover a confirmation button.
        GList* windows = gtk_window_list_toplevels();
        for (GList* it = windows; it && !overlap; it = it->next) {
            GtkWidget* widget = GTK_WIDGET(it->data);
            if (gtk_window_get_window_type(GTK_WINDOW(widget)) != GTK_WINDOW_TOPLEVEL ||
                !gtk_widget_get_mapped(widget)) continue;
            GdkWindow* window = gtk_widget_get_window(widget);
            if (!window || (gdk_window_get_state(window) & GDK_WINDOW_STATE_ICONIFIED)) continue;
            int x, y, w, h;
            gtk_window_get_position(GTK_WINDOW(widget), &x, &y);
            gtk_window_get_size(GTK_WINDOW(widget), &w, &h);
            Rect frame{double(x), app->rootH - y - h, double(w), double(h)};
            overlap = app->pet.position.intersects(frame);
        }
        g_list_free(windows);
    }
    if (overlap == app->ownWindowOverlap) return;
    app->ownWindowOverlap = overlap;
    GdkWindow* panel = app->panel ? gtk_widget_get_window(app->panel) : nullptr;
    if (overlap) {
        if (panel) gdk_window_lower(panel);
        app->pet.hoverMachine = {};
        if (app->hover) gtk_widget_hide(app->hover);
        if (app->hint && gtk_widget_get_visible(app->hint))
            if (auto* hint = gtk_widget_get_window(app->hint)) gdk_window_lower(hint);
    } else if (panel && app->pet.pinned && gtk_widget_get_mapped(app->panel)) {
        gdk_window_raise(panel);
    }
}

gboolean onTick(gpointer data) {
    auto* app = static_cast<LinuxApp*>(data);
    app->pet.tick();
    keepOwnWindowsUsable(app);
    // A reminder emitted while the menu owns the pointer must not cover the
    // menu. Its normal display duration begins once the menu is dismissed.
    if (app->hint && app->hintDeferredForMenu && !app->pet.menuOpen) {
        app->hintDeferredForMenu = false;
        if (app->pet.interactive() && gtk_widget_get_visible(app->panel)) {
            app->hintUntil = mono() + app->hintSeconds;
            gtk_widget_show(app->hint);
            LinuxHost::shapePass(app->hint, true);
            placeChrome(app);
            gtk_widget_queue_draw(app->hint);
        }
    }
    if (app->hint && gtk_widget_get_visible(app->hint)) {
        if (mono() >= app->hintUntil) gtk_widget_hide(app->hint);
        else if (app->talking) {
            auto box = Rules::bubble(app->pet.position, app->pet.screen.visible, app->hintWidth, 30);
            if (box && !app->pet.refuge && app->pet.interactive())
                gtk_window_move(GTK_WINDOW(app->hint), int(box->x), int(app->rootH - box->maxY()));
            else gtk_widget_hide(app->hint);
        }
        if (app->ownWindowOverlap && gtk_widget_get_visible(app->hint))
            if (auto* hint = gtk_widget_get_window(app->hint)) gdk_window_lower(hint);
    }
    if (app->quitAfter > 0 && mono() - app->start >= app->quitAfter) gtk_main_quit();
    return TRUE;
}

gboolean onScan(gpointer data) {
    auto* app = static_cast<LinuxApp*>(data);
    app->notes.poll();
    app->pet.refreshActivity();
    refreshSettingsStatus(app);
    return TRUE;
}

void rebuildMenu(LinuxApp* app);
void requestReminder(LinuxApp* app, const std::string& kind, double minutes);
void promptManualEnergy(LinuxApp* app);
void promptHoYoLAB(LinuxApp* app);
void unlinkHoYoLABFromUI(LinuxApp* app);

gboolean onButton(GtkWidget*, GdkEventButton* e, gpointer data) {
    auto* app = static_cast<LinuxApp*>(data);
    Pt p{e->x_root, app->rootH - e->y_root};
    if (e->type == GDK_BUTTON_PRESS && e->button == 1) app->pet.grab(p);
    else if (e->type == GDK_BUTTON_RELEASE && e->button == 1) app->pet.release(e->type == GDK_2BUTTON_PRESS ? 2 : 1, p);
    else if (e->type == GDK_2BUTTON_PRESS && e->button == 1) app->pet.release(2, p);
    else if (e->type == GDK_BUTTON_PRESS && e->button == 3 && app->menu) {
        openMenu(app, (GdkEvent*)e);
    }
    return TRUE;
}

gboolean onMotion(GtkWidget*, GdkEventMotion* e, gpointer data) {
    auto* app = static_cast<LinuxApp*>(data);
    if (app->pet.held) app->pet.drag({e->x_root, app->rootH - e->y_root});
    return TRUE;
}

void rebuildMenu(LinuxApp* app);
void showSettings(LinuxApp* app);

gboolean onHoverButton(GtkWidget*, GdkEventButton* e, gpointer data) {
    auto* app = static_cast<LinuxApp*>(data);
    if (e->button != 1) return TRUE;
    int i = Product::hoverButtonAt(e->x, e->y);
    if (e->type == GDK_BUTTON_PRESS) {
        app->hoverPressed = i;
        app->hoverIndex = i;
        Product::hoverPress(app->pet.hoverMachine, i);
        return TRUE;
    }
    if (e->type != GDK_BUTTON_RELEASE) return TRUE;
    int activated = Product::hoverRelease(app->pet.hoverMachine, i, i >= 0 && i == app->hoverPressed);
    app->hoverPressed = -1;
    if (activated == 0 && app->menu) openMenu(app, (GdkEvent*)e);
    else if (activated == 1) app->pet.togglePass();
    else if (activated == 2) app->pet.toggleHide();
    else if (activated == 3) confirmQuit(app);
    return TRUE;
}

GtkWidget* makePopup(const char* title, int w, int h) {
    GtkWidget* win = gtk_window_new(GTK_WINDOW_POPUP);
    gtk_window_set_title(GTK_WINDOW(win), title);
    gtk_window_set_default_size(GTK_WINDOW(win), w, h);
    gtk_window_set_keep_above(GTK_WINDOW(win), TRUE);
    gtk_window_set_skip_taskbar_hint(GTK_WINDOW(win), TRUE);
    gtk_window_set_accept_focus(GTK_WINDOW(win), FALSE);
    gtk_window_set_focus_on_map(GTK_WINDOW(win), FALSE);
    gtk_window_set_type_hint(GTK_WINDOW(win), GDK_WINDOW_TYPE_HINT_UTILITY);
    gtk_widget_set_app_paintable(win, TRUE);
    GdkScreen* screen = gtk_widget_get_screen(win);
    GdkVisual* vis = gdk_screen_get_rgba_visual(screen);
    if (vis) gtk_widget_set_visual(win, vis);
    return win;
}


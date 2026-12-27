#include "linux_app.hpp"
#include <cstdlib>

static void importZipFile(LinuxApp* app, const char* path) {
    app->pet.importZip(path, [app](const std::string& name) {
        auto* dialog = gtk_message_dialog_new(app->settingsWindow ? GTK_WINDOW(app->settingsWindow) : nullptr,
            GTK_DIALOG_MODAL, GTK_MESSAGE_QUESTION, GTK_BUTTONS_NONE,
            "更新「%s」？原資料夾會保留在 packs 下的隱藏備份。", name.c_str());
        gtk_dialog_add_button(GTK_DIALOG(dialog), "取消", GTK_RESPONSE_CANCEL);
        gtk_dialog_add_button(GTK_DIALOG(dialog), "更新", GTK_RESPONSE_ACCEPT);
        bool ok = gtk_dialog_run(GTK_DIALOG(dialog)) == GTK_RESPONSE_ACCEPT;
        gtk_widget_destroy(dialog);
        return ok;
    });
    app->watchPack();
    refreshSettingsStatus(app);
}

static int selectedReminder(LinuxApp* app) {
    const char* id = gtk_combo_box_get_active_id(GTK_COMBO_BOX(app->reminderList));
    return id ? std::atoi(id) : -1;
}

static void updateReminderButtons(LinuxApp* app) {
    int id = selectedReminder(app);
    gtk_widget_set_sensitive(app->pauseReminder, id > 0);
    gtk_widget_set_sensitive(app->settingsReminderCancel, id > 0);
    for (const auto& r : app->pet.reminders) if (r.id == id)
        gtk_button_set_label(GTK_BUTTON(app->pauseReminder), r.remaining < 0 ? "暫停" : "恢復");
}

void buildMenu(LinuxApp* app) { rebuildMenu(app); }

void refreshSettingsStatus(LinuxApp* app) {
    if (!app->settingsWindow) return;
    const auto reminder = app->pet.reminderStatus();
    const auto running = std::count_if(app->pet.reminders.begin(), app->pet.reminders.end(),
        [](const Companion::Reminder& r) { return r.remaining < 0; });
    auto summary = std::string("進行中 ") + std::to_string(running) + " 筆 · 暫停 " +
        std::to_string(app->pet.reminders.size() - running) + " 筆";
    summary += "\n" + (reminder.empty() ? (app->pet.reminders.empty() ? std::string("目前沒有提醒") : std::string("所有提醒均已暫停")) : reminder);
    gtk_label_set_text(GTK_LABEL(app->settingsReminderStatus), summary.c_str());
    if (app->repeatWaterButton && app->repeatRestButton) {
        const bool water = app->pet.hasRecurringReminder("water", 2700), rest = app->pet.hasRecurringReminder("rest", 3600);
        gtk_widget_set_sensitive(app->repeatWaterButton, !water);
        gtk_button_set_label(GTK_BUTTON(app->repeatWaterButton), water ? "每 45 分鐘喝水（已建立）" : "每 45 分鐘喝水");
        gtk_widget_set_sensitive(app->repeatRestButton, !rest);
        gtk_button_set_label(GTK_BUTTON(app->repeatRestButton), rest ? "每 60 分鐘休息（已建立）" : "每 60 分鐘休息");
    }
    std::string rows;
    for (auto& r : app->pet.reminders) rows += std::to_string(r.id) + r.summary() + "\n";
    if (rows != app->reminderRows) {
        app->reminderRows = rows;
        auto id = std::to_string(selectedReminder(app));
        auto box = GTK_COMBO_BOX_TEXT(app->reminderList);
        gtk_combo_box_text_remove_all(box);
        for (auto& r : app->pet.reminders)
            gtk_combo_box_text_append(box, std::to_string(r.id).c_str(), r.summary().c_str());
        gtk_combo_box_set_active_id(GTK_COMBO_BOX(box), id.c_str());
    }
    updateReminderButtons(app);
    std::string pack = app->pet.packDetails();
    if (!app->pet.packProgress.empty()) pack += "\n" + app->pet.packProgress;
    if (!app->pet.packError.empty()) pack += "\n未切換角色：" + app->pet.packError;
    gtk_label_set_text(GTK_LABEL(app->settingsPackStatus), pack.c_str());
    std::string size = "目前畫布寬度：" + std::to_string(app->pet.widthPt) + " px";
    if (app->pet.deferredWidth) size += " · 待套用 " + std::to_string(*app->pet.deferredWidth) + " px";
    gtk_label_set_text(GTK_LABEL(app->settingsSizeStatus), size.c_str());
    if (app->settingsSizeSpin && !gtk_widget_has_focus(app->settingsSizeSpin)) {
        app->settingsUpdating = true;
        gtk_spin_button_set_value(GTK_SPIN_BUTTON(app->settingsSizeSpin),
            app->pet.deferredWidth.value_or(app->pet.widthPt));
        app->settingsUpdating = false;
    }
    std::string hoyo = app->pet.hoyolabLinked
        ? "UID " + app->pet.maskedRole() + " · " + zzzServerTitle(app->pet.hoyolabServer) + "\n" + app->pet.hoyolabStatus(false)
        : "未連動 HoYoLAB（手動提醒仍可使用）";
    if (!app->pet.hoyolabLinkStatus.empty()) hoyo += "\n" + app->pet.hoyolabLinkStatus;
    gtk_label_set_text(GTK_LABEL(app->settingsHoyoStatus), hoyo.c_str());
    gtk_button_set_label(GTK_BUTTON(app->settingsHoyoButton),
        app->pet.hoyolabLinked ? "更改 HoYoLAB 連動…" : "連動 HoYoLAB 即時電量…");
    gtk_widget_set_sensitive(app->settingsHoyoUnlink, app->pet.hoyolabLinked || !app->pet.hoyolabError.empty() || app->pet.hoyolabLinkPending);
}

void showSettings(LinuxApp* app) {
    if (app->settingsWindow) {
        refreshSettingsStatus(app);
        gtk_window_present(GTK_WINDOW(app->settingsWindow));
        return;
    }
    GtkWidget* win = gtk_window_new(GTK_WINDOW_TOPLEVEL);
    app->settingsWindow = win;
    app->reminderRows.clear();
    gtk_drag_dest_set(win, GTK_DEST_DEFAULT_ALL, nullptr, 0, GDK_ACTION_COPY);
    gtk_drag_dest_add_uri_targets(win);
    g_signal_connect(win, "drag-data-received", G_CALLBACK(+[](GtkWidget*, GdkDragContext*, gint, gint,
            GtkSelectionData* selection, guint, guint, gpointer d) {
        auto* a = static_cast<LinuxApp*>(d);
        auto uris = gtk_selection_data_get_uris(selection);
        auto path = uris && uris[0] && !uris[1] ? g_filename_from_uri(uris[0], nullptr, nullptr) : nullptr;
        if (path) importZipFile(a, path);
        else a->pet.rejectPack("請一次拖入一個本機 ZIP");
        g_free(path);
        g_strfreev(uris);
    }), app);
    g_signal_connect(win, "destroy", G_CALLBACK(+[](GtkWidget*, gpointer d) {
        auto* app = static_cast<LinuxApp*>(d);
        app->settingsWindow = app->settingsReminderStatus = app->settingsReminderCancel =
            app->settingsPackStatus = app->settingsSizeStatus = app->settingsSizeSpin = app->settingsHoyoStatus =
            app->settingsHoyoButton = app->settingsHoyoUnlink = app->repeatWaterButton = app->repeatRestButton = nullptr;
    }), app);
    gtk_window_set_title(GTK_WINDOW(win), "桌寵 設定");
    gtk_window_set_default_size(GTK_WINDOW(win), 550, 460);
    GtkWidget* notebook = gtk_notebook_new();
    gtk_container_add(GTK_CONTAINER(win), notebook);
    auto page = [&](const char* title) {
        GtkWidget* box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 6);
        gtk_container_set_border_width(GTK_CONTAINER(box), 12);
        GtkWidget* scroll = gtk_scrolled_window_new(nullptr, nullptr);
        gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(scroll), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
        gtk_container_add(GTK_CONTAINER(scroll), box);
        gtk_notebook_append_page(GTK_NOTEBOOK(notebook), scroll, gtk_label_new(title));
        return box;
    };
    auto check = [&](GtkWidget* box, const char* title, bool on, GCallback cb) {
        GtkWidget* b = gtk_check_button_new_with_label(title);
        gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(b), on);
        g_signal_connect(b, "toggled", cb, app);
        gtk_box_pack_start(GTK_BOX(box), b, FALSE, FALSE, 0);
    };
    auto label = [&](GtkWidget* box, const char* title) {
        GtkWidget* w = gtk_label_new(title);
        gtk_label_set_xalign(GTK_LABEL(w), 0);
        gtk_label_set_line_wrap(GTK_LABEL(w), TRUE);
        gtk_label_set_max_width_chars(GTK_LABEL(w), 44);
        gtk_box_pack_start(GTK_BOX(box), w, FALSE, FALSE, 2);
        return w;
    };
    auto action = [&](GtkWidget* box, const char* title, GCallback callback) {
        GtkWidget* w = gtk_button_new_with_label(title);
        g_signal_connect(w, "clicked", callback, app);
        gtk_box_pack_start(GTK_BOX(box), w, FALSE, FALSE, 0);
        return w;
    };
    GtkWidget* general = page("一般");
    gtk_box_pack_start(GTK_BOX(general), gtk_label_new("快捷鍵預設未指定，可在此設定或清除。"), FALSE, FALSE, 0);
    GtkWidget* passBtn = gtk_button_new_with_label("設定穿透快捷鍵…");
    g_signal_connect(passBtn, "clicked", G_CALLBACK(+[](GtkWidget*, gpointer d) { captureHotkey(static_cast<LinuxApp*>(d), true); }), app);
    gtk_box_pack_start(GTK_BOX(general), passBtn, FALSE, FALSE, 0);
    GtkWidget* hideBtn = gtk_button_new_with_label("設定收起快捷鍵…");
    g_signal_connect(hideBtn, "clicked", G_CALLBACK(+[](GtkWidget*, gpointer d) { captureHotkey(static_cast<LinuxApp*>(d), false); }), app);
    gtk_box_pack_start(GTK_BOX(general), hideBtn, FALSE, FALSE, 0);
    GtkWidget* clearBtn = gtk_button_new_with_label("清除快捷鍵");
    g_signal_connect(clearBtn, "clicked", G_CALLBACK(+[](GtkWidget*, gpointer d) {
        auto* app = static_cast<LinuxApp*>(d);
        app->pet.passHotkey = {};
        app->pet.hideHotkey = {};
        app->pet.savePrefs();
        registerHotkeys(app);
    }), app);
    gtk_box_pack_start(GTK_BOX(general), clearBtn, FALSE, FALSE, 0);
    GtkWidget* replay = gtk_button_new_with_label("重播操作提示");
    g_signal_connect(replay, "clicked", G_CALLBACK(+[](GtkWidget*, gpointer d) {
        auto* app = static_cast<LinuxApp*>(d);
        app->pet.seenIntro = false;
        app->pet.introAt = 0;
        app->pet.maybeShowIntro(app->pet.host->uptime());
    }), app);
    gtk_box_pack_start(GTK_BOX(general), replay, FALSE, FALSE, 0);
    GtkWidget* appear = page("外觀");
    GtkWidget* sizeLabel = gtk_label_new_with_mnemonic("角色畫布寬度（px，108–216；標準 144）");
    gtk_label_set_xalign(GTK_LABEL(sizeLabel), 0);
    gtk_box_pack_start(GTK_BOX(appear), sizeLabel, FALSE, FALSE, 0);
    GtkWidget* size = gtk_spin_button_new_with_range(108, 216, 1);
    app->settingsSizeSpin = size;
    gtk_label_set_mnemonic_widget(GTK_LABEL(sizeLabel), size);
    gtk_spin_button_set_value(GTK_SPIN_BUTTON(size), app->pet.widthPt);
    g_signal_connect(size, "value-changed", G_CALLBACK(+[](GtkSpinButton* s, gpointer d) {
        auto* app = static_cast<LinuxApp*>(d);
        if (app->settingsUpdating) return;
        app->pet.setWidth(gtk_spin_button_get_value_as_int(s));
        refreshSettingsStatus(app);
    }), app);
    gtk_box_pack_start(GTK_BOX(appear), size, FALSE, FALSE, 0);
    app->settingsSizeStatus = label(appear, "");
    GtkWidget* sizes = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 6);
    for (const auto& preset : std::vector<std::pair<const char*, int>>{{"小 108", 108}, {"標準 144", 144}, {"中大 180", 180}, {"大 216", 216}}) {
        GtkWidget* button = gtk_button_new_with_label(preset.first);
        g_object_set_data(G_OBJECT(button), "width-px", GINT_TO_POINTER(preset.second));
        g_signal_connect(button, "clicked", G_CALLBACK(+[](GtkWidget* w, gpointer d) {
            gtk_spin_button_set_value(GTK_SPIN_BUTTON(d), GPOINTER_TO_INT(g_object_get_data(G_OBJECT(w), "width-px")));
        }), size);
        gtk_box_pack_start(GTK_BOX(sizes), button, TRUE, TRUE, 0);
    }
    gtk_box_pack_start(GTK_BOX(appear), sizes, FALSE, FALSE, 0);
    label(appear, "若角色正在拖曳或走路，會在動作完成後調整。");
    check(appear, "浮動工具列", app->pet.hoverChrome, G_CALLBACK(+[](GtkToggleButton* b, gpointer d) {
        auto* app = static_cast<LinuxApp*>(d);
        app->pet.hoverChrome = gtk_toggle_button_get_active(b);
        app->pet.savePrefs();
    }));
    check(appear, "減少動態效果", app->pet.reduceMotion, G_CALLBACK(+[](GtkToggleButton* b, gpointer d) {
        auto* app = static_cast<LinuxApp*>(d);
        app->pet.reduceMotion = gtk_toggle_button_get_active(b);
        app->pet.queuedAction.reset();
        app->pet.savePrefs();
    }));
    GtkWidget* character = page("角色與台詞");
    app->settingsPackStatus = label(character, "");
    action(character, "匯入角色包 ZIP…（也可以拖入設定視窗）", G_CALLBACK(+[](GtkWidget*, gpointer d) {
        auto* a = static_cast<LinuxApp*>(d);
        auto* chooser = gtk_file_chooser_dialog_new("匯入角色包", GTK_WINDOW(a->settingsWindow),
            GTK_FILE_CHOOSER_ACTION_OPEN, "取消", GTK_RESPONSE_CANCEL, "匯入", GTK_RESPONSE_ACCEPT, nullptr);
        auto* filter = gtk_file_filter_new();
        gtk_file_filter_add_pattern(filter, "*.[zZ][iI][pP]");
        gtk_file_chooser_add_filter(GTK_FILE_CHOOSER(chooser), filter);
        if (gtk_dialog_run(GTK_DIALOG(chooser)) == GTK_RESPONSE_ACCEPT) {
            auto path = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(chooser));
            if (path) importZipFile(a,path);
            g_free(path);
        }
        gtk_widget_destroy(chooser);
    }));
    label(character, "可直接選擇已解壓、含 manifest.json 的角色包。程式會先驗證，失敗時保留原角色；請保留所選資料夾。");
    action(character, "選擇角色包資料夾…", G_CALLBACK(+[](GtkWidget*, gpointer d) { choosePackFolder(static_cast<LinuxApp*>(d)); }));
    action(character, "貼上角色包資料夾路徑…", G_CALLBACK(+[](GtkWidget*, gpointer d) { choosePackPath(static_cast<LinuxApp*>(d)); }));
    action(character, "打開角色包資料夾", G_CALLBACK(+[](GtkWidget*, gpointer d) { openPackFolder(static_cast<LinuxApp*>(d)); }));
    action(character, "回到德蕾琪娜（內建）", G_CALLBACK(+[](GtkWidget*, gpointer d) { static_cast<LinuxApp*>(d)->selectBuiltin(); }));
    action(character, "編輯目前角色台詞…", G_CALLBACK(+[](GtkWidget*, gpointer d) { openDialogueFile(static_cast<LinuxApp*>(d)); }));
    action(character, "重新載入台詞", G_CALLBACK(+[](GtkWidget*, gpointer d) { static_cast<LinuxApp*>(d)->pet.selectDialogue(false); }));
    action(character, "恢復內建台詞（保留自訂檔）", G_CALLBACK(+[](GtkWidget*, gpointer d) { static_cast<LinuxApp*>(d)->pet.selectDialogue(true); }));
    GtkWidget* behavior = page("行為");
    auto lifeNote = Product::lifeAnnotation({app->pet.lifeEnabled, app->pet.lowPower(), app->pet.quiet()});
    check(behavior, "自主動作", app->pet.lifeEnabled, G_CALLBACK(+[](GtkToggleButton* b, gpointer d) {
        auto* app = static_cast<LinuxApp*>(d);
        app->pet.lifeEnabled = gtk_toggle_button_get_active(b);
        app->pet.savePrefs();
    }));
    if (!lifeNote.empty()) gtk_box_pack_start(GTK_BOX(behavior), gtk_label_new(lifeNote.c_str()), FALSE, FALSE, 0);
    check(behavior, "靠近游標", app->pet.approachCursor, G_CALLBACK(+[](GtkToggleButton* b, gpointer d) {
        auto* app = static_cast<LinuxApp*>(d);
        app->pet.approachCursor = gtk_toggle_button_get_active(b);
        app->pet.exploreEnabled = app->pet.approachCursor || app->pet.seekSill;
        app->pet.savePrefs();
    }));
    check(behavior, "自己找窗沿", app->pet.seekSill, G_CALLBACK(+[](GtkToggleButton* b, gpointer d) {
        auto* app = static_cast<LinuxApp*>(d);
        app->pet.seekSill = gtk_toggle_button_get_active(b);
        app->pet.exploreEnabled = app->pet.approachCursor || app->pet.seekSill;
        app->pet.savePrefs();
    }));
    check(behavior, "觸摸分區與輕撫", app->pet.strokesEnabled, G_CALLBACK(+[](GtkToggleButton* b, gpointer d) {
        auto* app = static_cast<LinuxApp*>(d);
        app->pet.strokesEnabled = gtk_toggle_button_get_active(b);
        app->pet.savePrefs();
    }));
    check(behavior, "眼神注視", app->pet.responsive, G_CALLBACK(+[](GtkToggleButton* b, gpointer d) {
        auto* app = static_cast<LinuxApp*>(d);
        app->pet.responsive = gtk_toggle_button_get_active(b);
        app->pet.savePrefs();
    }));
    check(behavior, "安靜模式", app->pet.mode == CompanionMode::Quiet, G_CALLBACK(+[](GtkToggleButton* b, gpointer d) {
        static_cast<LinuxApp*>(d)->pet.setMode(gtk_toggle_button_get_active(b) ? CompanionMode::Quiet : CompanionMode::Free);
    }));
    GtkWidget* desktop = page("桌面");
    check(desktop, "永遠置頂", app->pet.pinned, G_CALLBACK(+[](GtkToggleButton* b, gpointer d) {
        auto* app = static_cast<LinuxApp*>(d);
        bool want = gtk_toggle_button_get_active(b);
        if (want != app->pet.pinned) app->pet.togglePinned();
        if (app->panel) gtk_window_set_keep_above(GTK_WINDOW(app->panel), app->pet.pinned);
    }));
    check(desktop, "遊戲與全螢幕時避讓", app->pet.avoidFullscreen, G_CALLBACK(+[](GtkToggleButton* b, gpointer d) {
        auto* app = static_cast<LinuxApp*>(d);
        app->pet.avoidFullscreen = gtk_toggle_button_get_active(b);
        app->pet.savePrefs();
        app->pet.refreshActivity(true);
    }));
    check(desktop, "電池供電時暫停自主動作", app->pet.batterySaver, G_CALLBACK(+[](GtkToggleButton* b, gpointer d) {
        auto* app = static_cast<LinuxApp*>(d);
        app->pet.batterySaver = gtk_toggle_button_get_active(b);
        app->pet.savePrefs();
    }));
    GtkWidget* remind = page("提醒");
    app->settingsReminderStatus = label(remind, "");
    app->reminderList = gtk_combo_box_text_new();
    gtk_box_pack_start(GTK_BOX(remind), app->reminderList, FALSE, FALSE, 0);
    app->pauseReminder = action(remind, "暫停", G_CALLBACK(+[](GtkWidget*, gpointer d) {
        auto* a = static_cast<LinuxApp*>(d);
        a->pet.editReminder(selectedReminder(a), false);
        refreshSettingsStatus(a);
    }));
    app->settingsReminderCancel = action(remind, "刪除所選提醒", G_CALLBACK(+[](GtkWidget*, gpointer d) {
        auto* a = static_cast<LinuxApp*>(d);
        a->pet.editReminder(selectedReminder(a), true);
        refreshSettingsStatus(a);
    }));
    g_signal_connect(app->reminderList, "changed", G_CALLBACK(+[](GtkComboBox*, gpointer d) {
        updateReminderButtons(static_cast<LinuxApp*>(d));
    }), app);
    app->repeatWaterButton = action(remind, "每 45 分鐘喝水", G_CALLBACK(+[](GtkWidget*, gpointer d) {
        auto* a = static_cast<LinuxApp*>(d);
        a->pet.remind("water", 45, true);
        refreshSettingsStatus(a);
    }));
    app->repeatRestButton = action(remind, "每 60 分鐘休息", G_CALLBACK(+[](GtkWidget*, gpointer d) {
        auto* a = static_cast<LinuxApp*>(d);
        a->pet.remind("rest", 60, true);
        refreshSettingsStatus(a);
    }));
    GtkWidget* rest = gtk_button_new_with_label("25 分鐘後提醒休息");
    g_signal_connect(rest, "clicked", G_CALLBACK(+[](GtkWidget*, gpointer d) { requestReminder(static_cast<LinuxApp*>(d), "rest", 25); }), app);
    gtk_box_pack_start(GTK_BOX(remind), rest, FALSE, FALSE, 0);
    GtkWidget* water = gtk_button_new_with_label("45 分鐘後提醒喝水");
    g_signal_connect(water, "clicked", G_CALLBACK(+[](GtkWidget*, gpointer d) { requestReminder(static_cast<LinuxApp*>(d), "water", 45); }), app);
    gtk_box_pack_start(GTK_BOX(remind), water, FALSE, FALSE, 0);
    GtkWidget* energyBtn = gtk_button_new_with_label("手動輸入目前電量…");
    g_signal_connect(energyBtn, "clicked", G_CALLBACK(+[](GtkWidget*, gpointer d) { promptManualEnergy(static_cast<LinuxApp*>(d)); }), app);
    gtk_box_pack_start(GTK_BOX(remind), energyBtn, FALSE, FALSE, 0);
    app->settingsHoyoButton = action(remind, "連動 HoYoLAB 即時電量…", G_CALLBACK(+[](GtkWidget*, gpointer d) {
        promptHoYoLAB(static_cast<LinuxApp*>(d));
    }));
    app->settingsHoyoUnlink = action(remind, "解除或取消 HoYoLAB 連動", G_CALLBACK(+[](GtkWidget*, gpointer d) {
        auto* app = static_cast<LinuxApp*>(d);
        if (app->pet.hoyolabLinkPending) app->pet.cancelHoYoLABLink();
        else unlinkHoYoLABFromUI(app);
        refreshSettingsStatus(app);
    }));
    app->settingsHoyoStatus = label(remind, "");
    GtkWidget* support = page("支援");
    gtk_box_pack_start(GTK_BOX(support), gtk_label_new(Product::bundledVersionLabel().c_str()), FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(support), gtk_label_new("偏好存在本機設定檔。HoYoLAB 憑證存在 Secret Service。"), FALSE, FALSE, 0);
    GtkWidget* reset = gtk_button_new_with_label("重設為預設值…");
    g_signal_connect(reset, "clicked", G_CALLBACK(+[](GtkWidget*, gpointer d) {
        auto* app = static_cast<LinuxApp*>(d);
        GtkWidget* dlg = gtk_message_dialog_new(app->settingsWindow ? GTK_WINDOW(app->settingsWindow) : nullptr, GTK_DIALOG_MODAL, GTK_MESSAGE_QUESTION, GTK_BUTTONS_OK_CANCEL, "%s", Product::resetConfirmationText().c_str());
        if (gtk_dialog_run(GTK_DIALOG(dlg)) == GTK_RESPONSE_OK) app->pet.resetToDefaults();
        gtk_widget_destroy(dlg);
    }), app);
    gtk_box_pack_start(GTK_BOX(support), reset, FALSE, FALSE, 0);
    gtk_widget_show_all(win);
    refreshSettingsStatus(app);
}

void showDesktopSettings(LinuxApp* app) {
    showSettings(app);
    if (!app->settingsWindow) return;
    auto* notebook = gtk_bin_get_child(GTK_BIN(app->settingsWindow));
    if (!GTK_IS_NOTEBOOK(notebook)) return;
    for (int i = 0; i < gtk_notebook_get_n_pages(GTK_NOTEBOOK(notebook)); ++i) {
        auto* page = gtk_notebook_get_nth_page(GTK_NOTEBOOK(notebook), i);
        const char* label = gtk_notebook_get_tab_label_text(GTK_NOTEBOOK(notebook), page);
        if (label && std::string(label) == "桌面") {
            gtk_notebook_set_current_page(GTK_NOTEBOOK(notebook), i);
            return;
        }
    }
}

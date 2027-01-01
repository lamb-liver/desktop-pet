#pragma once
#include "win_util.hpp"

struct WinApp;
struct Companion;

void promptHoYoLAB(WinApp& app, HWND hwnd);
void unlinkHoYoLABFromUI(WinApp& app, HWND hwnd);
void promptManualEnergy(WinApp& app, HWND hwnd);
void chooseExternalPack(WinApp& app, HWND hwnd);
void resolveStartupPack(Companion& pet);
void showSettings(WinApp& app, HWND hwnd);
void showMenu(WinApp& app, HWND hwnd);
void addTrayIcon(WinApp* app);
int runKeyPresent();
LRESULT CALLBACK panelProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
LRESULT CALLBACK hoverProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
LRESULT CALLBACK trayProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
HWND makeLayered(WinApp& app, const wchar_t* cls, const wchar_t* title, WNDPROC proc, bool clickThrough = false);
void registerHotkeys(WinApp* app);
bool captureHotkey(WinApp* app, bool pass);
void unregisterHotkeys(WinApp* app);
void showRecovery(WinApp* app);

enum MenuCmd : int {
    CMD_GREETING = 1,
    CMD_STRETCH = 2,
    CMD_TUCK = 3,
    CMD_MODE_FREE = 10,
    CMD_MODE_STAY = 11,
    CMD_MODE_QUIET = 12,
    CMD_WIDTH_108 = 20,
    CMD_WIDTH_144 = 21,
    CMD_WIDTH_180 = 22,
    CMD_WIDTH_216 = 23,
    CMD_TOGGLE_PASS = 30,
    CMD_TOGGLE_HIDE = 31,
    CMD_REST = 32,
    CMD_WATER = 33,
    CMD_ROAM = 34,
    CMD_FLOOR = 35,
    CMD_HELP = 36,
    CMD_MANUAL_ENERGY = 37,
    CMD_LOAD_FOLDER = 38,
    CMD_SHOW_PET = 40,
    CMD_RECOVER_INTERACTION = 41,
    CMD_RULES = 42,
    CMD_CAPTURE_PASS = 43,
    CMD_CAPTURE_HIDE = 44,
    CMD_CLEAR_HOTKEYS = 45,
    CMD_CANCEL_ACTION = 46,
    CMD_HIDE_10 = 50,
    CMD_HIDE_30 = 51,
    CMD_HIDE_60 = 52,
    CMD_PASS_10 = 53,
    CMD_STAY_SILL = 60,
    CMD_RISE = 61,
    CMD_SETTINGS = 70,
    CMD_REPLAY_TIPS = 71,
    CMD_RESET = 72,
    CMD_OPEN_DIALOGUE = 73,
    CMD_RELOAD_DIALOGUE = 74,
    CMD_DEFAULT_DIALOGUE = 75,
    CMD_CHECK_DIALOGUE = 76,
    CMD_LINK = 80,
    CMD_UNLINK = 81,
    CMD_CANCEL_LINK = 82,
    CMD_APPROACH = 83,
    CMD_SEEK_SILL = 84,
    CMD_PIN = 85,
    CMD_QUIT = 99,
    CMD_PACK_BUILTIN = 100,
    CMD_OPEN_PACKS = 181,
    CMD_PACK_HELP = 183,
    CMD_PACK_FIRST = 0x1000,
    CMD_PACK_LAST = 0xefff,
};

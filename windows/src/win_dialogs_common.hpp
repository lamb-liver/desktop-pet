#pragma once
#include "win_util.hpp"
#include <optional>

std::wstring getWindowText(HWND control);
void runModalWindow(HWND dialog, HWND owner, HWND focus);
std::optional<std::wstring> promptText(HWND owner, const wchar_t* title, const wchar_t* hint);
std::string pickPackFolder(HWND owner);
INT_PTR CALLBACK choiceProc(HWND dialog, UINT message, WPARAM wp, LPARAM lp);

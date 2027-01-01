#pragma once
#include "win_util.hpp"
#include <cstdint>
#include <vector>

struct Canvas;
struct WinApp;

struct Surface {
    Surface() = default;
    Surface(const Surface&) = delete;
    Surface& operator=(const Surface&) = delete;
    ~Surface() { reset(); }
    bool resize(int width, int height);
    void reset();


    HBITMAP dib = nullptr;
    HDC screen = nullptr;
    HDC mem = nullptr;
    void* bits = nullptr;
    int w = 0, h = 0;
    int x = 0, y = 0;
    bool placed = false;
    std::vector<uint8_t> pixels;
};

HBITMAP createDib32(HDC dc, int width, int height, void*& bits);
void present(WinApp* app, HWND hwnd, const Canvas& c, int x, int y);
void setTransparent(HWND hwnd, bool pass);
int paintHintText(Canvas& c, HFONT font, const std::wstring& text, int left);

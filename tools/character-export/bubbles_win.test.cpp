// Run from the repository root. Uses only a screen DC for text metrics.
#define NOMINMAX
#include <windows.h>
#include "../../windows/src/win_decide.hpp"
#include "../../shared/rules.hpp"
#include "../../shared/json.hpp"
#include <fstream>
#include <iostream>
#include <map>
#include <stdexcept>

static std::string rows(const std::string& file) {
    if (file=="builtin") return Rules::Dialogue::builtIn;
    std::ifstream input(file);
    auto data=parseJson(std::string(std::istreambuf_iterator<char>(input),{}));
    std::string result;
    for (const auto& [event,list] : data.o)
        for (const auto& line : list.a)
            result += event+"|*|"+(line.type==Json::STR ? line.s : line.str("text"))+"\n";
    return result;
}

int main() {
    const auto fontPath=L"macos/fonts/NaikaiFont-Regular.ttf";
    if (!AddFontResourceExW(fontPath,FR_PRIVATE,nullptr)) {
        std::cerr << "Cannot load private NaikaiFont. Check working directory and font permissions.\n";
        return 2;
    }
    HDC dc=GetDC(nullptr);
    auto font=[](const wchar_t* family) {
        return CreateFontW(-16,0,0,0,FW_NORMAL,FALSE,FALSE,FALSE,DEFAULT_CHARSET,
            OUT_DEFAULT_PRECIS,CLIP_DEFAULT_PRECIS,ANTIALIASED_QUALITY,DEFAULT_PITCH|FF_DONTCARE,family);
    };
    auto normal=font(L"NaikaiFont"), notice=font(L"Microsoft JhengHei UI");
    if (!dc || !normal || !notice) return 3;
    auto old=SelectObject(dc,normal);
    const std::map<std::string,std::string> notices{
        {"water",""},{"rest",""},
        {"zzzBattery","絕區零電量已回滿（240/240）"},
        {"full","絕區零電量已回滿（240/240） · 已同步 (23:59)"}};
    int overflow=0;
    for (std::string file : {"builtin","packs/phoenix-fantasy/dialogue.json",
                             "tools/character-export/drafts/remielle-shadow-pool/dialogue.json"}) {
        int count=0, widest=0, checked=0, noSpace=0;
        std::istringstream input(rows(file));
        for (std::string line; std::getline(input,line); ) {
            auto i=line.find('|');
            if (i==std::string::npos) continue;
            auto event=line.substr(0,i);
            auto prefix=notices.find(event);
            SelectObject(dc,prefix==notices.end()?normal:notice);
            auto text=line.substr(line.find('|',i+1)+1);
            if (prefix!=notices.end() && !prefix->second.empty()) text=prefix->second;
            std::wstring w(text.size(),0);
            int n=MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,text.data(),int(text.size()),w.data(),int(w.size()));
            SIZE size{};
            if (!n || !GetTextExtentPoint32W(dc,w.data(),n,&size)) return 4;
            int width=hintWidthPx(size.cx,12);
            if (size.cx>width-20) ++overflow;
            ++count;
            widest=std::max(widest,width);
            for (int pt : {108,144,216}) for (Rect screen : {Rect{0,0,1920,1040},Rect{-1280,-360,1280,720}}) {
                double h=panelHeight(pt,288,file=="builtin"?312:346);
                for (double x : {screen.x,screen.midX()-pt/2.,screen.maxX()-pt})
                    for (double y : {screen.y,screen.maxY()-h}) {
                        Rect pet{x,y,double(pt),h};
                        auto box=Rules::bubble(pet,screen,width,32);
                        if (!box) {
                            if (std::max(x-screen.x,screen.maxX()-pet.maxX())>=width+6) return 5;
                            if (prefix==notices.end()) return 10; // only notices have fallback
                            auto left=std::clamp(x+(pt-width)/2.,screen.x,screen.maxX()-width);
                            if (left<screen.x || left+width>screen.maxX()) return 11;
                            ++noSpace;
                        } else if (!screen.contains(*box) || box->intersects(pet)) return 6;
                        ++checked;
                    }
            }
        }
        if (!count) return 7;
        std::cout<<file<<" rows="<<count<<" maxWidth="<<widest<<" checked="<<checked<<" noSpace="<<noSpace<<"\n";
    }
    SelectObject(dc,old);
    DeleteObject(normal); DeleteObject(notice); ReleaseDC(nullptr,dc);
    RemoveFontResourceExW(fontPath,FR_PRIVATE,nullptr);
    if (hintWidthPx(999,12)!=640 || Rules::bubble({220,0,200,200},{0,0,640,480},640,32)) return 8;
    std::cout<<"overflow="<<overflow<<"\n";
    return overflow ? 9 : 0;
}

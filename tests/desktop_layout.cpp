#include "../shared/desktop_layout.hpp"
#include "../shared/panel_frame.hpp"
#include <cassert>
#include "../shared/body_scale.h"
#include <cstdio>

int main() {
    using namespace DesktopLayout;
    assert(heldVariantChanged("wind",20,"wind",7*24+20,24));
    assert(!heldVariantChanged("wind",20,"wind",21,24));
    assert(heldVariantChanged("wind",20,"wriggle",20,24));
    assert(heldVariantChanged("wind",11,"wind",12,12));
    assert(!heldVariantChanged("wind",23,"wind",24,48));
    // Synthetic idle silhouette. The wings rise above the head and fill
    // most of the width, while only crown-to-sole distance drives size.
    uint8_t mask[64][128] = {};
    for (int y=2; y<56; ++y)
        for (int x=2; x<126; ++x)
            if (y<20 || (x>=32 && x<96)) mask[y][x] = 255;
    assert(petValidWalkSpeed(167.26125,476));
    assert(!petValidWalkSpeed(NAN,476) && !petValidWalkSpeed(-1,476) && !petValidWalkSpeed(1905,476));
    assert(std::abs(petWalkSpeed(167.26125,269,476)-94.52)<.02);
    const PetBodyScale winged{152,128,18,128,112};
    auto valid = [&](PetBodyScale b) {
        return petValidBody(b,256,128,.125,&mask[0][0],sizeof mask,128,64,24);
    };
    assert(valid(winged));
    for (double y : {0.,112.,120.,NAN*1.0}) {
        auto bad = winged; bad.crownY = y;
        assert(!valid(bad));
    }
    auto missing = winged;
    missing.soleX = 12;
    assert(!valid(missing));
    for (int pt : {108,144,180,216}) for (double dpi : {1.,1.25,1.5,2.}) {
        const auto size = petExtent(winged,256,128,pt,dpi);
        const PetBodyScale padded{152,140,38,140,132};
        const auto tallerCanvas = petExtent(padded,280,180,pt,dpi);
        // 20 rows of top padding and 32 at the bottom: same anatomical length.
        const auto foot = tallerCanvas.height * (180-padded.soleY)/180;
        const double floor = std::round(9*dpi-foot);
        const Rect work{0,0,5000,3200};
        const auto ground = resize({1000,0,size.width,size.height},work,tallerCanvas.width,tallerCanvas.height,.5,0,floor);
        assert(std::abs(ground.y+foot-9*dpi)<=.5);
        const double target = 152.*145/140*pt/144*dpi;
        assert(std::abs(94*size.height/128-target)<=.5);
        assert(std::abs(94*tallerCanvas.height/180-target)<=.5);
        assert(std::abs(size.width-2*size.height)<=1);
        const Rect area{0,0,5000,3200};
        const Rect old{1750,1250,200,180};
        auto placed = resize(old,area,size.width,size.height,.44,.31,std::nullopt);
        assert(std::abs(placed.x+placed.w*.44-1838)<1e-8);
        assert(std::abs(placed.y+placed.h*.31-1305.8)<1e-8);
        auto carried = drag({2000,1800},{80,108,200,180},true,area,size.width,size.height);
        assert(std::abs((2000-carried.frame.x)/size.width-.4)<1e-8);
        assert(std::abs((1800-carried.frame.y)/size.height-.6)<1e-8);
        const auto legacy = petExtent({},288,346,pt,dpi);
        assert(legacy.width == pt*dpi && legacy.height == std::round(std::round(pt*dpi)*346/288));
    }

    Rect area{-1200, 0, 1200, 900};
    Layout layout{area, 160, 200, .5, .3, .05, Safety::Platform::Windows};
    std::vector<ScreenInfo> screens{{"left","",area,area,1.5}};
    assert(screenAt(screens, {-400, 300}) == &screens.front());
    assert(!screenAt(screens, {10, 300}));
    auto moved = drag({-400,300}, {20,50,80,100}, true, area,160,200);
    assert(moved.frame.x == -440 && moved.frame.y == 200);
    auto edge = drag({-1,-30}, moved.anchor, false, area,160,200);
    assert(edge.frame.x == -160 && edge.frame.y == 0);
    auto scaled = resize({-600,200,100,160}, area, 200,320,.48,.32,std::nullopt);
    assert(std::abs((scaled.x+200*.48)-(-600+100*.48)) < 1e-8);
    assert(std::abs((scaled.y+320*.32)-(200+160*.32)) < 1e-8);
    auto resizedEdge = resize({-100,5,100,160}, area, 200,320,.5,0,7.);
    assert(resizedEdge.x+resizedEdge.w == 0 && resizedEdge.y == 7);


    ActivityWindow w;
    w.id = 7;
    w.bounds = {-1000,100,800,300};
    auto hidden = w;
    hidden.onScreen = false;
    auto windows = visibleWindows({hidden,w});
    assert(windows.size() == 1);
    auto hit = layout.sill(windows, {-600,400}, {});
    assert(hit && hit->id == 7 && layout.visitOrigin(*hit,0));
    assert(!layout.sill(windows, {-600,450}, {}));
    assert(layout.sill(windows, {-600,450}, Pt{-600,401}));
    assert(layout.follow(windows,{7,.5}).placement);
    windows.insert(windows.begin(), {8,{-660,330,120,180}});
    assert(!layout.sill(windows, {-600,400}, {}));
    auto blocked = layout.follow(windows,{7,.5});
    assert(!blocked.placement && blocked.grace == .20);
    assert(layout.follow({}, {7,.5}).grace == .08);
    assert(!layout.land({-1000,100,800,840}, -600));

    DropPlan plan(DropCause::LostSupport,300,1,0,31,-500,0,-1200,-160);
    assert(!fall(plan,0,12).contact);
    auto contact = fall(plan,plan.contactTime(),12);
    assert(contact.contact && !contact.finished && contact.origin.y == 12);
    assert(fall(plan,plan.duration(),12).finished);

    PanelFrame frame{};
    frame.pose.current = std::make_shared<LoadedClip>();
    auto stamp = frame.stamp();
    assert(stamp && stamp->matches(*frame.stamp()));
    frame.shadow.alpha = .5;
    assert(!stamp->matches(*frame.stamp()));
    stamp = frame.stamp();
    frame.pose.transform.tiltDeg = 2;
    assert(!stamp->matches(*frame.stamp()));
    frame.glyph = "!";
    assert(!frame.stamp());
    frame.glyph.clear();
    frame.pose.previous = frame.pose.current;
    assert(!frame.stamp());
    frame.pose = {};
    assert(stamp->clip.expired() && !stamp->matches(*stamp));
    puts("desktop layout and panel stamp PASS");
}

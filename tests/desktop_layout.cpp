#include "../shared/desktop_layout.hpp"
#include "../shared/panel_frame.hpp"
#include <cassert>
#include <cstdio>

int main() {
    using namespace DesktopLayout;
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

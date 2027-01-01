#include "../motion.hpp"
#include "../json.hpp"
#include <fstream>
#include <iostream>
#include <iterator>

int main(int argc, char** argv) {
    if (argc != 2) return 2;
    std::ifstream input(argv[1]);
    if (!input) return 2;
    const std::string data((std::istreambuf_iterator<char>(input)), {});
    const Json vectors = parseJson(data);
    auto close = [](double a, double b) { return std::abs(a-b) < 1e-9; };
    for (const auto& step : vectors.get("walk")->a) {
        if (!close(walkEaseFactor(step.num("elapsed"), step.num("remaining")), step.num("expected"))) return 1;
    }
    DragSway sway;
    sway.grip = Pt{0.514, 0.618};
    for (const auto& step : vectors.get("sway")->a) {
        sway.advance(step.num("vx"), step.num("dt"), step.flag("held"), step.num("freedom"));
        if (!close(sway.angle, step.num("angle"))) return 1;
    }
    for (const auto& step : vectors.get("scheduler")->a) {
        BehaviorScheduler scheduler;
        if (!step.str("remember").empty()) scheduler.remember(step.str("remember"));
        auto available = [&](const std::string& clip) {
            const auto& list = step.get("available")->a;
            return std::any_of(list.begin(), list.end(), [&](const Json& value) { return value.s == clip; });
        };
        if (scheduler.pick(step.num("rnd"), 14, 0, step.flag("stretch"), false, 0, false, false, available) != step.str("expected")) return 1;
    }
    std::cout << "PASS shared motion vectors (walk, pendulum, scheduler)\n";
}

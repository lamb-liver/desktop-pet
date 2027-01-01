#include "../motion.hpp"
#include "../json.hpp"
#include "../polish.hpp"
#include "../product.hpp"
#include "../pack_path.hpp"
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
    for (const auto& step : vectors.get("frameTimes")->a)
        if (!close(Polish::clampFrameDt(step.num("elapsed")), step.num("expected"))) return 1;
    for (const auto& step : vectors.get("energyInput")->a) {
        const auto check = Polish::validateManualEnergy(step.str("raw"), false);
        if (check.ok != (step.num("minutes") > 0) || check.minutesToFull != step.num("minutes")) return 1;
    }
    for (const auto& step : vectors.get("visibility")->a) {
        Product::StatusInput in;
        in.pass = {step.flag("manual"), step.flag("timed"), step.flag("rule")};
        in.quiet = step.flag("quiet");
        const auto rules = Polish::resolveRules({}, {in.pass.preferenceManual, in.pass.timed, in.pass.rule}, {true, in.quiet});
        if (rules.autonomous != step.flag("autonomous") || Product::statusSummary(in) != step.str("status") ||
            Product::recoveryAction(in) != step.str("action")) return 1;
    }
    Rules::TapRepeat taps;
    for (const auto& step : vectors.get("taps")->a)
        if (taps.note("coat", step.num("time")) != step.flag("repeatTap")) return 1;
    for (const auto& step : vectors.get("members")->a)
        if (safePackMember(step.str("path")) != step.flag("allowed")) return 1;
    std::cout << "PASS shared frame, energy, visibility, tap and path vectors\n";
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

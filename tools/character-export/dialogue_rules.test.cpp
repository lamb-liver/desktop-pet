// Run against an isolated pack fixture with the draft dialogue.json.
// Uses the actual shared loader and selector. No UI, preferences or account.
#include "../../shared/pack.hpp"
#include "../../shared/rules.hpp"
#include <iostream>
#include <map>
#include <set>
#include <stdexcept>

static void check(bool ok, const std::string& where) {
    if (!ok) throw std::runtime_error(where);
}

int main(int argc, char** argv) {
    if (argc != 3) return 2;
    PetPack pack;
    if (!pack.load(argv[1], std::string(argv[1]) + "/Extras")) {
        std::cerr << pack.error << "\n";
        return 1;
    }
    check(pack.dialogueWarning.empty(), "default dialogue");
    Rules::Dialogue base;
    base.useBuiltin = false;
    base.packDefault = pack.packDialogue;
    std::map<std::string,std::map<std::string,std::string>> groups;
    std::istringstream input(pack.packDialogue);
    int count = 0;
    for (std::string line; std::getline(input,line); ) {
        auto a = line.find('|'), b = line.find('|',a+1);
        groups[line.substr(0,a)][line.substr(b+1)] = line.substr(a+1,b-a-1);
        ++count;
    }
    check(count == std::stoi(argv[2]) && count > 0, "lost rows");
    int calls = 0;
    for (const auto& [key,lines] : groups) for (int hour=0; hour<24; ++hour) {
        auto d = base;
        std::set<std::string> expected, found;
        auto eligible = [&](const std::string& period) {
            return period == "*" || period == Rules::dayPartName(Rules::dayPart(hour));
        };
        for (const auto& [text,period] : lines)
            if (eligible(period)) expected.insert(text);
        for (size_t i=0; i<lines.size(); ++i) found.insert(d.candidate(key,hour,0,i));
        check(found == expected, "period: " + key);
        for (int i=0; i<8; ++i) {
            double now = i * Rules::kLineCooldown;
            auto text = d.candidate(key,hour,now,0);
            bool shoe = key == "leftShoe" || key == "rightShoe";
            bool legacyFallback = !pack.speech.oncePerPhase && groups.at("general").count(text);
            check(expected.count(text) || legacyFallback || (shoe && groups.at("shoe").count(text)
                  && eligible(groups.at("shoe").at(text))), "fallback: " + key);
            check(!d.memory.recent(text), "repeat: " + key);
            d.shown(text,now);
            check(d.candidate(key,hour,now+5,0).empty(), "cooldown");
            ++calls;
        }
    }
    auto d = base;
    // Above we exercised every raw row. Now exercise delivery as the controller does.
    d.speech = pack.speech;
    if (d.speech.oncePerPhase) {
        check(d.speech.specialPercent == 12 && d.speech.specialRows.size() == 10, "draft tiers");
        for (const auto& [key,rate] : d.speech.chance) {
            int spoken = 0;
            for (unsigned roll=0; roll<100; ++roll)
                if (!d.candidate(key,12,0,0,roll,99).empty()) ++spoken;
            check(spoken == rate, "rate: "+key);
        }
        for (auto& [key,lines] : groups) {
            for (int hour : {0,6,11,18}) {
                auto ordinary = d;
                for (int i=0;i<8;++i) {
                    auto line = ordinary.candidate(key,hour,i*6,0,0,99);
                    check(lines.count(line) || ((key=="leftShoe" || key=="rightShoe") &&
                          groups.at("shoe").count(line)), "ordinary pool: "+key);
                    ordinary.shown(line,i*6);
                }
            }
        }
        auto rare = d.candidate("pat",12,0,0,0,11);
        check(d.speech.specialRows.count("pat|*|"+rare) &&
              d.candidate("pat",12,0,0,0,12)!=rare, "tier threshold");
        auto memory = d;
        memory.shown(rare,0);
        check(memory.candidate("pat",12,6,0,0,0)!=rare,"rare cooldown");
        check(d.candidate("head",12,0,0,99,0).empty() &&
              !d.candidate("water",12,0,0,99,99).empty(),"silence doesn't consume notice");
    } else {
        check(d.speech.chance.empty() && d.speech.specialRows.empty(), "legacy profile");
        check(d.candidate("head",12,0,0,99,99)==base.candidate("head",12,0,0),"legacy choice");
    }
    Rules::TapRepeat taps;
    check(!taps.note("head",0), "tap");
    d.shown(d.candidate("head",10,0,0),0);
    check(!taps.note("head",1) && taps.note("head",2), "third tap");
    check(d.candidate("repeat",10,2,0).empty(), "rapid taps stay quiet");
    check(!d.candidate("repeat",10,6,0).empty(), "cooldown ends");
    Rules::GrabSpeech grab;
    grab.begin(10);
    grab.noteLift(true);
    check(grab.holdEvent(11).empty() && grab.holdEvent(16) == "hold", "hold");
    check(grab.releaseEvent(true,17) == "perch" && grab.releaseEvent(false,17) == "drop", "release");
    grab.end();
    grab.begin(20);
    check(grab.holdEvent(20.2) == "struggle", "unspoken lift");
    for (bool once : {true,false}) {
        grab.begin(30);
        int held=0, struggled=0;
        for(int tick=0;tick<1800;++tick) {
            auto phase=grab.takeHeldEvent(30+tick/30.0,once);
            held += phase=="hold";
            struggled += phase=="struggle";
        }
        check(once ? held==1 && struggled==1 : held>1 && struggled>1, "60 second drag");
        grab.begin(100);
        check(grab.takeHeldEvent(107,once)=="hold","new grab");
    }
    d.custom = "head|*|custom\n";
    check(d.candidate("head",12,30,0,99,99) == "custom" && d.candidate("pat",12,30,0).empty(), "custom override");
    std::cout << count << " rows; " << groups.size() << " events; " << calls << " selections OK\n";
}

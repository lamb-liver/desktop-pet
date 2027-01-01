// Use two original pack roots plus an isolated real-asset fixture with draft metadata.
// No Host is attached. All settings stay in memory.
#include "../../shared/companion.hpp"
#include <iostream>
#include <set>

int main(int argc,char** argv) {
    if (argc!=5) return 2;
    Companion app;
    std::set<std::string> prefs;
    std::string previous;
    for (int index : {1,3,4,3,1}) {
        if (!app.loadPack(argv[index],index==1 ? argv[2] : std::string(argv[index])+"/Extras")) return 3;
        if(index==4 && app.pack.manifest.walkSourceSpeedPxPerSecond>0) {
            const auto extent=app.pack.manifest.extent(144);
            if(std::abs(petWalkSpeed(app.pack.manifest.walkSourceSpeedPxPerSecond,extent.width,app.pack.manifest.frameWidth)-94.52)>.03) return 9;
        }
        auto key=app.dialoguePreferenceKey();
        if (key==previous || app.dialogue.speech.oncePerPhase!=(index==4) ||
            app.dialogue.useBuiltin!=(index==1) || !app.dialogue.custom.empty() ||
            app.interaction.grabSpeech.active || app.dialogue.memory.recent("previous")) return 4;
        bool first=prefs.insert(key).second;
        if (!first && app.prefs.str(key+".probe")!=std::to_string(index)) return 5;
        app.prefs.setStr(key+".probe",std::to_string(index));
        if (app.dialogue.candidate("head",12,10,0,0,99).empty() ||
            app.dialogue.candidate("head",12,10,0,99,99).empty()!=(index==4)) return 6;
        app.dialogue.custom="head|*|override\n";
        if (app.dialogue.candidate("head",12,10,0,99,99)!="override") return 7;
        app.dialogue.shown("previous",10);
        app.interaction.grabSpeech.begin(10);
        previous=key;
        std::cout<<app.currentPackId<<" OK\n";
    }
    return prefs.size()==3 ? 0 : 8;
}

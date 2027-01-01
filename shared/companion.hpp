#pragma once
#include "contact_clock.hpp"
#include "desktop_layout.hpp"
#include "release_pose.hpp"
#include "energy.hpp"
#include "geom.hpp"
#include "motion.hpp"
#include "pack.hpp"
#include "pack_loader.hpp"
#include "physics.hpp"
#include "polish.hpp"
#include "product.hpp"
#include "safety.hpp"
#include "settings.hpp"
#include "shield.hpp"
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

struct Canvas;
struct PanelFrame;
struct SpritePose;

enum class PetState { Idle, StartWalk, Walk, StopWalk, Action, SitDown, Perched, Rising, Hopping, Falling, Landing };
enum class CompanionMode { Free, Stay, Quiet };

struct Host {
    virtual ~Host() = default;
    virtual double uptime() = 0;
    virtual double unixNow() = 0;
    virtual Pt cursor() = 0;          // y-up
    virtual int buttons() = 0;
    virtual std::vector<ScreenInfo> screens() = 0;
    virtual std::vector<ActivityWindow> windows() = 0;
    virtual std::optional<int> frontPid() = 0;
    virtual bool frontIsSystem() = 0;
    virtual bool classifyGame(const ActivityWindow& w) = 0;
    virtual bool onBattery() = 0;
    virtual void place(Rect frame) = 0;
    virtual void setVisible(bool visible) = 0;
    virtual void setPassThrough(bool pass) = 0;
    virtual void cancelCapture() {}
    virtual void hideChrome() {}
    virtual void requestRedraw() = 0;
    virtual void showHint(const std::string& text, const std::string& glyph, double seconds, bool battery, double frac) = 0;
    virtual bool showDialogue(const std::string& text, bool notice, bool battery) = 0;
    virtual Pt doubleClickTolerance() const { return {4, 4}; }
    virtual double doubleClickInterval() const { return 0.35; }
    virtual void announcePass(bool passing) = 0;
    virtual void syncChrome() = 0;
    virtual std::string configDir() = 0;
    virtual std::string packsDir() { return configDir() + "/packs"; }
    virtual bool secretRead(const std::string& account, std::string& value) = 0;
    virtual bool secretWrite(const std::string& account, const std::string& value) = 0;
    virtual bool secretDelete(const std::string& account, std::string& error) = 0;
    virtual void httpGetNote(const std::string& role, const std::string& server, const std::string& uid,
                             const std::string& token, std::function<void(bool, ZZZNote, std::string)> done) = 0;
    virtual void httpValidateNote(const std::string& role, const std::string& server, const std::string& uid,
                                 const std::string& token, std::function<void(bool, ZZZNote, std::string)> done) {
        httpGetNote(role, server, uid, token, std::move(done));
    }
    virtual void cancelNoteRefresh() {}
    virtual void cancelNoteValidation() {}
};

struct Companion {
    struct InteractionState {
        bool dragged = false;
        std::optional<Pt> held;
        Pt grabStart, lastPointer;
        DragMotion dragMotion;
        FollowThrough motion;
        HeldVariantGate windGate;
        double liftTime = 0, dragTilt = 0, lastGrabUpdate = 0;
        PettingDetector petting;
        std::optional<Pt> lastUserCursor;
        HeadStroke strokes;
        bool grabMayStroke = false, grabMoved = false;
        std::optional<std::string> grabStrokeReply;
        PetTouch grabbedZone = PetTouch::Coat;
        std::string grabbedDialogue = "coat";
        bool secondAtAnchor = false;
        std::string tapActionID;
        Rules::TapRepeat tapRepeat;
        Rules::GrabSpeech grabSpeech;
        double singleTapUntil = 0;
        std::optional<unsigned long long> tapSeatID;
        int pendingClicks = 0;
        double lastCursorSpeed = 0;
        double pettingDwell = 0;
        double grabPanelW = 144, grabPanelH = 156;
    } interaction;

    struct RenderState {
        std::optional<std::string> releaseBridge;
        ClipHandle releaseBridgeClip;
        ReleasePoseOffset releasePose;
        ClipHandle shown, prevShown;
        int shownIndex = 0, prevIndex = 0;
        bool shownFlip = false, prevFlip = false;
        double crossfade = 1, crossfadeElapsed = 1, crossfadeDuration = 0.18;
        int lastDrawnReleaseWarp = 0;
        int lastDrawnIndex = -1, lastDrawnFade = -1, lastDrawnTilt = 0, lastDrawnSquash = -1;
        bool lastDrawnFlip = false;
    } renderState;

    struct HoYoLABState {
        bool linked = false;
        std::string role, error;
        std::optional<EnergySnapshot> energy;
        double nextPoll = 0;
        bool fetching = false;
        bool bundledCredentials = false;
        bool announcedFull = false;
        bool offline = false;
        bool authExpired = false;
    } hoyolab;

    Host* host = nullptr;
    PetPack pack;
    Settings prefs;
    std::string packDir, extrasDir;
    int widthPt = 144;
    std::optional<int> deferredWidth;
    CompanionMode mode = CompanionMode::Free;
    PetState state = PetState::Idle;
    std::string activeClipID = "idle";
    double clipTime = 0, previousTime = 0, stateTimeLeft = 3, nextLifeAt = 0, nextVisitAt = 0;
    int frameIndex = 0, phaseOffset = 0;
    bool facingLeft = false;
    std::optional<std::string> queuedAction;
    Rect position; // origin + size, y-up
    ScreenInfo screen;
    LandingSquash squash;
    DragSway sway;
    GazeHysteresis gazeGate;
    BehaviorScheduler life;
    InactivityWatch inactivity;
    GlanceWatch glance;
    double walkSpeed = 0;
    std::optional<Gait::Turn> deferredWalk;
    bool midWalkPaused = false;
    std::optional<DropPlan> drop;
    std::optional<SillHop> hop;
    std::optional<Seat> seat;
    std::optional<DesktopLayout::SeatApproach> seatApproach;
    Rect trackedWindow;
    double standAt = 0, nextSwing = 2.2, nextSeattilt = 0, invalidSeatSince = -1;
    bool insideShelf = false;
    std::optional<Support> preview;
    std::optional<std::pair<unsigned long long, Pt>> visit;
    bool checkedLaunch = false, checkedCrest = false;
    std::optional<double> walkGoal;
    int walkCycles = 0;
    double walkElapsed = 0, walkSpan = 0, walkOrigin = 0, gaitClipTime = 0;
    double releasePoseStrength() const;
    Curiosity curiosity;
    SocialState social;
    double stretchGuardUntil = 0;
    Rules::Dialogue dialogue;
    bool sameTapSeat() const { return seat ? interaction.tapSeatID == seat->id : !interaction.tapSeatID; }
    bool emotesEnabled = true, lifeEnabled = true, strokesEnabled = true, responsive = true;
    bool approachCursor = true, seekSill = true, stayOnSill = false, reduceMotion = false, systemReduceMotion = false, followAllSpaces = true;
    bool lockClickThrough = false, hoverChrome = true, freeRoamDesktop = false, avoidFullscreen = true;
    bool batterySaver = true, globalHotkeys = false, showCloseButton = false, pinned = true;
    std::string lastScreenKey;
    double lastFraction = 0.82;
    bool originalScreenMissing = false;
    Product::HoverMachine hoverMachine;
    Safety::HotkeyChord passHotkey, hideHotkey;
    bool hotkeyUpgradeNotice = false;
    Safety::Platform platform = Safety::Platform::Linux;
    bool onBatteryPower = false;
    std::optional<double> temporaryUntil, snoozeUntil;
    std::optional<Rect> refuge;
    std::optional<bool> shielded;
    std::optional<double> clearSince;
    PlaySession playSession;
    std::string emoteGlyph;
    double emoteAge = 0, emoteDuration = 1.35, emoteX = 0.78, emoteY = 0.62, emoteDrift = 3;
    mutable double batteryFrac = 1;
    std::string reminderBanner;
    double reminderBannerUntil = 0;
    struct Reminder {
        int id;
        std::string kind;
        double fire, interval = 0, remaining = -1;
        std::string summary() const;
    };
    std::vector<Reminder> reminders;
    int nextReminderId = 1, refreshingReminder = 0;
    double reminderGate = 0, reminderWake = 0;
    const Reminder* nearestReminder() const;
    bool reminderDueAt(double wall) const;
    void editReminder(int id, bool remove);

    std::string hoyolabServer = "prod_gf_jp";
    int hoyolabEpoch = 0;
    int hoyolabLinkEpoch = 0;
    bool hoyolabLinkPending = false;
    std::string hoyolabLinkStatus;
    std::string packError, packProgress, dialogueError;
    PackLoader packLoader;
    PackListing builtinListing() const;
    void requestPack(PackListing target, bool catalog = true);
    void requestExternalPack(const std::string& path);
    void pollPack();
    void importZip(const std::string& archive, std::function<bool(const std::string&)> confirm);
    void installZip(const PackStage& stage, PetPack& candidate);
    std::string packDetails() const;
    bool commitPack(const PackRequest& request, PetPack& candidate, bool startup = false);
    bool rejectPack(const std::string& problem);
    bool manualPackPending = false;
    bool packFallbackNotice = false;
    bool preservePackChoice = false;
    std::string builtinPackDir, builtinExtrasDir;
    std::string currentPackId = "dereqina";

    // Only measured profiles opt in. Other external packs retain their timing.
    const Gait::Profile* packGait = nullptr;
    bool useContactClock = false;
    const Gait::Profile* contactClock() const { return useContactClock ? packGait : nullptr; }
    bool modernMotion() const {
        return useContactClock && (pack.manifest.body.heightCm > 0 || pack.manifest.walkSourceSpeedPxPerSecond > 0);
    }
    bool genericGaitClock() const { return modernMotion() && !packGait; }
    double walkCycleSeconds() const;
    double gaitTransitionScale(const std::string& clip, bool left) const;
    double nominalWalkTransitions(bool left) const;
    std::optional<Rect> sillGuide;
    std::string lastMorning;
    bool seenIntro = false, seenDragTip = false;
    double introAt = 0;
    bool menuOpen = false;
    // Tests pin the local clock. Production leaves this empty and reads the host.
    struct LocalClock {
        int year = 0, month = 0, day = 0, hour = 12, minute = 0;
    };
    std::optional<LocalClock> fakeClock;

    bool loadPack(const std::string& pack, const std::string& extras);
    bool tryExternalPack(const std::string& pack, const std::string& extras);
    bool restoreBuiltinPack();
    std::string packsRoot() const;
    std::vector<PackListing> listCharacterPacks() const;
    bool switchCharacterPack(const std::string& id);
    bool applySavedCharacterPack();
    void applyPackDialogue();
    std::string activePackId() const;
    std::string dialogueFilePath() const;
    std::string dialoguePreferenceKey() const;
    void loadPrefs(const std::string& file);
    bool prepareDialogueFile();
    void loadDialoguePreferences();
    void selectDialogue(bool builtin);
    std::pair<bool,std::string> inspectDialogue() const;
    void savePrefs();
    void start(double now);
    void tick();
    void grab(Pt p);
    void drag(Pt p);
    void release(int clicks, Pt p);
    void togglePass();
    void toggleHide();
    void hideFor(double minutes);
    void cancelHide();
    void setMode(CompanionMode m);
    void setWidth(int pt);
    bool sizeBusy() const;
    void flushDeferredWidth();
    void trigger(const std::string& clip);
    bool hasRecurringReminder(const std::string& kind, double interval) const;
    bool remind(const std::string& kind, double minutes, bool repeat = false);
    void cancelReminder();
    std::string reminderStatus() const;
    Polish::ManualEnergyCheck previewManualEnergy(const std::string& text, bool cancelled) const;
    bool applyManualEnergy(const std::string& text);
    void toggleFreeRoam();
    void toggleApproachCursor();
    void toggleSeekSill();
    void togglePinned();
    void stayHereOnSill();
    void resetToDefaults();
    void maybeShowIntro(double now);
    void returnToFloor();
    void refreshActivity(bool immediate = false);
    bool nearTapAnchor(Pt cursor) const;
    bool hitTest(Pt cursor) const;
    double visibleAlpha(Pt local) const;
    PanelFrame panelFrame() const;
    void render(Canvas& canvas);
    std::string activityName() const;
    std::string statusTitle() const;
    bool interactive() const;
    bool passThrough() const;
    bool quiet() const;
    bool canClick() const;
    Product::StatusInput statusInput(double now) const;
    Product::LifeSources lifeSources() const;
    bool canAutonomous() const;
    bool motionReduced() const;
    bool lowPower() const;
    static double panelUnit(const ScreenInfo& display) {
#ifdef _WIN32
        return display.scale >= .25 && display.scale <= 8 ? display.scale : 1;
#else
        (void)display;
        return 1;
#endif
    }
    PetExtent panelSize(const ScreenInfo& display) const {
        return pack.manifest.extent(widthPt, panelUnit(display));
    }
    double panelW() const { return panelSize(screen).width; }
    double panelH() const { return panelSize(screen).height; }
    double bodyScale() const {
        const double cm = pack.manifest.body.heightCm;
        return widthPt / 144.0 * panelUnit(screen) * (cm > 0 ? cm/140.0 : 1);
    }
    double anatomyWidth() const { return pack.manifest.body.heightCm > 0 ? 144 * bodyScale() : panelW(); }
    double anatomyHeight() const { return pack.manifest.body.heightCm > 0 ? 156 * bodyScale() : panelH(); }
    double headXFrac() const { return pack.manifest.body.heightCm > 0 && pack.manifest.frameWidth > 0 ? pack.manifest.body.crownX / pack.manifest.frameWidth : .5; }
    double headYFrac() const { return pack.manifest.body.heightCm > 0 && pack.manifest.frameHeight > 0 ? 1 - pack.manifest.body.crownY / pack.manifest.frameHeight : .87; }
    double floorOrigin(const Rect& area) const;
    Pt sitPoint() const;
    std::string selfTest();
    bool linkHoYoLAB(const std::string& role, const std::string& server, const std::string& id, const std::string& token);
    bool unlinkHoYoLAB();
    void cancelHoYoLABLink();
    void refreshHoYoLAB(bool force);
    std::string hoyolabStatus(bool compact) const;
    std::string energyFreshnessLine() const;
    Polish::EnergyFreshness energyFreshness() const;
    std::string maskedRole() const;
    int trayIndicator() const;
    std::string advertisedPassShortcut() const;
    std::string recoverySummary() const;
    std::string hideReason() const;
    std::string passReason() const;
    bool recoverShowCharacter();
    bool recoverInteraction();
    void applyHotkeyRegistration(bool passOK, bool hideOK, const std::string& passError, const std::string& hideError);

private:
    struct Playback { std::string id; bool flip; };
    Playback playbackFor(const std::string& id) const;
    void enterState(PetState next, const std::string& clip, double now, int firstFrame = 0, bool plannedStop = false);
    void dropToFloor(double now, DropCause cause = DropCause::Interrupted, double downward = 0, double horizontal = 0);
    void finishLanding(const Rect& area, double now, bool keepY = false);
    void advanceDrop(const Rect& area, double now);
    void advanceHop(const Rect& area, double now);
    void cancelPendingTurn() {
        if (deferredWalk && state == PetState::StopWalk) walkGoal.reset();
        deferredWalk.reset();
    }
    bool planWalk(double x, const Rect& area, double now);
    void chooseTarget(const Rect& area);
    void rest(double now);
    void advanceGait(const std::string& clip, const Rect& area);
    std::optional<Support> sill(Pt point, std::optional<Pt> pointer);
    bool land(const Rect& box, double x);
    bool tryPerch(Pt point, std::optional<unsigned long long> expected, const Support* shownSupport, std::optional<Pt> pointer);
    bool trackSeat(double now);
    std::optional<std::pair<unsigned long long, Pt>> nearbySill(const Rect& area);
    void startVisit(std::pair<unsigned long long, Pt> planned, const Rect& area, double now);
    void launch(const Rect& area, double now);
    std::optional<Pt> visitTarget(const Rect& area);
    void tap(int count);
    void respond(const std::string& glyph, double duration = 1.35, double initialAge = 0);
    bool nearTapAnchorAt(Pt cursor, double now) const;
    bool usesStableWind() const { return modernMotion() || contactClock(); }
    bool usesSuspendedDrag() const { return pack.externalGrab || usesStableWind(); }
    void beginDrag(double now);
    void beginHeldFade(const LoadedClip& next, int index, bool variant);
    void advanceFade(double dt);
    void applyHeldClip(double elapsed, int level, int windPeriod);
    std::string nextLifeAction();
    int nearestReminderIndex() const;
    void reconcileReminderRefresh();
    void checkReminders(double now);
    void updateHeldPose(double now);
    void updatePreview();
    void applyProtection(bool hide, double now, bool immediate = false);
    void cancelInteraction();
    void restOnDisplay(const ScreenInfo& display, double now);
    DesktopLayout::Layout layout(Rect area) const;
    void placeOnSill(const DesktopLayout::Placement& placement);
    void activatePack(PetPack& next, std::string path, std::string id, std::string extras);
    void setSample(const ClipHandle& clip, int index, bool flip);
    double strideSpeed() const;
    bool walking() const { return state == PetState::StartWalk || state == PetState::Walk || state == PetState::StopWalk; }
    SpriteXform spriteXform() const;
    SpritePose spritePose() const;
    LocalClock localClock() const;
    int localHour() const;
    static std::string localDayKey(const LocalClock& clock);
    bool reminderHoldsSpeech() const;
    bool maybeMorningGreet(double now);
    bool speak(const std::string& event, const std::string& notice = {}, bool full = false);
    void speakHeld(double now);
    bool speakAt(double now, const std::string& event, const std::string& notice = {}, bool full = false);
    void confirmTap(double now);
    struct ClipSample {
        bool finished;
        double duration, travelTime;
        std::optional<double> contactDistance;
    };
    ClipSample advanceClipSample(const LoadedClip& clip, double dt);
    void sampleReleaseBridge();
    void updateGaze(Pt cursor, double dt);
    void updateHoYoLABEnergy(double now);
    void refreshHoYoLABAt(bool force, double wall);
    Polish::EnergyFreshness energyFreshnessAt(double wall) const;
    void syncRedrawState(const ClipHandle& previousSample);
    bool handlePetting(Pt cursor, double now, double dt, bool buttonDown);
    bool handleHeadStrokes(Pt cursor, double now, bool buttonDown);
    bool handleWelcome(double now, bool active);
    bool triggerReturnGreeting(double now, bool recordLife);
    void advanceStateMachine(Rect area, Pt cursor, double now, double dt, const LoadedClip& clip,
                             const ClipSample& sample, bool exploring);
    void advanceWalk(Rect area, double now, double dt, double fps, const ClipSample& sample);
    void advanceIdle(Rect area, Pt cursor, double now, double dt, bool exploring);
    bool titlebarBlocksHit(Pt cursor) const;
};

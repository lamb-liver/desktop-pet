#pragma once
#include "energy.hpp"
#include <atomic>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <thread>
#include <system_error>
#include <utility>

// Only the UI thread owns callbacks. Workers can publish a value, never a
// pointer to a window procedure, Companion, or app. One active request per lane.
class NoteRequests {
public:
    struct Result { bool ok = false; ZZZNote note{}; std::string error; };
    using Done = std::function<void(bool, ZZZNote, std::string)>;
    using Wake = std::function<void()>;
    using Work = std::function<Result(const std::atomic<bool>&)>;

    NoteRequests() = default;
    NoteRequests(const NoteRequests&) = delete;
    NoteRequests& operator=(const NoteRequests&) = delete;
    ~NoteRequests() { close(); }

    void start(Work work, Wake wake, Done done) {
        if (closed) return;
        cancel();
        // A cancelled synchronous transport may still be unwinding. Do not
        // let repeated account changes accumulate unbounded detached workers.
        if (workers->load() >= 2) {
            done(false, {}, "仍在結束先前的連線，請稍後重試");
            return;
        }
        active = std::make_shared<Slot>();
        callback = std::move(done);
        ++*workers;
        try {
            std::thread([slot=active, count=workers, work=std::move(work), wake=std::move(wake)] {
                struct Finish {
                    std::shared_ptr<std::atomic<int>> count;
                    void release() { if (count) { --*count; count.reset(); } }
                    ~Finish() { release(); }
                } finish{count};

                Result value;
                try {
                    if (slot->cancelled) return;
                    value = work(slot->cancelled);
                } catch (...) {
                    value.error = "連線工作失敗";
                }
                finish.release(); // transport is finished; delivery is non-blocking
                std::lock_guard<std::mutex> lock(slot->mu);
                if (slot->cancelled) return;
                slot->value = std::move(value);
                // Non-blocking notification only. The activity timer also
                // drains the slot if the window queue cannot accept a wake.
                try { if (wake) wake(); } catch (...) { /* Polling remains available. */ }
            }).detach();
        } catch (const std::system_error&) {
            --*workers;
            active.reset();
            auto fail = std::move(callback);
            fail(false, {}, "無法啟動連線工作");
        }
    }

    void poll() {
        auto slot = active;
        if (!slot) return;
        {
            std::lock_guard<std::mutex> lock(slot->mu);
            if (!slot->value) return;
        }
        active.reset();
        auto done = std::move(callback);
        auto& r = *slot->value;
        done(r.ok, std::move(r.note), std::move(r.error));
    }

    void close() { closed = true; cancel(); }
    void cancel() {
        auto slot = std::move(active);
        if (slot) {
            std::lock_guard<std::mutex> lock(slot->mu);
            slot->cancelled = true;
        }
        callback = {};
    }

private:
    struct Slot {
        std::atomic<bool> cancelled{false};
        std::mutex mu;
        std::optional<Result> value;
    };
    std::shared_ptr<std::atomic<int>> workers = std::make_shared<std::atomic<int>>(0);
    std::shared_ptr<Slot> active;
    Done callback;
    bool closed = false;
};

// A candidate-account validation and a refresh of the current account are
// independent. Replacing either cancels only that lane, not the other.
enum class NoteLane { Refresh, Validate };
class NoteRequestManager {
public:
    void start(NoteLane lane, NoteRequests::Work work, NoteRequests::Wake wake, NoteRequests::Done done) {
        select(lane).start(std::move(work), std::move(wake), std::move(done));
    }
    void cancel(NoteLane lane) { select(lane).cancel(); }
    void poll() { refresh.poll(); validate.poll(); }
    void close() { refresh.close(); validate.close(); }
private:
    NoteRequests refresh, validate;
    NoteRequests& select(NoteLane lane) { return lane == NoteLane::Refresh ? refresh : validate; }
};

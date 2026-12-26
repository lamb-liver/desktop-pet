#pragma once
#include "../../shared/energy.hpp"
#include <atomic>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <thread>
#include <system_error>
#include <utility>

// Only the UI thread owns callbacks. Workers can publish a value, never a
// pointer to a window procedure, Companion, or WinApp. One active account.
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
        active = std::make_shared<Slot>();
        callback = std::move(done);
        try {
            std::thread([slot=active, work=std::move(work), wake=std::move(wake)] {
                Result value;
                try {
                    if (slot->cancelled) return;
                    value = work(slot->cancelled);
                } catch (...) {
                    value.error = "連線工作失敗";
                }
                std::lock_guard<std::mutex> lock(slot->mu);
                if (slot->cancelled) return;
                slot->value = std::move(value);
                // Non-blocking notification only. The activity timer also
                // drains the slot if the window queue cannot accept a wake.
                wake();
            }).detach();
        } catch (const std::system_error&) {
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

private:
    struct Slot {
        std::atomic<bool> cancelled{false};
        std::mutex mu;
        std::optional<Result> value;
    };
    std::shared_ptr<Slot> active;
    Done callback;
    bool closed = false;
    void cancel() {
        auto slot = std::move(active);
        if (slot) {
            // Serialize shutdown with PostMessage, never with blocking HTTP.
            std::lock_guard<std::mutex> lock(slot->mu);
            slot->cancelled = true;
        }
        callback = {};
    }
};

#include "../src/note_requests.hpp"
#include <cassert>
#include <future>
#include <cstdio>

int main() {
    using R = NoteRequests::Result;
    using Flag = const std::atomic<bool>&;
    const auto ui = std::this_thread::get_id();
    int calls = 0;
    auto accept = [&](bool ok, ZZZNote, std::string error) {
        assert(std::this_thread::get_id()==ui && ok && error.empty());
        ++calls;
    };
    NoteRequests q;
    auto success = [](Flag){ return R{true, {}, {}}; };
    // No notification: the timer must still deliver once.
    std::promise<void> published;
    q.start(success, [&]{ published.set_value(); }, accept);
    published.get_future().wait();
    q.poll(); q.poll();
    assert(calls==1);
    // Replace an account while its old result is queued.
    std::promise<void> old, fresh;
    q.start(success, [&]{ old.set_value(); }, accept);
    old.get_future().wait();
    q.start([](Flag)->R { throw 1; }, [&]{ fresh.set_value(); },
        [&](bool ok, ZZZNote, std::string error) { assert(!ok && !error.empty()); ++calls; });
    fresh.get_future().wait();
    q.poll();
    assert(calls==2);
    // Close with a completed but unconsumed result.
    std::promise<void> queued;
    q.start(success, [&]{ queued.set_value(); }, accept);
    queued.get_future().wait();
    q.close(); q.poll();
    q.start(success, []{std::abort();}, accept);
    assert(calls==2);
    // Hold transport open beyond the owner's lifetime. Completion is
    // observed via the last copy of the work item's shared sentinel.
    std::promise<void> started, release, finished;
    auto gate = release.get_future().share();
    {
        NoteRequests owner;
        auto sentinel = std::shared_ptr<int>(new int, [&](int* p){delete p; finished.set_value();});
        owner.start([&, gate, sentinel](Flag cancelled) {
            started.set_value();
            gate.wait();
            assert(cancelled);
            return R{};
        }, []{std::abort();}, accept);
        started.get_future().wait();
    }
    release.set_value();
    finished.get_future().wait();
    assert(calls==2);
    // Refresh and reauthorization must not supersede one another.
    {
        NoteRequestManager manager;
        int refreshed = 0, validated = 0;
        std::promise<void> refreshReady, validationReady;
        manager.start(NoteLane::Refresh, success, [&]{ refreshReady.set_value(); },
                      [&](bool ok, ZZZNote, std::string) { assert(ok); ++refreshed; });
        refreshReady.get_future().wait();
        manager.start(NoteLane::Validate, [](Flag) { return R{false, {}, "invalid"}; },
                      [&]{ validationReady.set_value(); },
                      [&](bool ok, ZZZNote, std::string) { assert(!ok); ++validated; });
        validationReady.get_future().wait();
        manager.poll();
        assert(refreshed == 1 && validated == 1);
        std::promise<void> refresh2, validation2;
        manager.start(NoteLane::Refresh, success, [&]{ refresh2.set_value(); },
                      [&](bool ok, ZZZNote, std::string) { assert(ok); ++refreshed; });
        manager.start(NoteLane::Validate, success, [&]{ validation2.set_value(); },
                      [&](bool, ZZZNote, std::string) { std::abort(); });
        refresh2.get_future().wait(); validation2.get_future().wait();
        manager.cancel(NoteLane::Validate);
        manager.poll();
        assert(refreshed == 2 && validated == 1);
        manager.close();
    }
    // Bound outstanding cancelled transports; third request gets a clear
    // UI-thread failure rather than creating an unbounded number of workers.
    {
        NoteRequests lane;
        std::promise<void> enteredA, enteredB, finishA, finishB;
        std::promise<void> unblock;
        auto wait = unblock.get_future().share();
        auto run = [&](std::promise<void>& entered, std::promise<void>& finished) {
            auto sentinel = std::shared_ptr<int>(new int, [&](int* p){ delete p; finished.set_value(); });
            lane.start([&, wait, sentinel](Flag cancelled) {
                entered.set_value(); wait.wait(); assert(cancelled); return R{};
            }, []{ std::abort(); }, [](bool, ZZZNote, std::string) { std::abort(); });
        };
        run(enteredA, finishA); enteredA.get_future().wait();
        run(enteredB, finishB); enteredB.get_future().wait();
        int rejected = 0;
        lane.start(success, []{ std::abort(); }, [&](bool ok, ZZZNote, std::string) {
            assert(!ok && std::this_thread::get_id() == ui); ++rejected;
        });
        assert(rejected == 1);
        lane.close(); unblock.set_value();
        finishA.get_future().wait(); finishB.get_future().wait();
    }
    puts("PASS note lifecycle");
}

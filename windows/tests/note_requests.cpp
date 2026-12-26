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
    puts("PASS note lifecycle");
}

#pragma once
#include "pack_catalog.hpp"
#include <chrono>
#include <future>
#include <functional>
#include <memory>
#include <optional>

struct PackStage {
    std::string archive;
    std::filesystem::path directory;
    std::function<bool(const std::string&)> confirm;
    ~PackStage() {
        std::error_code ec;
        if (!directory.empty()) std::filesystem::remove_all(directory, ec);
    }
};

struct PackRequest {
    PackListing target;
    std::string extras;
    bool catalog = false;
    std::shared_ptr<PackStage> stage = {};
};

struct PackResult {
    PackRequest request;
    std::unique_ptr<PetPack> candidate;
};

// Only the controller thread touches this queue. The worker gets copies of
// the request and trusted root, never an application or UI pointer.
class PackLoader {
public:
    static PackListing describe(const std::string& path);
    static std::unique_ptr<PetPack> validate(const PackRequest&, const std::string& builtinDir);
    static std::string recheck(const PackRequest&, const PetPack&, const std::vector<PackListing>& catalog);

    void invalidate() { current.reset(); waiting.reset(); }
    bool busy() const { return worker.valid(); }
    bool ready(std::chrono::milliseconds timeout = {}) const {
        return busy() && worker.wait_for(timeout) == std::future_status::ready;
    }
    bool submit(PackRequest request, const std::string& builtinDir);
    std::optional<PackResult> poll(const std::string& builtinDir);
private:
    std::future<std::unique_ptr<PetPack>> worker;
    std::optional<PackRequest> current, waiting;
    bool start(const std::string& builtinDir);
};

// Exercise the actual shared extractor against synthetic local archives.
#include "../../shared/pack_import.h"
#include "../../shared/pack_zip.h"
#include <fstream>
#include <iterator>
#include <vector>
#include <iostream>
#include <string>
int main(int argc, char** argv) {
    if (argc != 4) return 2;
    if (std::string(argv[1]) == "limits") {
        if (!petExtractPack(nullptr, argv[3]) || !petExtractPack(argv[2], nullptr) ||
            !petExtractPack(nullptr, nullptr)) return 1;
        // Simulate earlier entries without allocating or extracting 256 MiB.
        std::ifstream file(argv[2], std::ios::binary);
        std::vector<uint8_t> bytes(std::istreambuf_iterator<char>(file), {});
        PetZip zip{};
        PetZipFile first{};
        if (!petZipOpen(&zip, bytes.data(), bytes.size())) return 1;
        auto probe = zip;
        if (!petZipNext(&probe, bytes.data(), &first) || !first.size) return 1;
        zip.total = 256u * 1024 * 1024 - first.size;
        auto over = zip;
        ++over.total;
        return petZipNext(&zip, bytes.data(), &first) && !petZipNext(&over, bytes.data(), &first) ? 0 : 1;
    }
    const bool expect = std::string(argv[1]) == "allow";
    const char* issue = petExtractPack(argv[2], argv[3]);
    if ((issue == nullptr) != expect) {
        std::cerr << "unexpected extract result\n";
        return 1;
    }
    return 0;
}

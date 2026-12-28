// Exercise the actual shared extractor against synthetic local archives.
#include "../../shared/pack_import.h"
#include <iostream>
#include <string>
int main(int argc, char** argv) {
    if (argc != 4) return 2;
    const bool expect = std::string(argv[1]) == "allow";
    const char* issue = petExtractPack(argv[2], argv[3]);
    if ((issue == nullptr) != expect) {
        std::cerr << "unexpected extract result\n";
        return 1;
    }
    return 0;
}

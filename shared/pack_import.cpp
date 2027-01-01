#include "pack_import.h"
#include "pack_path.hpp"
#include "pack_zip.h"
#include "version.hpp"
#include <climits>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <set>
#include <vector>
#ifdef PET_USE_ZLIB
#include <zlib.h>
#else
#include "stb_image.h"
#endif

namespace {
namespace fs = std::filesystem;
using Bytes = std::vector<uint8_t>;

bool decode(const PetZipFile& f, Bytes& out) {
    // Keep room for one sentinel byte to detect excess decompressed output.
    if (f.size >= INT_MAX || f.compressed > INT_MAX) return false;
    if (!f.method) {
        if (f.compressed != f.size) return false;
        out.resize(f.size);
        if (f.size) std::memcpy(out.data(), f.data, f.size);
    } else {
        out.resize(size_t(f.size) + 1);
#ifdef PET_USE_ZLIB
        z_stream stream{};
        if (inflateInit2(&stream, -MAX_WBITS) != Z_OK) return false;
        stream.next_in = const_cast<Bytef*>(f.data);
        stream.avail_in = f.compressed;
        stream.next_out = out.data();
        stream.avail_out = uInt(out.size());
        int rc = inflate(&stream, Z_FINISH);
        inflateEnd(&stream);
        if (rc != Z_STREAM_END || stream.avail_in || stream.total_out != f.size) return false;
#else
        if (stbi_zlib_decode_noheader_buffer(reinterpret_cast<char*>(out.data()), int(out.size()),
            reinterpret_cast<const char*>(f.data), int(f.compressed)) != int(f.size)) return false;
#endif
        out.pop_back();
    }
#ifdef PET_USE_ZLIB
    return crc32(0L, out.data(), static_cast<uInt>(out.size())) == f.crc;
#else
    uint32_t crc = ~0u;
    for (auto b : out) {
        crc ^= b;
        for (int bit = 0; bit < 8; ++bit) crc = (crc >> 1) ^ ((crc & 1) ? 0xedb88320u : 0u);
    }
    return ~crc == f.crc;
#endif
}

const char *extract(const fs::path& file, const fs::path& dest) {
    if (!fs::is_regular_file(file) || !fs::is_directory(fs::symlink_status(dest)) || !fs::is_empty(dest))
        return "無法開啟 ZIP 或暫存目錄";
    auto name = file.filename().u8string();
    const bool looksLikeApp = name.rfind(u8"DesktopPet-", 0) == 0;
    auto size = fs::file_size(file);
    if (size > 256u*1024*1024) return "ZIP 超過 256 MB";
    Bytes zip(size), data;
    PetZip z{};
    if (!std::ifstream(file,std::ios::binary).read(reinterpret_cast<char*>(zip.data()), size) ||
        !petZipOpen(&z, zip.data(), size)) return "請選擇標準角色包 ZIP";
    std::set<std::string> paths;
    std::string folder, release;
    while (z.count) {
        PetZipFile entry{};
        if (!petZipNext(&z, zip.data(), &entry)) return looksLikeApp
            ? "此 ZIP 不是可匯入的角色包，請選擇含有角色資料的獨立角色包 ZIP"
            : "ZIP 含不安全路徑、連結、超出限制或不支援的格式";
        std::string path(entry.name), key(path);
        for (char& c : key) if (c >= 'A' && c <= 'Z') c += 32;
        if (!paths.insert(key).second) return "ZIP 檔名重複";
        if (!decode(entry, data)) return "ZIP 資料損壞，請重新下載";
        if (path == "README.txt" || path == "NOTICE.txt") {
            if (path == "README.txt") {
                const std::string text(data.begin(), data.end()), prefix = "適用於桌寵 v";
                auto pos = text.find(prefix);
                if (pos != std::string::npos) {
                    pos += prefix.size();
                    const auto end = text.find_first_of(" \r\n", pos);
                    release = text.substr(pos, end == std::string::npos ? end : end - pos);
                    if (release != DEREQINA_VERSION) return "角色包適用版本不符，請下載同版 ZIP";
                }
            }
            continue;
        }
        auto slash = path.find('/');
        if (slash == std::string::npos) return "ZIP 需包含一個角色資料夾";
        if (folder.empty()) folder = path.substr(0,slash);
        if (folder != path.substr(0,slash)) return "一次只能匯入一個角色";
        if (path.back() == '/') continue;
        auto target = dest / utf8Path(path.substr(slash+1));
        auto ext = target.extension().string();
        if (ext != ".json" && ext != ".png" && ext != ".deflate" && ext != ".txt")
            return "含有不支援的角色檔案";
        fs::create_directories(target.parent_path());
        std::ofstream output(target, std::ios::binary);
        output.write(reinterpret_cast<const char*>(data.data()), data.size());
        output.close();
        if (!output) return "寫入失敗，請檢查剩餘空間";
    }
    if (!fs::is_regular_file(dest/"manifest.json") || !fs::is_regular_file(dest/"character.json"))
        return "缺少角色或影格清單";
    if (!release.empty() && !(std::ofstream(dest/".release") << release).flush())
        return "無法寫入版本資訊";
    return nullptr;
}
}

const char *petAppVersion() { return DEREQINA_VERSION; }
const char *petExtractPack(const char *archive, const char *destination) {
    if (!archive || !destination) return "無法開啟 ZIP 或暫存目錄";
    try { return extract(utf8Path(archive), utf8Path(destination)); }
    catch (...) { return "匯入失敗，請檢查 ZIP 與資料夾權限"; }
}

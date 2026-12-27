#pragma once
#include <stdint.h>
#include <stddef.h>
#include <string.h>

// Small shared ZIP32 reader. Only regular files in a private, empty stage are
// materialised. Never pass the archive's paths to a system unzip utility.
typedef struct {
    size_t cursor, end, total;
    unsigned count;
} PetZip;
typedef struct {
    const uint8_t *data;
    uint32_t compressed, size, crc;
    unsigned method;
    char name[512];
} PetZipFile;

static inline uint32_t pet16(const uint8_t *p) {
    return p[0] | ((uint32_t)p[1] << 8);
}
static inline uint32_t pet32(const uint8_t *p) {
    return pet16(p) | (pet16(p + 2) << 16);
}

static inline int petZipOpen(PetZip *z, const uint8_t *bytes, size_t size) {
    if (size < 22 || size > 128u*1024*1024) return 0;
    const uint8_t *p = bytes + size - 22;
    if (pet32(p) != 0x06054b50 || pet32(p+4) || pet16(p+20)) return 0;
    z->count = pet16(p+10);
    z->cursor = pet32(p+16);
    z->end = size - 22;
    z->total = 0;
    return z->count && z->count <= 8192 && z->count == pet16(p+8) &&
        z->cursor <= z->end && pet32(p+12) == z->end - z->cursor;
}

// Restrict all components to portable ASCII and exclude hidden files, drive
// names, dot components, NTFS streams and DOS devices on every platform.
static inline int petZipPath(const char *path) {
    for (const char *p = path; *p;) {
        if (*p == '.') return 0;
        size_t n = 0;
        char base[6] = {0};
        while (*p && *p != '/') {
            char c = *p++;
            if (c >= 'a' && c <= 'z') c -= 32;
            if (!((c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') ||
                  c == '-' || c == '_' || c == '.')) return 0;
            if (n < 5) base[n] = c;
            ++n;
        }
        if (!n || n > 180 || p[-1] == '.') return 0;
        if ((!base[3] || base[3] == '.') && (!memcmp(base,"CON",3) || !memcmp(base,"NUL",3) ||
            !memcmp(base,"PRN",3) || !memcmp(base,"AUX",3))) return 0;
        if ((!base[4] || base[4] == '.') && base[3] >= '0' && base[3] <= '9' &&
            (!memcmp(base,"LPT",3) || !memcmp(base,"COM",3))) return 0;
        if (*p) ++p;
    }
    return *path != 0;
}

static inline int petZipNext(PetZip *z, const uint8_t *bytes, PetZipFile *f) {
    if (!z->count || z->end - z->cursor < 46) return 0;
    const uint8_t *p = bytes + z->cursor;
    size_t n = pet16(p+28), local = pet32(p+42);
    size_t record = 46 + n + pet16(p+30) + pet16(p+32);
    if (pet32(p) != 0x02014b50 || pet16(p+34) || !n || n >= sizeof(f->name) ||
        record > z->end - z->cursor || (pet16(p+8) & ~0x806u) ||
        local > z->cursor || z->cursor - local < 30) return 0;
    const uint8_t *h = bytes + local;
    size_t start = local + 30 + n + pet16(h+28);
    f->method = pet16(p+10);
    f->compressed = pet32(p+20);
    f->size = pet32(p+24);
    f->crc = pet32(p+16);
    if (start > z->cursor || f->compressed > z->cursor - start ||
        pet32(h) != 0x04034b50 || pet16(h+26) != n || pet32(h+6) != pet32(p+8) ||
        memcmp(h+14,p+16,12) || memcmp(h+30,p+46,n) || memchr(p+46,0,n) ||
        (f->method != 8 && (f->method || f->compressed != f->size)) ||
        f->size > 32u*1024*1024 || (z->total += f->size) > 256u*1024*1024) return 0;
    memcpy(f->name,p+46,n);
    f->name[n] = 0;
    unsigned type = (pet32(p+38) >> 16) & 0170000;
    int dir = f->name[n-1] == '/';
    if ((type && type != (dir ? 0040000u : 0100000u)) ||
        (dir && f->size) || !petZipPath(f->name)) return 0;
    f->data = bytes + start;
    z->cursor += record;
    --z->count;
    return z->count || z->cursor == z->end;
}

static inline const char *petZipName(const PetZipFile *f) { return f->name; }

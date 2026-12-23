// On-disk clip format shared by the watcher and the picker.
//
// One file per clip, named <time µs>-<content hash>[.pin], so sorting names
// sorts by age and duplicates are found without opening anything.
//
//   Header | item*            item = u32 flavorCount | flavor*
//                             flavor = u32 nameLen | u64 dataLen | name | data
//
// followed by the bundle ID of the app it was copied from, if known.
#pragma once
#include <dirent.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <algorithm>
#include <string>
#include <vector>

enum Kind : uint32_t { kNone = 0, kFile = 1, kText = 2, kImage = 3 };

struct Header {
    char magic[4];
    uint32_t kind;
    uint64_t mainOff, mainLen;  // the bytes shown and searched
    uint32_t items, sourceLen;
};

// Says which app copied something (nspasteboard.org). The picker writes it too,
// so a clip that is used again keeps its original source.
#define kSourceFlavor "org.nspasteboard.source"

// How the picker closed, plus the report that it opened.
enum { kExitNothing = 0, kExitPaste = 10, kExitQuit = 11, kPickerOpened = 12 };

inline std::string storeDir() {
    if (const char* d = getenv("FEATHERCLIP_DIR")) return d;
    return std::string(getenv("HOME") ?: "/tmp") + "/Library/Application Support/Featherclip";
}

inline bool isPinned(const std::string& n) {
    return n.size() == 37 && n.compare(33, 4, ".pin") == 0;
}

// Clip file names, newest first.
inline std::vector<std::string> listClips(const std::string& dir) {
    std::vector<std::string> out;
    if (DIR* d = opendir(dir.c_str())) {
        while (dirent* e = readdir(d)) {
            std::string n = e->d_name;
            if (n[0] != '.' && (n.size() == 33 || isPinned(n)) && n[16] == '-') out.push_back(n);
        }
        closedir(d);
    }
    std::sort(out.rbegin(), out.rend());
    return out;
}

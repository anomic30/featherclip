// Settings shared by the watcher, the picker and the menu bar icon.
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <stdlib.h>

inline CFStringRef prefDomain() {
    static CFStringRef d = [] {
        const char* t = getenv("FEATHERCLIP_PREFS");  // test runs only
        return t ? CFStringCreateWithCString(nullptr, t, kCFStringEncodingUTF8)
                 : CFSTR("local.featherclip");
    }();
    return d;
}

inline long prefGet(CFStringRef key, long fallback) {
    CFPreferencesAppSynchronize(prefDomain());
    Boolean ok = false;
    CFIndex v = CFPreferencesGetAppIntegerValue(key, prefDomain(), &ok);
    return ok ? v : fallback;
}

inline void prefSet(CFStringRef key, bool v) {
    CFPreferencesSetAppValue(key, v ? kCFBooleanTrue : kCFBooleanFalse, prefDomain());
    CFPreferencesAppSynchronize(prefDomain());
}

inline bool prefBool(CFStringRef key) {
    CFPreferencesAppSynchronize(prefDomain());
    return CFPreferencesGetAppBooleanValue(key, prefDomain(), nullptr);
}

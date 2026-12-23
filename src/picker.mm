// The on-demand half: shows history, puts the chosen clip on the pasteboard,
// and exits, returning all of its memory.
#import <Cocoa/Cocoa.h>
#import <ImageIO/ImageIO.h>
#import <ServiceManagement/ServiceManagement.h>
#include <signal.h>
#include "prefs.h"
#include "store.h"

struct Clip {
    std::string name;
    const char* map = nullptr;  // file-backed, so the OS can drop it any time
    size_t size = 0;
    const Header* h() const { return (const Header*)map; }
    const char* main() const { return map + h()->mainOff; }
};

static std::string gDir;
static std::vector<Clip> gClips;
static std::vector<int> gShown;

static bool load(const std::string& name, Clip& c) {
    int fd = open((gDir + "/" + name).c_str(), O_RDONLY);
    if (fd < 0) return false;
    struct stat st;
    void* m = MAP_FAILED;
    if (!fstat(fd, &st) && (size_t)st.st_size > sizeof(Header))
        m = mmap(nullptr, st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (m == MAP_FAILED) return false;
    c = {name, (const char*)m, (size_t)st.st_size};
    const Header* h = c.h();
    if (memcmp(h->magic, "FCL1", 4) || h->mainOff > c.size || h->mainLen > c.size - h->mainOff) {
        munmap(m, c.size);
        return false;
    }
    return true;
}

static void loadAll() {
    std::vector<Clip> pinned, rest;
    for (auto& n : listClips(gDir)) {
        Clip c;
        if (load(n, c)) (isPinned(n) ? pinned : rest).push_back(c);
    }
    gClips = pinned;
    gClips.insert(gClips.end(), rest.begin(), rest.end());
}

static NSURL* fileURL(const Clip& c) {
    NSData* d = [NSData dataWithBytes:c.main() length:c.h()->mainLen];
    NSURL* u = [NSURL URLWithDataRepresentation:d relativeToURL:nil];
    return u.filePathURL ?: u;
}

static NSString* title(const Clip& c) {
    if (c.h()->kind == kImage) return @"Image";
    if (c.h()->kind == kFile) {
        NSString* n = fileURL(c).lastPathComponent ?: @"File";
        uint32_t more = c.h()->items - 1;
        return more ? [NSString stringWithFormat:@"%@ and %u more", n, more] : n;
    }
    const char* p = c.main();
    size_t len = c.h()->mainLen, i = 0;
    while (i < len && isspace((unsigned char)p[i])) i++;
    std::string s;
    bool space = false;
    for (; i < len && s.size() < 240; i++) {
        if (isspace((unsigned char)p[i])) { space = true; continue; }
        if (space) s += ' ';
        space = false;
        s += p[i];
    }
    // The cut may land inside a multi-byte character.
    for (int k = 0; k < 4; k++) {
        if (NSString* r = [NSString stringWithUTF8String:s.c_str()]) return r.length ? r : @"(blank)";
        if (!s.empty()) s.pop_back();
    }
    return @"(text)";
}

static bool matches(const Clip& c, NSString* q) {
    if (c.h()->kind != kText) return [title(c) localizedStandardContainsString:q];
    NSString* s = [[NSString alloc] initWithBytesNoCopy:(void*)c.main() length:c.h()->mainLen
                                               encoding:NSUTF8StringEncoding freeWhenDone:NO];
    return s && [s rangeOfString:q options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].length;
}

static bool copyToPasteboard(const Clip& c, bool plain) {
    NSMutableArray* items = [NSMutableArray new];
    const char *p = c.map + sizeof(Header), *end = c.map + c.size;
    for (uint32_t i = 0; i < c.h()->items; i++) {
        uint32_t count;
        if (end - p < 4) return false;
        memcpy(&count, p, 4);
        p += 4;
        NSPasteboardItem* item = [NSPasteboardItem new];
        bool any = false;
        while (count--) {
            uint32_t nl;
            uint64_t dl;
            if (end - p < 12) return false;
            memcpy(&nl, p, 4);
            memcpy(&dl, p + 4, 8);
            p += 12;
            if (nl > (size_t)(end - p) || dl > (size_t)(end - p) - nl) return false;
            NSString* type = [[NSString alloc] initWithBytes:p length:nl encoding:NSUTF8StringEncoding];
            p += nl;
            if (type && (!plain || [type isEqual:NSPasteboardTypeString]))
                any |= [item setData:[NSData dataWithBytes:p length:dl] forType:type];
            p += dl;
        }
        if (any) [items addObject:item];
    }
    if (!items.count) return false;
    const char* n = getenv("FEATHERCLIP_PASTEBOARD");
    NSPasteboard* pb = n ? [NSPasteboard pasteboardWithName:@(n)] : NSPasteboard.generalPasteboard;
    [pb clearContents];
    return [pb writeObjects:items];
}

static void setLogin(bool on) {
    SMAppService* s = SMAppService.mainAppService;
    if ((s.status == SMAppServiceStatusEnabled) == on) return;
    NSError* e = nil;
    if (!(on ? [s registerAndReturnError:&e] : [s unregisterAndReturnError:&e]))
        [SMAppService openSystemSettingsLoginItems];
}

// Shown once, the first time the app is opened.
static void runSetup() {
    NSString* path = NSBundle.mainBundle.bundlePath;
    bool installed = ![path hasPrefix:@"/Volumes/"] && ![path containsString:@"/AppTranslocation/"];
    NSAlert* a = [NSAlert new];
    a.messageText = @"Welcome to Featherclip";
    a.informativeText = installed
        ? @"Press ⇧⌘C at any time to see everything you have copied."
        : @"Press ⇧⌘C at any time to see everything you have copied.\n\nTo keep Featherclip, "
           "quit it, drag it to your Applications folder and open it from there.";
    [a addButtonWithTitle:@"Get Started"];
    NSButton* bar = [NSButton checkboxWithTitle:@"Show in menu bar (uses about 13 MB more memory)" target:nil action:nil];
    NSButton* login = [NSButton checkboxWithTitle:@"Start at login" target:nil action:nil];
    bar.state = prefBool(CFSTR("menuBar"));
    login.state = SMAppService.mainAppService.status == SMAppServiceStatusEnabled;
    login.enabled = installed;
    NSStackView* v = [NSStackView stackViewWithViews:@[bar, login]];
    v.orientation = NSUserInterfaceLayoutOrientationVertical;
    v.alignment = NSLayoutAttributeLeading;
    v.frame = NSMakeRect(0, 0, MAX(230, v.fittingSize.width), v.fittingSize.height);
    a.accessoryView = v;
    [NSApp activateIgnoringOtherApps:YES];
    [a runModal];
    prefSet(CFSTR("menuBar"), bar.state == NSControlStateValueOn);
    if (installed) {
        setLogin(login.state == NSControlStateValueOn);
        prefSet(CFSTR("setupDone"), true);  // otherwise ask again once it is in place
    }
}

// ---------------------------------------------------------------- views

@interface Panel : NSPanel
@end
@implementation Panel
- (BOOL)canBecomeKeyWindow { return YES; }
@end

@interface RowView : NSTableRowView
@end
@implementation RowView
- (BOOL)isEmphasized { return YES; }  // accent-colored selection while typing in search
@end

@interface Cell : NSTableCellView
@property NSTextField* key;
@property int clip;
@end
@implementation Cell
- (instancetype)initWithFrame:(NSRect)f {
    self = [super initWithFrame:f];
    NSImageView* iv = [NSImageView new];
    NSTextField* tf = [NSTextField labelWithString:@""];
    _key = [NSTextField labelWithString:@""];
    tf.lineBreakMode = NSLineBreakByTruncatingTail;
    _key.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
    _key.textColor = NSColor.secondaryLabelColor;
    iv.imageScaling = NSImageScaleProportionallyDown;
    for (NSView* v in @[iv, tf, _key]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:v];
        [v.centerYAnchor constraintEqualToAnchor:self.centerYAnchor].active = YES;
    }
    [tf setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_key setContentHuggingPriority:999 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [NSLayoutConstraint activateConstraints:@[
        [iv.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:4],
        [iv.widthAnchor constraintLessThanOrEqualToConstant:90],
        [iv.heightAnchor constraintLessThanOrEqualToAnchor:self.heightAnchor constant:-6],
        [tf.leadingAnchor constraintEqualToAnchor:iv.trailingAnchor constant:8],
        [_key.leadingAnchor constraintGreaterThanOrEqualToAnchor:tf.trailingAnchor constant:8],
        [_key.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4],
    ]];
    self.imageView = iv;
    self.textField = tf;
    return self;
}
@end

@interface App : NSObject <NSApplicationDelegate, NSWindowDelegate, NSTableViewDataSource,
                           NSTableViewDelegate, NSSearchFieldDelegate>
@end

@implementation App {
    Panel* _panel;
    NSSearchField* _search;
    NSTableView* _table;
    NSTextField* _empty;
}

- (void)applicationDidFinishLaunching:(NSNotification*)n {
    loadAll();
    const CGFloat W = 420, H = 460;
    _panel = [[Panel alloc] initWithContentRect:NSMakeRect(0, 0, W, H)
        styleMask:NSWindowStyleMaskNonactivatingPanel | NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView
        backing:NSBackingStoreBuffered defer:NO];
    _panel.title = @"Featherclip";
    _panel.titleVisibility = NSWindowTitleHidden;
    _panel.titlebarAppearsTransparent = YES;
    _panel.level = NSPopUpMenuWindowLevel;
    _panel.hidesOnDeactivate = NO;
    _panel.animationBehavior = NSWindowAnimationBehaviorNone;
    _panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
    _panel.delegate = self;

    NSVisualEffectView* bg = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, W, H)];
    bg.material = NSVisualEffectMaterialMenu;
    bg.state = NSVisualEffectStateActive;
    _panel.contentView = bg;

    _search = [[NSSearchField alloc] initWithFrame:NSMakeRect(12, H - 42, W - 24, 30)];
    _search.placeholderString = @"Search clipboard";
    _search.delegate = self;
    [bg addSubview:_search];

    NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 34, W, H - 84)];
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = YES;
    _table = [[NSTableView alloc] initWithFrame:scroll.bounds];
    [_table addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"c"]];
    _table.headerView = nil;
    _table.backgroundColor = NSColor.clearColor;
    _table.style = NSTableViewStyleInset;
    _table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    _table.refusesFirstResponder = YES;
    _table.allowsEmptySelection = YES;
    _table.dataSource = self;
    _table.delegate = self;
    _table.target = self;
    _table.action = @selector(clicked);
    scroll.documentView = _table;
    [bg addSubview:scroll];
    [_table sizeLastColumnToFit];

    _empty = [NSTextField labelWithString:@""];
    _empty.textColor = NSColor.secondaryLabelColor;
    _empty.alignment = NSTextAlignmentCenter;
    _empty.frame = NSMakeRect(12, H / 2, W - 24, 20);
    [bg addSubview:_empty];

    NSTextField* hint = [NSTextField labelWithString:@"↩ Paste   ⇧↩ Plain text   ⌥P Pin   ⌥⌫ Delete"];
    hint.font = [NSFont systemFontOfSize:11];
    hint.textColor = NSColor.secondaryLabelColor;
    hint.frame = NSMakeRect(16, 9, W - 70, 16);
    [bg addSubview:hint];

    NSPopUpButton* more = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(W - 50, 5, 40, 24) pullsDown:YES];
    more.bordered = NO;
    more.refusesFirstResponder = YES;
    more.menu = [self optionsMenu];
    more.accessibilityLabel = @"Options";
    [bg addSubview:more];

    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent*(NSEvent* e) {
        return [self handleKey:e] ? nil : e;
    }];

    [self filter:0];
    NSPoint m = NSEvent.mouseLocation;
    NSScreen* screen = NSScreen.mainScreen;
    for (NSScreen* s in NSScreen.screens) if (NSMouseInRect(m, s.frame, NO)) screen = s;
    NSRect v = NSInsetRect(screen.visibleFrame, 8, 8);
    [_panel setFrameOrigin:NSMakePoint(MAX(NSMinX(v), MIN(m.x, NSMaxX(v) - W)),
                                       MAX(NSMinY(v), MIN(m.y - H, NSMaxY(v) - H)))];
    [_panel makeKeyAndOrderFront:nil];
    [_panel makeFirstResponder:_search];
}

- (NSMenu*)optionsMenu {
    NSMenu* m = [NSMenu new];
    NSMenuItem* face = [m addItemWithTitle:@"" action:nil keyEquivalent:@""];
    face.image = [NSImage imageWithSystemSymbolName:@"ellipsis.circle" accessibilityDescription:@"Options"];
    NSMenuItem* login = [m addItemWithTitle:@"Start at login" action:@selector(toggleLogin) keyEquivalent:@""];
    login.state = SMAppService.mainAppService.status == SMAppServiceStatusEnabled;
    NSMenuItem* bar = [m addItemWithTitle:@"Show in menu bar" action:@selector(toggleMenuBar) keyEquivalent:@""];
    bar.state = prefBool(CFSTR("menuBar"));
    bar.target = self;
    NSMenuItem* clear = [m addItemWithTitle:@"Clear history" action:nil keyEquivalent:@""];
    clear.submenu = [NSMenu new];
    [clear.submenu addItemWithTitle:@"Delete all unpinned clips" action:@selector(clearAll) keyEquivalent:@""].target = self;
    [m addItem:NSMenuItem.separatorItem];
    NSMenuItem* quit = [m addItemWithTitle:@"Quit Featherclip" action:@selector(quit) keyEquivalent:@""];
    login.target = quit.target = self;
    return m;
}

- (void)toggleLogin {
    setLogin(SMAppService.mainAppService.status != SMAppServiceStatusEnabled);
    exit(kExitNothing);
}
- (void)toggleMenuBar {
    prefSet(CFSTR("menuBar"), !prefBool(CFSTR("menuBar")));
    if (getppid() > 1) kill(getppid(), SIGUSR2);
    exit(kExitNothing);
}
- (void)quit { exit(kExitQuit); }
- (void)clearAll {
    for (auto& c : gClips)
        if (!isPinned(c.name)) unlink((gDir + "/" + c.name).c_str());
    [self reload:0];
}
- (void)windowDidResignKey:(NSNotification*)n { exit(kExitNothing); }

// ---- list

- (void)reload:(NSInteger)row {
    for (auto& c : gClips) munmap((void*)c.map, c.size);
    gClips.clear();
    loadAll();
    [self filter:row];
}
- (void)filter:(NSInteger)row {
    NSString* q = _search.stringValue;
    gShown.clear();
    for (int i = 0; i < (int)gClips.size(); i++)
        if (!q.length || matches(gClips[i], q)) gShown.push_back(i);
    [_table reloadData];
    _empty.stringValue = gClips.empty() ? @"Copy something and it will show up here" : @"No matches";
    _empty.hidden = !gShown.empty();
    [self select:row];
}
- (void)select:(NSInteger)row {
    if (gShown.empty()) return;
    row = MAX(0, MIN(row, (NSInteger)gShown.size() - 1));
    [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    [_table scrollRowToVisible:row];
}
- (void)controlTextDidChange:(NSNotification*)n { [self filter:0]; }
- (NSInteger)numberOfRowsInTableView:(NSTableView*)t { return gShown.size(); }
- (CGFloat)tableView:(NSTableView*)t heightOfRow:(NSInteger)r {
    return gClips[gShown[r]].h()->kind == kImage ? 60 : 26;
}
- (NSTableRowView*)tableView:(NSTableView*)t rowViewForRow:(NSInteger)r { return [RowView new]; }
- (NSView*)tableView:(NSTableView*)t viewForTableColumn:(NSTableColumn*)col row:(NSInteger)r {
    Cell* v = [t makeViewWithIdentifier:@"cell" owner:nil];
    if (!v) { v = [[Cell alloc] initWithFrame:NSZeroRect]; v.identifier = @"cell"; }
    int idx = gShown[r];
    const Clip& c = gClips[idx];
    v.clip = idx;
    v.textField.stringValue = title(c);
    NSString* key = r < 9 ? [NSString stringWithFormat:@"⌘%ld", (long)r + 1] : @"";
    v.key.stringValue = isPinned(c.name) ? [@"Pinned  " stringByAppendingString:key] : key;
    NSString* sym = c.h()->kind == kImage ? @"photo" : c.h()->kind == kFile ? @"doc" : @"text.alignleft";
    v.imageView.image = [NSImage imageWithSystemSymbolName:sym accessibilityDescription:nil];
    if (c.h()->kind == kImage) [self thumbnail:c.name into:v index:idx];
    return v;
}
- (void)thumbnail:(std::string)name into:(Cell*)cell index:(int)idx {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        Clip c;  // own mapping, so a reload cannot pull it away
        if (!load(name, c)) return;
        CFDataRef d = CFDataCreateWithBytesNoCopy(nullptr, (const UInt8*)c.main(), c.h()->mainLen, kCFAllocatorNull);
        CGImageSourceRef s = CGImageSourceCreateWithData(d, nullptr);
        CGImageRef img = nullptr;
        NSString* label = nil;
        if (s) {
            NSDictionary* p = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(s, 0, nullptr));
            label = [NSString stringWithFormat:@"Image  %@ × %@", p[@"PixelWidth"], p[@"PixelHeight"]];
            img = CGImageSourceCreateThumbnailAtIndex(s, 0, (__bridge CFDictionaryRef)@{
                (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
                (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
                (id)kCGImageSourceThumbnailMaxPixelSize: @160});
            CFRelease(s);
        }
        CFRelease(d);
        munmap((void*)c.map, c.size);
        if (!img) return;
        NSImage* image = [[NSImage alloc] initWithCGImage:img
            size:NSMakeSize(CGImageGetWidth(img) / 2.0, CGImageGetHeight(img) / 2.0)];
        CGImageRelease(img);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (cell.clip != idx || idx >= (int)gClips.size() || gClips[idx].name != name) return;
            cell.imageView.image = image;
            cell.textField.stringValue = label;
        });
    });
}

// ---- actions

- (void)choose:(NSInteger)row plain:(BOOL)plain {
    if (row < 0 || row >= (NSInteger)gShown.size()) return;
    const Clip& c = gClips[gShown[row]];
    if (!copyToPasteboard(c, plain && c.h()->kind == kText)) { NSBeep(); return; }
    _panel.delegate = nil;  // hiding resigns key, which would report "nothing chosen"
    [_panel orderOut:nil];
    exit(kExitPaste);
}
- (void)clicked { [self choose:_table.clickedRow plain:NO]; }

- (BOOL)handleKey:(NSEvent*)e {
    NSText* editor = _search.currentEditor;
    if ([editor isKindOfClass:NSTextView.class] && ((NSTextView*)editor).hasMarkedText) return NO;
    NSEventModifierFlags f = e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption |
                                                NSEventModifierFlagShift | NSEventModifierFlagControl);
    NSInteger row = _table.selectedRow;
    bool has = row >= 0 && row < (NSInteger)gShown.size();
    switch (e.keyCode) {
        case 36: case 76: [self choose:row plain:(f & NSEventModifierFlagShift) != 0]; return YES;
        case 53: exit(kExitNothing);
        case 125: [self select:row + 1]; return YES;
        case 126: [self select:row - 1]; return YES;
        case 51:
            if (f != NSEventModifierFlagOption || !has) return NO;
            unlink((gDir + "/" + gClips[gShown[row]].name).c_str());
            [self reload:row];
            return YES;
    }
    NSString* k = e.charactersIgnoringModifiers.lowercaseString;
    if (f == NSEventModifierFlagOption && [k isEqual:@"p"] && has) {
        std::string n = gClips[gShown[row]].name, to = isPinned(n) ? n.substr(0, 33) : n + ".pin";
        rename((gDir + "/" + n).c_str(), (gDir + "/" + to).c_str());
        [self reload:row];
        return YES;
    }
    if (f == NSEventModifierFlagCommand && k.length == 1) {
        unichar ch = [k characterAtIndex:0];
        if (ch >= '1' && ch <= '9') { [self choose:ch - '1' plain:NO]; return YES; }
        SEL s = ch == 'a' ? @selector(selectAll:) : ch == 'c' ? @selector(copy:)
              : ch == 'v' ? @selector(paste:) : ch == 'x' ? @selector(cut:) : nil;
        if (s) return [NSApp sendAction:s to:nil from:nil];
    }
    return NO;
}
@end

int main(int argc, char** argv) {
    @autoreleasepool {
        gDir = storeDir();
        [NSApplication sharedApplication];
        NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
        if (argc > 1 && !strcmp(argv[1], "--setup")) { runSetup(); return 0; }
        App* app = [App new];
        NSApp.delegate = app;
        [NSApp run];
    }
}

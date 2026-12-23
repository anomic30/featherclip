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
static int gReport = -1;  // pipe to the watcher when it wants us to stay around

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
    if (memcmp(h->magic, "FCL1", 4) || h->mainOff > c.size || h->mainLen > c.size - h->mainOff ||
        h->sourceLen > c.size - sizeof(Header)) {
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

// The app a clip was copied from.
struct Source { NSString* id; NSString* name; NSImage* icon; };

static Source sourceOf(const Clip& c) {
    static NSMutableDictionary<NSString*, NSArray*>* cache = [NSMutableDictionary new];
    uint32_t n = c.h()->sourceLen;
    NSString* id = n ? [[NSString alloc] initWithBytes:c.map + c.size - n length:n encoding:NSUTF8StringEncoding] : nil;
    if (!id) return {};
    NSArray* hit = cache[id];
    if (!hit) {
        NSURL* u = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:id];
        NSString* name = u ? [NSFileManager.defaultManager displayNameAtPath:u.path] : nil;
        if ([name hasSuffix:@".app"]) name = name.stringByDeletingPathExtension;
        hit = cache[id] = u ? @[name, [NSWorkspace.sharedWorkspace iconForFile:u.path]] : @[];
    }
    return hit.count ? Source{id, hit[0], hit[1]} : Source{id, nil, nil};
}

// Reads an image clip scaled to fit `maxPx`. Safe on any thread: it uses its own
// mapping, so a reload cannot pull the data away.
static NSImage* decode(const std::string& name, int maxPx, NSString** dims) {
    Clip c;
    if (!load(name, c)) return nil;
    CFDataRef d = CFDataCreateWithBytesNoCopy(nullptr, (const UInt8*)c.main(), c.h()->mainLen, kCFAllocatorNull);
    CGImageRef img = nullptr;
    if (CGImageSourceRef s = CGImageSourceCreateWithData(d, nullptr)) {
        NSDictionary* p = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(s, 0, nullptr));
        *dims = [NSString stringWithFormat:@"%@ × %@", p[@"PixelWidth"], p[@"PixelHeight"]];
        img = CGImageSourceCreateThumbnailAtIndex(s, 0, (__bridge CFDictionaryRef)@{
            (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
            (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
            (id)kCGImageSourceShouldCacheImmediately: @YES,
            (id)kCGImageSourceThumbnailMaxPixelSize: @(maxPx)});
        CFRelease(s);
    }
    CFRelease(d);
    munmap((void*)c.map, c.size);
    if (!img) return nil;
    NSImage* image = [[NSImage alloc] initWithCGImage:img
        size:NSMakeSize(CGImageGetWidth(img) / 2.0, CGImageGetHeight(img) / 2.0)];
    CGImageRelease(img);
    return image;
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
    NSString* source = sourceOf(c).id ?: @"";
    [items[0] setData:[source dataUsingEncoding:NSUTF8StringEncoding] forType:@kSourceFlavor];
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
    NSButton* bar = [NSButton checkboxWithTitle:@"Show in menu bar (uses about 10 MB more memory)" target:nil action:nil];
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
@property NSImageView* app;
@property NSLayoutConstraint *thumbWidth, *thumbGap;
@property int clip;
@end
@implementation Cell
- (instancetype)initWithFrame:(NSRect)f {
    self = [super initWithFrame:f];
    NSImageView* iv = [NSImageView new];
    _app = [NSImageView new];
    _app.imageScaling = NSImageScaleProportionallyUpOrDown;
    NSTextField* tf = [NSTextField labelWithString:@""];
    _key = [NSTextField labelWithString:@""];
    tf.lineBreakMode = NSLineBreakByTruncatingTail;
    _key.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
    _key.textColor = NSColor.secondaryLabelColor;
    iv.imageScaling = NSImageScaleProportionallyDown;
    for (NSView* v in @[_app, iv, tf, _key]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:v];
        [v.centerYAnchor constraintEqualToAnchor:self.centerYAnchor].active = YES;
    }
    [tf setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_key setContentHuggingPriority:999 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [NSLayoutConstraint activateConstraints:@[
        [_app.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:2],
        [_app.widthAnchor constraintEqualToConstant:18],
        [_app.heightAnchor constraintEqualToConstant:18],
        _thumbGap = [iv.leadingAnchor constraintEqualToAnchor:_app.trailingAnchor],
        _thumbWidth = [iv.widthAnchor constraintEqualToConstant:0],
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

// Expanded view of one clip, beside the list. Never takes the keyboard.
@interface Preview : NSPanel
@end
@implementation Preview {
    NSImageView* _image;
    NSScrollView* _scroll;
    NSTextView* _text;
    NSTextField* _info;
}
static const CGFloat kPreviewW = 340, kPreviewMaxH = 420, kInfoH = 40, kPad = 12;

- (instancetype)init {
    self = [super initWithContentRect:NSMakeRect(0, 0, kPreviewW, 200)
        styleMask:NSWindowStyleMaskNonactivatingPanel | NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView
        backing:NSBackingStoreBuffered defer:NO];
    self.title = @"Preview";
    self.titleVisibility = NSWindowTitleHidden;
    self.titlebarAppearsTransparent = YES;
    self.movable = NO;
    self.hidesOnDeactivate = NO;
    self.animationBehavior = NSWindowAnimationBehaviorNone;
    self.level = NSPopUpMenuWindowLevel;
    self.releasedWhenClosed = NO;
    NSVisualEffectView* bg = [NSVisualEffectView new];
    bg.material = NSVisualEffectMaterialMenu;
    bg.state = NSVisualEffectStateActive;
    self.contentView = bg;
    _image = [NSImageView new];
    _image.imageScaling = NSImageScaleProportionallyUpOrDown;
    _text = [NSTextView textViewUsingTextLayoutManager:NO];  // showText: measures with layoutManager
    _text.frame = NSMakeRect(0, 0, kPreviewW - 2 * kPad, 10);
    _text.editable = _text.selectable = NO;
    _text.drawsBackground = NO;
    _text.textContainerInset = NSZeroSize;
    _text.textContainer.lineFragmentPadding = 0;
    _text.verticallyResizable = YES;
    _text.horizontallyResizable = NO;
    _text.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    _text.autoresizingMask = NSViewNotSizable;
    _text.textContainer.containerSize = NSMakeSize(kPreviewW - 2 * kPad, CGFLOAT_MAX);
    _text.textContainer.widthTracksTextView = YES;
    _scroll = [NSScrollView new];
    _scroll.automaticallyAdjustsContentInsets = NO;
    _scroll.drawsBackground = NO;
    _scroll.hasVerticalScroller = YES;
    _scroll.documentView = _text;
    _info = [NSTextField wrappingLabelWithString:@""];
    _info.selectable = NO;
    _info.maximumNumberOfLines = 2;
    _info.font = [NSFont systemFontOfSize:11];
    _info.textColor = NSColor.secondaryLabelColor;
    for (NSView* v in @[_image, _scroll, _info]) [bg addSubview:v];
    return self;
}
- (BOOL)canBecomeKeyWindow { return NO; }

// Sizes to the content, then sits left of `list` level with the row, or right
// of it when there is no room.
- (void)showContent:(NSView*)view height:(CGFloat)h info:(NSString*)info beside:(NSWindow*)list top:(CGFloat)top {
    h = MAX(20, MIN(h, kPreviewMaxH));
    CGFloat total = h + kInfoH + 2 * kPad + 4;
    NSRect v = NSInsetRect(list.screen.visibleFrame, 8, 8), l = list.frame;
    CGFloat x = NSMinX(l) - kPreviewW - 6;
    if (x < NSMinX(v)) x = NSMaxX(l) + 6;
    CGFloat y = MAX(NSMinY(v), MIN(top - total, NSMaxY(v) - total));
    [self setFrame:NSMakeRect(x, y, kPreviewW, total) display:NO];
    view.frame = NSMakeRect(kPad, kPad + kInfoH + 4, kPreviewW - 2 * kPad, h);
    _info.stringValue = info;
    _info.frame = NSMakeRect(kPad, kPad - 4, kPreviewW - 2 * kPad, kInfoH);
    _image.hidden = view != _image;
    _scroll.hidden = view != _scroll;
    if (!self.visible) [list addChildWindow:self ordered:NSWindowAbove];
}
- (void)showText:(NSString*)s info:(NSString*)info beside:(NSWindow*)list top:(CGFloat)top {
    [_text.textStorage setAttributedString:[[NSAttributedString alloc] initWithString:s attributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:13], NSForegroundColorAttributeName: NSColor.labelColor}]];
    [_text setFrameSize:NSMakeSize(kPreviewW - 2 * kPad, 10)];
    [_text.layoutManager ensureLayoutForTextContainer:_text.textContainer];
    CGFloat h = ceil([_text.layoutManager usedRectForTextContainer:_text.textContainer].size.height);
    [self showContent:_scroll height:h info:info beside:list top:top];
    [_text scrollPoint:NSZeroPoint];
}
- (void)showImage:(NSImage*)i info:(NSString*)info beside:(NSWindow*)list top:(CGFloat)top {
    _image.image = i;
    CGFloat w = MIN(i.size.width, kPreviewW - 2 * kPad);
    [self showContent:_image height:i.size.height * w / i.size.width info:info beside:list top:top];
}
@end

@interface App : NSObject <NSApplicationDelegate, NSWindowDelegate, NSTableViewDataSource,
                           NSTableViewDelegate, NSSearchFieldDelegate, NSMenuDelegate>
@end

@implementation App {
    Panel* _panel;
    NSSearchField* _search;
    NSTableView* _table;
    NSTextField* _empty;
    Preview* _preview;
    NSPoint _lastMouse;
    NSInteger _previewRow;  // shown or about to be; -1 for none
    NSCache<NSString*, NSArray*>* _thumbs;
    dispatch_source_t _changes;  // the history folder
    bool _stale;                 // the list no longer matches the folder
}

- (void)build {
    _thumbs = [NSCache new];
    _thumbs.countLimit = 40;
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

    NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 34, W, H - 78)];
    scroll.automaticallyAdjustsContentInsets = NO;  // no gap for the hidden title bar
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
    [_table addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseMoved | NSTrackingActiveAlways | NSTrackingInVisibleRect owner:self userInfo:nil]];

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
    more.menu = [NSMenu new];
    more.menu.delegate = self;
    [more.menu addItemWithTitle:@"" action:nil keyEquivalent:@""].image =
        [NSImage imageWithSystemSymbolName:@"ellipsis.circle" accessibilityDescription:@"Options"];
    more.accessibilityLabel = @"Options";
    [bg addSubview:more];

    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent*(NSEvent* e) {
        return [self handleKey:e] ? nil : e;
    }];

}

- (void)applicationDidFinishLaunching:(NSNotification*)n {
    [self build];
    [self show];
    if (gReport < 0) return;
    // While waiting in the background, keep the list drawn and up to date, so
    // that showing it is all that is left to do.
    int fd = open(gDir.c_str(), O_EVTONLY | O_CLOEXEC);
    if (fd < 0) return;
    _changes = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, fd, DISPATCH_VNODE_WRITE, dispatch_get_main_queue());
    dispatch_source_set_event_handler(_changes, ^{ self->_stale = true; [self prepareSoon]; });
    dispatch_resume(_changes);
}

- (void)prepareSoon {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(prepare) object:nil];
    if (!_panel.visible) [self performSelector:@selector(prepare) withObject:nil afterDelay:0.05];
}
- (void)prepare {
    if (_panel.visible) return;
    if (_stale) [self reload:0];
    [_panel.contentView layoutSubtreeIfNeeded];
    [_panel display];
}

- (void)show {
    const CGFloat W = NSWidth(_panel.frame), H = NSHeight(_panel.frame);
    if (!_changes || _stale) [self reload:0];
    NSPoint m = NSEvent.mouseLocation;
    NSScreen* screen = NSScreen.mainScreen;
    for (NSScreen* s in NSScreen.screens) if (NSMouseInRect(m, s.frame, NO)) screen = s;
    NSRect v = NSInsetRect(screen.visibleFrame, 8, 8);
    [_panel setFrameOrigin:NSMakePoint(MAX(NSMinX(v), MIN(m.x, NSMaxX(v) - W)),
                                       MAX(NSMinY(v), MIN(m.y - H, NSMaxY(v) - H)))];
    _lastMouse = m;
    [_panel makeKeyAndOrderFront:nil];
    [_panel makeFirstResponder:_search];
    [self report:kPickerOpened];
}

- (void)report:(unsigned char)code { if (gReport >= 0) write(gReport, &code, 1); }

// Closes the window. The process ends too, unless the watcher keeps it for next time.
- (void)finish:(int)code {
    if (gReport < 0) exit(code);
    if (!_panel.visible) return;
    [self hidePreview];
    _panel.delegate = nil;  // hiding resigns key, which would report closing twice
    [_panel orderOut:nil];
    _panel.delegate = self;
    [self report:code];
    _search.stringValue = @"";
    _stale = true;
    [self prepareSoon];
}
- (void)toggle { _panel.visible ? [self finish:kExitNothing] : [self show]; }

- (void)menuNeedsUpdate:(NSMenu*)m {
    while (m.numberOfItems > 1) [m removeItemAtIndex:1];  // the first is the button itself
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
}

- (void)toggleLogin {
    setLogin(SMAppService.mainAppService.status != SMAppServiceStatusEnabled);
    [self finish:kExitNothing];
}
- (void)toggleMenuBar {
    prefSet(CFSTR("menuBar"), !prefBool(CFSTR("menuBar")));
    if (getppid() > 1) kill(getppid(), SIGUSR2);
    [self finish:kExitNothing];
}
- (void)quit { [self finish:kExitQuit]; }
- (void)clearAll {
    for (auto& c : gClips)
        if (!isPinned(c.name)) unlink((gDir + "/" + c.name).c_str());
    [self reload:0];
}
- (void)windowDidResignKey:(NSNotification*)n { [self finish:kExitNothing]; }

// ---- list

- (void)reload:(NSInteger)row {
    for (auto& c : gClips) munmap((void*)c.map, c.size);
    gClips.clear();
    _stale = false;
    loadAll();
    [self filter:row];
}
- (void)filter:(NSInteger)row {
    [self hidePreview];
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
// Highlights the row under the pointer, but only when the pointer really moved,
// so it does not fight the arrow keys.
- (void)mouseMoved:(NSEvent*)e {
    NSPoint at = [_panel convertPointToScreen:e.locationInWindow];
    if (NSEqualPoints(at, _lastMouse)) return;
    _lastMouse = at;
    NSInteger row = [_table rowAtPoint:[_table convertPoint:e.locationInWindow fromView:nil]];
    if (row < 0 || row == _previewRow) return;
    [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
    [self previewSoon];
}

// ---- preview

- (void)hidePreview {
    _previewRow = -1;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(showPreview) object:nil];
    if (!_preview.visible) return;
    [_panel removeChildWindow:_preview];
    [_preview orderOut:nil];
}
- (void)previewSoon {
    _previewRow = _table.selectedRow;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(showPreview) object:nil];
    [self performSelector:@selector(showPreview) withObject:nil afterDelay:_preview.visible ? 0.08 : 0.5];
}
- (void)showPreview {
    NSInteger row = _table.selectedRow;
    if (row < 0 || row >= (NSInteger)gShown.size()) return;
    const Clip& c = gClips[gShown[row]];
    if (!_preview) _preview = [Preview new];
    NSRect r = [_panel convertRectToScreen:[_table convertRect:[_table rectOfRow:row] toView:nil]];
    CGFloat top = MIN(NSMaxY(r), NSMaxY(_panel.frame));

    NSDateFormatter* f = [NSDateFormatter new];
    f.dateStyle = NSDateFormatterMediumStyle;
    f.timeStyle = NSDateFormatterShortStyle;
    f.doesRelativeDateFormatting = YES;
    NSString* when = [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:
        strtoull(c.name.substr(0, 16).c_str(), nullptr, 16) / 1e6]];
    NSString* app = sourceOf(c).name;
    NSString* line = app ? [NSString stringWithFormat:@"Copied from %@\n%@", app, when]
                         : [@"Copied " stringByAppendingString:when];
    if (c.h()->kind == kImage) {
        std::string name = c.name;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSString* dims = nil;
            NSImage* i = decode(name, 1000, &dims);
            dispatch_async(dispatch_get_main_queue(), ^{
                NSInteger now = self->_table.selectedRow;
                if (!i || now < 0 || now >= (NSInteger)gShown.size() || gClips[gShown[now]].name != name) return;
                [self->_preview showImage:i info:[NSString stringWithFormat:@"%@  ·  %@", line, dims]
                                   beside:self->_panel top:top];
            });
        });
        return;
    }
    NSString* s;
    if (c.h()->kind == kFile) {
        s = fileURL(c).path ?: title(c);
        if (c.h()->items > 1) s = [s stringByAppendingFormat:@"\nand %u more", c.h()->items - 1];
    } else {
        s = [[NSString alloc] initWithBytes:c.main() length:c.h()->mainLen encoding:NSUTF8StringEncoding] ?: title(c);
        line = [line stringByAppendingFormat:@"  ·  %@ characters",
                [NSNumberFormatter localizedStringFromNumber:@(s.length) numberStyle:NSNumberFormatterDecimalStyle]];
        const NSUInteger most = 20000;  // enough to read, quick to lay out
        if (s.length > most)
            s = [[s substringToIndex:[s rangeOfComposedCharacterSequenceAtIndex:most].location] stringByAppendingString:@"…"];
    }
    [_preview showText:s info:line beside:_panel top:top];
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
    bool image = c.h()->kind == kImage;
    NSString* sym = image ? @"photo" : c.h()->kind == kFile ? @"doc" : @"text.alignleft";
    Source from = sourceOf(c);
    v.app.image = from.icon ?: [NSImage imageWithSystemSymbolName:sym accessibilityDescription:nil];
    v.app.accessibilityLabel = from.name;
    v.imageView.image = nil;
    v.thumbWidth.constant = image ? 80 : 0;
    v.thumbGap.constant = image ? 8 : 0;
    if (image) [self thumbnail:c.name into:v index:idx];
    return v;
}
- (void)thumbnail:(std::string)name into:(Cell*)cell index:(int)idx {
    NSString* key = @(name.substr(0, 33).c_str());  // the same with or without its pin
    if (NSArray* hit = [_thumbs objectForKey:key]) {
        cell.imageView.image = hit[0];
        cell.textField.stringValue = hit[1];
        return;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString* dims = nil;
        NSImage* image = decode(name, 160, &dims);
        if (!image) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self->_thumbs setObject:@[image, [@"Image  " stringByAppendingString:dims]] forKey:key];
            if (cell.clip != idx || idx >= (int)gClips.size() || gClips[idx].name != name) return;
            cell.imageView.image = image;
            cell.textField.stringValue = [@"Image  " stringByAppendingString:dims];
        });
    });
}

// ---- actions

- (void)choose:(NSInteger)row plain:(BOOL)plain {
    if (row < 0 || row >= (NSInteger)gShown.size()) return;
    const Clip& c = gClips[gShown[row]];
    if (!copyToPasteboard(c, plain && c.h()->kind == kText)) { NSBeep(); return; }
    _panel.delegate = nil;  // hiding resigns key, which would report "nothing chosen"
    if (gReport < 0) [_panel orderOut:nil];
    [self finish:kExitPaste];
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
        case 53: [self finish:kExitNothing]; return YES;
        case 125: [self select:row + 1]; [self previewSoon]; return YES;
        case 126: [self select:row - 1]; [self previewSoon]; return YES;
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
        if (argc > 2 && !strcmp(argv[1], "--stay")) {
            gReport = atoi(argv[2]);
            signal(SIGPIPE, SIG_IGN);
            signal(SIGUSR1, SIG_IGN);
            static dispatch_source_t toggle, gone;  // kept for the life of the process
            toggle = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGUSR1, 0,
                                            dispatch_get_main_queue());
            dispatch_source_set_event_handler(toggle, ^{ [app toggle]; });
            dispatch_resume(toggle);
            gone = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, getppid(), DISPATCH_PROC_EXIT,
                                          dispatch_get_main_queue());
            dispatch_source_set_event_handler(gone, ^{ exit(0); });
            dispatch_resume(gone);
        }
        NSApp.delegate = app;
        [NSApp run];
    }
}

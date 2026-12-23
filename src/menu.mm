// Optional menu bar icon. A separate process, so its AppKit memory is only
// spent by people who turn it on. Talks to the watcher (its parent) by signal.
#import <Cocoa/Cocoa.h>
#include <signal.h>
#include "prefs.h"

static NSImage* symbol() {
    NSImage* i = [NSImage imageNamed:@"MenuIcon"];
    [i setTemplate:YES];  // `template` is a C++ keyword
    i.accessibilityDescription = @"Featherclip";
    return i;
}

@interface Menu : NSObject <NSApplicationDelegate>
@end
@implementation Menu {
    NSStatusItem* _item;
    NSMenu* _options;
}
- (instancetype)init {
    self = [super init];
    _options = [NSMenu new];
    [_options addItemWithTitle:@"Hide menu bar icon" action:@selector(hide) keyEquivalent:@""].target = self;
    [_options addItemWithTitle:@"Quit Featherclip" action:@selector(quit) keyEquivalent:@""].target = self;
    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    _item.button.image = symbol();
    _item.button.target = self;
    _item.button.action = @selector(clicked);
    [_item.button sendActionOn:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown];
    return self;
}
// Click opens the history; right-click or Control-click shows the options.
- (void)clicked {
    NSEvent* e = NSApp.currentEvent;
    if (e.type != NSEventTypeRightMouseDown && !(e.modifierFlags & NSEventModifierFlagControl)) {
        [self open];
        return;
    }
    _item.menu = _options;
    [_item.button performClick:nil];
    _item.menu = nil;
}
- (void)open { kill(getppid(), SIGUSR1); }
- (void)hide { prefSet(CFSTR("menuBar"), false); kill(getppid(), SIGUSR2); }
- (void)quit { kill(getppid(), SIGTERM); }

// Sharing the app's bundle, this process may get the system's "open again" and
// "quit" requests in place of the watcher, so pass them on.
- (BOOL)applicationShouldHandleReopen:(NSApplication*)a hasVisibleWindows:(BOOL)v { [self open]; return NO; }
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication*)a { [self quit]; return NSTerminateNow; }
@end

int main() {
    @autoreleasepool {
        pid_t parent = getppid();
        if (parent <= 1) return 1;  // only useful when started by the watcher
        dispatch_source_t gone = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, parent,
                                                        DISPATCH_PROC_EXIT, dispatch_get_main_queue());
        dispatch_source_set_event_handler(gone, ^{ exit(0); });
        dispatch_resume(gone);

        [NSApplication sharedApplication];
        NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
        Menu* menu __attribute__((objc_precise_lifetime)) = [Menu new];
        NSApp.delegate = menu;
        [NSApp run];
    }
}

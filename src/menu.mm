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

@interface Menu : NSObject
@end
@implementation Menu
- (void)open { kill(getppid(), SIGUSR1); }
- (void)hide { prefSet(CFSTR("menuBar"), false); kill(getppid(), SIGUSR2); }
- (void)quit { kill(getppid(), SIGTERM); }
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
        Menu* target = [Menu new];
        NSStatusItem* item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
        item.button.image = symbol();
        item.menu = [NSMenu new];
        [item.menu addItemWithTitle:@"Open clipboard history" action:@selector(open) keyEquivalent:@""].target = target;
        [item.menu addItem:NSMenuItem.separatorItem];
        [item.menu addItemWithTitle:@"Hide menu bar icon" action:@selector(hide) keyEquivalent:@""].target = target;
        [item.menu addItemWithTitle:@"Quit Featherclip" action:@selector(quit) keyEquivalent:@""].target = target;
        [NSApp run];
    }
}

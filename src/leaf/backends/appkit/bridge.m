#import <AppKit/AppKit.h>
#include <pthread.h>
#include "bridge.h"

@interface LeafClipView : NSView
@end
@implementation LeafClipView
- (BOOL)isFlipped { return YES; }
@end

@interface LeafPushButton : NSButton {
@public
    uint64_t handle, binding;
}
@end
@implementation LeafPushButton
@end

typedef struct {
    uint64_t handle, binding;
} LeafClick;
enum { ClickLimit = 64 };

@interface LeafAppKitWindow : NSObject <NSWindowDelegate> {
@public
    NSWindow *window;
    LeafClipView *content;
    BOOL closed, overflow, waiting, woken;
    size_t readIndex, count;
    LeafClick clicks[ClickLimit];
}
- (void)recordClick:(LeafPushButton *)sender;
@end

@implementation LeafAppKitWindow
- (void)wakePump {
    if (!waiting || woken) return;
    woken = YES;
    // Accessibility actions and close may run while nextEvent is still waiting.
    NSEvent *event = [NSEvent otherEventWithType:NSEventTypeApplicationDefined
        location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0
        context:nil subtype:0 data1:0 data2:0];
    [NSApp postEvent:event atStart:YES];
}
- (void)recordClick:(LeafPushButton *)sender {
    if (closed || !sender.enabled) return;
    if (count == ClickLimit) overflow = YES;
    else clicks[count++] = (LeafClick){ sender->handle, sender->binding };
    [self wakePump];
}
- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    closed = YES;
    count = readIndex = 0;
    [self wakePump];
}
- (void)dealloc {
    [window release];
    [content release];
    [super dealloc];
}
@end

static LeafClipView *clipView(void) {
    LeafClipView *view = [[LeafClipView alloc] initWithFrame:NSZeroRect];
    if (@available(macOS 14.0, *)) view.clipsToBounds = YES;
    return view;
}

static NSControl *controlFor(NSView *wrapper) {
    return (NSControl *)wrapper.subviews.firstObject;
}

int leaf_appkit_main_thread(void) {
    return pthread_main_np() != 0;
}

void *leaf_appkit_open(const char *title, size_t length, double width, double height) {
    if (!leaf_appkit_main_thread()) return NULL;
    @autoreleasepool {
        static BOOL launched;
        [NSApplication sharedApplication];
        if (![NSApp setActivationPolicy:NSApplicationActivationPolicyRegular]) return NULL;
        if (!launched) {
            [NSApp finishLaunching];
            launched = YES;
        }
        NSString *caption = [[[NSString alloc] initWithBytes:title length:length
            encoding:NSUTF8StringEncoding] autorelease];
        if (!caption) return NULL;
        LeafAppKitWindow *owner = [[LeafAppKitWindow alloc] init];
        owner->window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
            styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
            backing:NSBackingStoreBuffered defer:NO];
        owner->content = clipView();
        if (!owner->window || !owner->content) {
            [owner release];
            return NULL;
        }
        owner->window.releasedWhenClosed = NO;
        owner->window.title = caption;
        owner->window.contentView = owner->content;
        owner->window.delegate = owner;
        [owner->window center];
        return owner;
    }
}

void leaf_appkit_content(void *raw, double *width, double *height, double *scale) {
    @autoreleasepool {
        LeafAppKitWindow *owner = raw;
        NSSize size = owner->content.bounds.size;
        *width = size.width;
        *height = size.height;
        *scale = owner->window.backingScaleFactor;
    }
}

void leaf_appkit_show(void *raw) {
    @autoreleasepool {
        LeafAppKitWindow *owner = raw;
        [owner->window makeKeyAndOrderFront:nil];
        if (@available(macOS 14.0, *)) [NSApp activate];
        else [NSApp activateIgnoringOtherApps:YES];
    }
}

int leaf_appkit_status(void *raw) {
    LeafAppKitWindow *owner = raw;
    if (owner->overflow) return -1;
    return owner->closed ? 0 : 1;
}

int leaf_appkit_step(void *raw) {
    @autoreleasepool {
        LeafAppKitWindow *owner = raw;
        int status = leaf_appkit_status(owner);
        if (status != 1) return status;
        // Flush displays after the preceding Nim turn, before waiting for input.
        [NSApp updateWindows];
        status = leaf_appkit_status(owner);
        if (status != 1 || owner->count) return status;
        owner->waiting = YES;
        owner->woken = NO;
        NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny
            untilDate:[NSDate distantFuture] inMode:NSDefaultRunLoopMode dequeue:YES];
        owner->waiting = NO;
        if (event && leaf_appkit_status(owner) == 1) [NSApp sendEvent:event];
        return leaf_appkit_status(owner);
    }
}

int leaf_appkit_click(void *raw, uint64_t *handle, uint64_t *binding) {
    LeafAppKitWindow *owner = raw;
    if (leaf_appkit_status(owner) != 1 || owner->readIndex == owner->count) return 0;
    LeafClick click = owner->clicks[owner->readIndex++];
    if (owner->readIndex == owner->count) owner->readIndex = owner->count = 0;
    *handle = click.handle;
    *binding = click.binding;
    return 1;
}

void leaf_appkit_close(void *raw) {
    @autoreleasepool {
        LeafAppKitWindow *owner = raw;
        owner->window.delegate = nil;
        if (!owner->closed) [owner->window close];
        [owner release];
    }
}

void *leaf_appkit_create(void *raw, int button, uint64_t handle, uint64_t binding) {
    @autoreleasepool {
        LeafAppKitWindow *owner = raw;
        LeafClipView *wrapper = clipView();
        if (!wrapper) return NULL;
        NSControl *control;
        if (button) {
            LeafPushButton *push = [[LeafPushButton alloc] initWithFrame:NSZeroRect];
            if (push) {
                [push setButtonType:NSButtonTypeMomentaryPushIn];
                push.bezelStyle = NSBezelStyleRounded;
                push.target = owner;
                push.action = @selector(recordClick:);
                push->handle = handle;
                push->binding = binding;
            }
            control = [push autorelease];
        } else {
            control = [NSTextField wrappingLabelWithString:@""];
        }
        if (!control) {
            [wrapper release];
            return NULL;
        }
        [wrapper addSubview:control];
        return wrapper;
    }
}

int leaf_appkit_write(void *raw, const char *text, size_t length, double font,
                      int enabled, int primary, int single_line) {
    @autoreleasepool {
        NSString *caption = [[[NSString alloc] initWithBytes:text length:length
            encoding:NSUTF8StringEncoding] autorelease];
        if (!caption) return 0;
        NSControl *control = controlFor(raw);
        control.font = [NSFont systemFontOfSize:font > 0 ? font : [NSFont systemFontSize]];
        if ([control isKindOfClass:[LeafPushButton class]]) {
            NSButton *button = (NSButton *)control;
            button.title = caption;
            button.enabled = enabled != 0;
            button.bezelColor = primary ? NSColor.controlAccentColor : nil;
        } else {
            NSTextField *label = (NSTextField *)control;
            label.stringValue = caption;
            label.cell.usesSingleLineMode = single_line != 0;
            label.cell.wraps = single_line == 0;
            label.lineBreakMode = single_line ? NSLineBreakByTruncatingTail : NSLineBreakByWordWrapping;
        }
        return 1;
    }
}

void leaf_appkit_measure(void *raw, double available_width, double *width, double *height) {
    @autoreleasepool {
        NSControl *control = controlFor(raw);
        NSCell *cell = control.cell;
        NSSize size = cell.cellSize;
        if ([control isKindOfClass:[NSTextField class]] && cell.wraps && size.width > available_width) {
            CGFloat limit = MAX(1.0, available_width);
            size = [cell cellSizeForBounds:NSMakeRect(0, 0, limit, CGFLOAT_MAX)];
            size.width = MIN(size.width, limit);
        }
        *width = size.width;
        *height = size.height;
    }
}

void leaf_appkit_place(void *raw, void *view, size_t index,
                       double x, double y, double w, double h,
                       double cx, double cy, double cw, double ch) {
    @autoreleasepool {
        LeafAppKitWindow *owner = raw;
        NSView *wrapper = view;
        NSRect clip = NSIntersectionRect(NSMakeRect(x, y, w, h), NSMakeRect(cx, cy, cw, ch));
        wrapper.hidden = NSIsEmptyRect(clip);
        wrapper.frame = clip;
        controlFor(wrapper).frame = NSMakeRect(x - clip.origin.x, y - clip.origin.y, w, h);
        NSArray<NSView *> *siblings = owner->content.subviews;
        if (index < siblings.count && siblings[index] == wrapper) return;
        [wrapper removeFromSuperview];
        siblings = owner->content.subviews;
        if (index == 0 || siblings.count == 0)
            [owner->content addSubview:wrapper positioned:NSWindowBelow relativeTo:nil];
        else [owner->content addSubview:wrapper positioned:NSWindowAbove
            relativeTo:siblings[MIN(index, siblings.count) - 1]];
    }
}

void leaf_appkit_drop(void *raw) {
    @autoreleasepool {
        NSView *wrapper = raw;
        NSControl *control = controlFor(wrapper);
        if ([control isKindOfClass:[LeafPushButton class]]) {
            control.target = nil;
            control.action = NULL;
        }
        [wrapper removeFromSuperview];
        [wrapper release];
    }
}

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <dispatch/dispatch.h>
#include "bridge.h"

@interface LeafButton : UIButton
@property(nonatomic) uint64_t handle, binding;
@end
@implementation LeafButton
@end

@interface LeafController : UIViewController
@property(nonatomic, strong) UIView *canvas;
@property(nonatomic) uint64_t token, epoch;
@property(nonatomic) BOOL active, scheduled, connected, attempted, connecting;
- (void)record:(LeafButton *)sender;
- (void)connectIfReady;
@end

@implementation LeafController
- (void)loadView {
    self.view = [UIView new];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.canvas = [UIView new];
    self.canvas.clipsToBounds = YES;
    [self.view addSubview:self.canvas];
}
- (void)scheduleTurn {
    if (!self.active || self.scheduled) return;
    self.scheduled = YES;
    uint64_t epoch = self.epoch;
    __weak LeafController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        LeafController *owner = weakSelf;
        if (!owner || !owner.active || owner.epoch != epoch) return;
        owner.scheduled = NO;
        CGSize size = owner.canvas.bounds.size;
        [owner connectIfReady];
        if (owner.connected) {
            int result = leaf_ui_turn(owner.token, epoch, size.width, size.height);
            if (result < 0) owner.connected = NO;
            if (result > 0) [owner scheduleTurn];
        }
    });
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect area = self.view.safeAreaLayoutGuide.layoutFrame;
    if (!CGRectEqualToRect(area, self.canvas.frame)) {
        self.canvas.frame = area;
        [self scheduleTurn];
    }
}
- (void)connectIfReady {
    CGSize size = self.canvas.bounds.size;
    if (!self.active || self.connected || self.attempted || self.connecting || size.width <= 0 || size.height <= 0) return;
    // Retry a failed mount on the next activation, never spin on a missing asset.
    self.attempted = YES;
    static uint64_t nextToken;
    if (nextToken == UINT64_MAX) return;
    self.token = ++nextToken;
    NSString *path = NSBundle.mainBundle.resourcePath;
    self.connecting = YES;
    self.connected = leaf_ui_connect(self.token, (__bridge void *)self,
        (char *)path.fileSystemRepresentation, size.width, size.height,
        self.view.window.windowScene.screen.scale) != 0;
    self.connecting = NO;
    if (self.connected && self.active) leaf_ui_activate(self.token, self.epoch);
}
- (void)activate {
    if (self.active || self.epoch == UINT64_MAX) return;
    self.active = YES;
    self.attempted = NO;
    self.epoch++;
    if (self.connected) leaf_ui_activate(self.token, self.epoch);
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
    [self scheduleTurn];
}
- (void)record:(LeafButton *)sender {
    if (self.active && self.connected && sender.enabled && [sender isDescendantOfView:self.canvas] &&
        leaf_ui_action(self.token, self.epoch, sender.handle, sender.binding)) [self scheduleTurn];
}
- (void)suspend {
    self.active = NO;
    self.scheduled = NO;
    leaf_ui_suspend(self.token, self.epoch);
}
- (void)disconnect {
    [self suspend];
    self.connected = NO;
    leaf_ui_disconnect(self.token);
}
@end

@interface LeafSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property(nonatomic, strong) UIWindow *window;
@end
@implementation LeafSceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session
      options:(UISceneConnectionOptions *)options {
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [LeafController new];
    [self.window makeKeyAndVisible];
}
- (void)sceneDidBecomeActive:(UIScene *)scene {
    if (scene == self.window.windowScene) [(LeafController *)self.window.rootViewController activate];
}
- (void)sceneWillResignActive:(UIScene *)scene {
    if (scene == self.window.windowScene) [(LeafController *)self.window.rootViewController suspend];
}
- (void)sceneDidDisconnect:(UIScene *)scene {
    if (scene != self.window.windowScene) return;
    [(LeafController *)self.window.rootViewController disconnect];
    self.window.rootViewController = nil;
    self.window = nil;
}
@end

@interface LeafAppDelegate : UIResponder <UIApplicationDelegate>
@end
@implementation LeafAppDelegate
@end

int leaf_ui_main(int argc, char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(LeafAppDelegate.class));
    }
}
int leaf_ui_main_thread(void) { return NSThread.isMainThread; }
void leaf_ui_log(const char *message) { NSLog(@"Leaf UIKit: %s", message); }
void leaf_ui_retain(void *owner) { CFRetain((CFTypeRef)owner); }
void leaf_ui_release(void *owner) { CFRelease((CFTypeRef)owner); }

void *leaf_ui_create(void *raw, int button, uint64_t handle, uint64_t binding) {
    UIView *wrapper = [UIView new];
    wrapper.clipsToBounds = YES;
    UIView *control;
    if (button) {
        LeafButton *push = [[LeafButton alloc] initWithFrame:CGRectZero];
        push.handle = handle;
        push.binding = binding;
        [push addTarget:(__bridge LeafController *)raw action:@selector(record:)
            forControlEvents:UIControlEventTouchUpInside];
        control = push;
    } else {
        control = [UILabel new];
    }
    if (!wrapper || !control) return NULL;
    [wrapper addSubview:control];
    return (__bridge_retained void *)wrapper;
}

int leaf_ui_write(void *raw, const char *text, size_t length, double fontSize,
                  int enabled, int primary, int singleLine) {
    NSString *caption = [[NSString alloc] initWithBytes:text length:length encoding:NSUTF8StringEncoding];
    if (!caption) return 0;
    UIView *control = ((__bridge UIView *)raw).subviews.firstObject;
    UIFont *font = [UIFont systemFontOfSize:fontSize > 0 ? fontSize : UIFont.systemFontSize];
    if ([control isKindOfClass:UIButton.class]) {
        UIButton *button = (UIButton *)control;
        [button setTitle:caption forState:UIControlStateNormal];
        button.titleLabel.font = font;
        button.enabled = enabled != 0;
        button.backgroundColor = primary ? UIColor.systemBlueColor : nil;
        [button setTitleColor:primary ? UIColor.whiteColor : UIColor.systemBlueColor forState:UIControlStateNormal];
        button.layer.cornerRadius = 6;
        button.contentEdgeInsets = UIEdgeInsetsMake(6, 12, 6, 12);
    } else {
        UILabel *label = (UILabel *)control;
        label.text = caption;
        label.font = font;
        label.numberOfLines = singleLine ? 1 : 0;
        label.lineBreakMode = singleLine ? NSLineBreakByTruncatingTail : NSLineBreakByWordWrapping;
    }
    return 1;
}

void leaf_ui_measure(void *raw, double available, double *width, double *height) {
    UIView *control = ((__bridge UIView *)raw).subviews.firstObject;
    CGSize size = [control sizeThatFits:CGSizeMake(MAX(1, available), CGFLOAT_MAX)];
    *width = size.width;
    *height = size.height;
}
void leaf_ui_place(void *raw, void *view, size_t index, double x, double y, double w, double h,
                   double cx, double cy, double cw, double ch) {
    LeafController *owner = (__bridge LeafController *)raw;
    UIView *wrapper = (__bridge UIView *)view;
    CGRect clip = CGRectIntersection(CGRectMake(x,y,w,h), CGRectMake(cx,cy,cw,ch));
    wrapper.hidden = CGRectIsEmpty(clip);
    if (!wrapper.hidden) {
        wrapper.frame = clip;
        wrapper.subviews.firstObject.frame = CGRectMake(x-clip.origin.x, y-clip.origin.y, w,h);
    }
    NSArray<UIView *> *siblings = owner.canvas.subviews;
    if (index >= siblings.count || siblings[index] != wrapper)
        [owner.canvas insertSubview:wrapper atIndex:MIN(index, siblings.count)];
}
void leaf_ui_drop(void *raw) {
    UIView *wrapper = (__bridge_transfer UIView *)raw;
    UIView *control = wrapper.subviews.firstObject;
    if ([control isKindOfClass:UIControl.class])
        [(UIControl *)control removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
    [wrapper removeFromSuperview];
}

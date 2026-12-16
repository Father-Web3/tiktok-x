// MovableDownload — add-on for CleanTok.
// Lets you drag CleanTok's download button anywhere on the video and remembers the spot.
// Copyright (C) 2026 Father Lab. SPDX-License-Identifier: GPL-3.0-only
//
//   tap            -> download (unchanged, CleanTok)
//   press and hold -> CleanTok menu (unchanged)
//   touch and drag -> move the button
//   hold for 2x    -> the button fades out with TikTok's other buttons, and back after
//
// The button is found by what it does (a UIButton whose touch-up action is
// -[CTFeedActions downloadTapped:]), not by CleanTok internals, so it keeps
// working across CleanTok versions as long as those names stay the same.
// Plain Objective-C runtime hooks, no Substrate.

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <stdlib.h>
#include <string.h>

static NSString *const kTXPositionKey = @"TikTokX.downloadButtonPosition";
static const char *const kTXSubclassPrefix = "TXMovable_";

static const void *kTXAdoptedKey = &kTXAdoptedKey;
static const void *kTXDraggingKey = &kTXDraggingKey;
static const void *kTXGrabOffsetKey = &kTXGrabOffsetKey;

static NSHashTable<UIButton *> *txButtons;
static Class txFeedActionsClass;
static BOOL txHasPosition;
static CGPoint txRelative; // button center as a fraction of the video cell's size
static BOOL txSpeedingUp;  // TikTok's hold-for-2x is active

#pragma mark - Hide during hold-for-2x

// Uses alpha only; CleanTok itself shows/hides the button with `hidden`, so the two don't clash.
static CGFloat txRestingAlpha(void) {
    return txSpeedingUp ? 0.0 : 1.0;
}

static void txSetSpeedingUp(BOOL on) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ txSetSpeedingUp(on); });
        return;
    }
    if (txSpeedingUp == on) return;
    txSpeedingUp = on;
    NSArray<UIButton *> *buttons = txButtons.allObjects;
    [UIView animateWithDuration:0.2
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
                         for (UIButton *b in buttons) b.alpha = txRestingAlpha();
                     }
                     completion:nil];
}

#pragma mark - Saved position

static void txLoadPosition(void) {
    NSDictionary *d = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kTXPositionKey];
    NSNumber *x = d[@"x"], *y = d[@"y"];
    if ([x isKindOfClass:[NSNumber class]] && [y isKindOfClass:[NSNumber class]]) {
        txRelative = CGPointMake(x.doubleValue, y.doubleValue);
        txHasPosition = YES;
    }
}

static void txSavePosition(CGPoint rel) {
    txRelative = rel;
    txHasPosition = YES;
    [[NSUserDefaults standardUserDefaults] setObject:@{ @"x": @(rel.x), @"y": @(rel.y) }
                                              forKey:kTXPositionKey];
}

#pragma mark - Geometry

static CGPoint txClamp(UIView *container, CGPoint c, CGSize size) {
    CGRect b = container.bounds;
    UIEdgeInsets in = container.safeAreaInsets;
    CGFloat margin = 4.0;
    CGFloat minX = CGRectGetMinX(b) + in.left + size.width / 2 + margin;
    CGFloat maxX = CGRectGetMaxX(b) - in.right - size.width / 2 - margin;
    CGFloat minY = CGRectGetMinY(b) + in.top + size.height / 2 + margin;
    CGFloat maxY = CGRectGetMaxY(b) - in.bottom - size.height / 2 - margin;
    if (maxX < minX) maxX = minX;
    if (maxY < minY) maxY = minY;
    c.x = MIN(MAX(c.x, minX), maxX);
    c.y = MIN(MAX(c.y, minY), maxY);
    return c;
}

static CGPoint txCenterFromRelative(UIView *container, CGPoint rel) {
    CGRect b = container.bounds;
    return CGPointMake(CGRectGetMinX(b) + rel.x * CGRectGetWidth(b),
                       CGRectGetMinY(b) + rel.y * CGRectGetHeight(b));
}

static CGPoint txRelativeFromCenter(UIView *container, CGPoint c) {
    CGRect b = container.bounds;
    CGFloat w = MAX(CGRectGetWidth(b), 1.0), h = MAX(CGRectGetHeight(b), 1.0);
    return CGPointMake((c.x - CGRectGetMinX(b)) / w, (c.y - CGRectGetMinY(b)) / h);
}

#pragma mark - Per-button subclass (keeps the button where you put it)

static Class txOurSubclass(id obj) {
    for (Class c = object_getClass(obj); c; c = class_getSuperclass(c)) {
        if (strncmp(class_getName(c), kTXSubclassPrefix, strlen(kTXSubclassPrefix)) == 0) return c;
    }
    return Nil;
}

// CleanTok sets the default frame on every layout. Keep its size, move it to the saved spot.
static void txSetFrame(UIButton *self, SEL _cmd, CGRect frame) {
    CGRect r = frame;
    UIView *container = self.superview;
    if (container && frame.size.width > 0 && frame.size.height > 0) {
        BOOL dragging = [objc_getAssociatedObject(self, kTXDraggingKey) boolValue];
        if (dragging) {
            CGPoint c = self.center;
            r.origin = CGPointMake(c.x - frame.size.width / 2, c.y - frame.size.height / 2);
        } else if (txHasPosition && !CGRectIsEmpty(container.bounds)) {
            CGPoint c = txClamp(container, txCenterFromRelative(container, txRelative), frame.size);
            r.origin = CGPointMake(c.x - frame.size.width / 2, c.y - frame.size.height / 2);
        }
    }
    Class sub = txOurSubclass(self);
    struct objc_super sup = { self, sub ? class_getSuperclass(sub) : [UIButton class] };
    ((void (*)(struct objc_super *, SEL, CGRect))objc_msgSendSuper)(&sup, _cmd, r);
}

// Report the original class, the same way KVO does.
static Class txClassMethod(id self, SEL _cmd) {
    (void)_cmd;
    Class sub = txOurSubclass(self);
    return sub ? class_getSuperclass(sub) : object_getClass(self);
}

static Class txSubclassFor(Class original) {
    NSString *name = [NSString stringWithFormat:@"%s%s", kTXSubclassPrefix, class_getName(original)];
    Class sub = objc_getClass(name.UTF8String);
    if (sub) return sub;
    sub = objc_allocateClassPair(original, name.UTF8String, 0);
    if (!sub) return Nil;
    Method setFrame = class_getInstanceMethod(original, @selector(setFrame:));
    Method cls = class_getInstanceMethod(original, @selector(class));
    class_addMethod(sub, @selector(setFrame:), (IMP)txSetFrame, method_getTypeEncoding(setFrame));
    class_addMethod(sub, @selector(class), (IMP)txClassMethod, method_getTypeEncoding(cls));
    objc_registerClassPair(sub);
    return sub;
}

#pragma mark - Dragging

@interface TXDragHandler : NSObject <UIGestureRecognizerDelegate>
+ (instancetype)shared;
- (void)pan:(UIPanGestureRecognizer *)gesture;
@end

@implementation TXDragHandler

+ (instancetype)shared {
    static TXDragHandler *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [TXDragHandler new]; });
    return shared;
}

- (void)pan:(UIPanGestureRecognizer *)gesture {
    UIView *button = gesture.view;
    UIView *container = button.superview;
    if (!button || !container) return;
    CGPoint finger = [gesture locationInView:container];

    switch (gesture.state) {
        case UIGestureRecognizerStateBegan: {
            CGPoint c = button.center;
            objc_setAssociatedObject(button, kTXDraggingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(button, kTXGrabOffsetKey,
                                     [NSValue valueWithCGPoint:CGPointMake(finger.x - c.x, finger.y - c.y)],
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
            [UIView animateWithDuration:0.15 animations:^{ button.alpha = 0.7; }];
            break;
        }
        case UIGestureRecognizerStateChanged: {
            CGPoint off = [objc_getAssociatedObject(button, kTXGrabOffsetKey) CGPointValue];
            CGPoint c = CGPointMake(finger.x - off.x, finger.y - off.y);
            button.center = txClamp(container, c, button.bounds.size);
            break;
        }
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed: {
            objc_setAssociatedObject(button, kTXDraggingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(button, kTXGrabOffsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            CGPoint c = txClamp(container, button.center, button.bounds.size);
            button.center = c;
            txSavePosition(txRelativeFromCenter(container, c));
            [UIView animateWithDuration:0.15 animations:^{ button.alpha = txRestingAlpha(); }];
            // Move the buttons on the other loaded videos to the same spot.
            for (UIButton *other in txButtons.allObjects) {
                if (other != button && other.superview) [other setFrame:other.frame];
            }
            break;
        }
        default:
            break;
    }
}

// A quick vertical flick that starts on the button still scrolls the feed.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    if (![gesture isKindOfClass:[UIPanGestureRecognizer class]]) return YES;
    CGPoint v = [(UIPanGestureRecognizer *)gesture velocityInView:gesture.view];
    if (fabs(v.y) > 800.0 && fabs(v.y) > 2.0 * fabs(v.x)) return NO;
    return YES;
}

// While a drag on the button is possible, the feed's scroll and TikTok's hold-for-2x wait for it.
// CleanTok's own press-and-hold on the button itself is left alone.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
    shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)other {
    UIView *mine = gesture.view, *theirs = other.view;
    if (!mine || !theirs || theirs == mine) return NO;
    if (![mine isDescendantOfView:theirs]) return NO;
    return [other isKindOfClass:[UIPanGestureRecognizer class]] ||
           [other isKindOfClass:[UILongPressGestureRecognizer class]];
}

@end

#pragma mark - Finding CleanTok's download button

static BOOL txIsDownloadButton(UIButton *button) {
    if (!txFeedActionsClass) txFeedActionsClass = NSClassFromString(@"CTFeedActions");
    if (!txFeedActionsClass) return NO;
    for (id target in button.allTargets) {
        if (![target isKindOfClass:txFeedActionsClass]) continue;
        NSArray<NSString *> *actions = [button actionsForTarget:target
                                                forControlEvent:UIControlEventTouchUpInside];
        if ([actions containsObject:@"downloadTapped:"]) return YES;
    }
    return NO;
}

static void txAdopt(UIView *view) {
    if (![view isKindOfClass:[UIButton class]]) return;
    if (objc_getAssociatedObject(view, kTXAdoptedKey)) return;
    UIButton *button = (UIButton *)view;
    if (!txIsDownloadButton(button)) return;

    if (!txOurSubclass(button)) {
        Class original = object_getClass(button);
        if (strncmp(class_getName(original), "NSKVONotifying_", 15) == 0) return;
        Class sub = txSubclassFor(original);
        if (!sub) return;
        object_setClass(button, sub);
    }
    objc_setAssociatedObject(button, kTXAdoptedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:[TXDragHandler shared]
                                                                          action:@selector(pan:)];
    pan.maximumNumberOfTouches = 1;
    pan.delegate = [TXDragHandler shared];
    [button addGestureRecognizer:pan];
    [txButtons addObject:button];
    button.alpha = txRestingAlpha();

    if (!CGRectIsEmpty(button.frame)) [button setFrame:button.frame];
}

#pragma mark - Hooks on TikTok's video cell

static void (*txOrigLayoutSubviews)(UIView *, SEL);
static void txLayoutSubviews(UIView *self, SEL _cmd) {
    txOrigLayoutSubviews(self, _cmd);
    for (UIView *sub in self.subviews) txAdopt(sub);
}

static void (*txOrigDidAddSubview)(UIView *, SEL, UIView *);
static void txDidAddSubview(UIView *self, SEL _cmd, UIView *sub) {
    txOrigDidAddSubview(self, _cmd, sub);
    txAdopt(sub);
}

static BOOL txHook(Class cls, SEL sel, IMP replacement, IMP *original) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;
    IMP inherited = method_getImplementation(m);
    if (class_addMethod(cls, sel, replacement, method_getTypeEncoding(m))) {
        *original = inherited; // the class didn't define it; call the superclass version
    } else {
        *original = method_setImplementation(class_getInstanceMethod(cls, sel), replacement);
    }
    return YES;
}

#pragma mark - Hooks on TikTok's hold-for-2x

// TikTok tells every speed-up listener when 2x starts and ends. Hooking all of them means
// whichever one this TikTok build calls, the button follows. Repeated calls are harmless.
static NSMutableSet<NSString *> *txHooked;

static BOOL txOnce(Class cls, SEL sel) {
    NSString *key = [NSString stringWithFormat:@"%s %s", class_getName(cls), sel_getName(sel)];
    if ([txHooked containsObject:key]) return NO;
    [txHooked addObject:key];
    return YES;
}

static void txHookSpeedEvent(NSString *className, NSString *selectorName, BOOL starting) {
    Class cls = NSClassFromString(className);
    SEL sel = NSSelectorFromString(selectorName);
    if (!cls || !class_getInstanceMethod(cls, sel) || !txOnce(cls, sel)) return;
    IMP *original = calloc(1, sizeof(IMP)); // lives for the life of the app
    const char *types = method_getTypeEncoding(class_getInstanceMethod(cls, sel));
    unsigned int args = method_getNumberOfArguments(class_getInstanceMethod(cls, sel));
    id block = nil;
    if (args == 2 && types[0] == 'v') {
        block = ^(id self) {
            if (*original) ((void (*)(id, SEL))*original)(self, sel);
            txSetSpeedingUp(starting);
        };
    } else if (args == 3 && types[0] == 'v' && strstr(types, "B16")) {            // (BOOL)
        block = ^(id self, BOOL a) {
            if (*original) ((void (*)(id, SEL, BOOL))*original)(self, sel, a);
            txSetSpeedingUp(starting);
        };
    } else if (args == 4 && types[0] == 'v' && strstr(types, "B16d20")) {         // (BOOL, double)
        block = ^(id self, BOOL a, double b) {
            if (*original) ((void (*)(id, SEL, BOOL, double))*original)(self, sel, a, b);
            txSetSpeedingUp(starting);
        };
    }
    if (!block) return;
    txHook(cls, sel, imp_implementationWithBlock(block), original);
}

static void txInstallSpeedHooks(void) {
    NSArray<NSString *> *listeners = @[
        @"TTKFeedInteractionLongPressMultiDelegateDispatcher",
        @"TTKFeedInteractionPlayerContainerElement",
        @"TTKPortraitLongPressSpeedUpPlugin",
        @"TTKFeedInteractionLandscapeLongPressSpeedUpPlugin",
        @"TTKPlayInteractionCampaignTaskManager",
    ];
    for (NSString *c in listeners) {
        txHookSpeedEvent(c, @"startLongPressSpeedup", YES);
        txHookSpeedEvent(c, @"endLongPressSpeedup", NO);
    }
    NSString *manager = @"TTKFeedInteractionLongPressSpeedUpManager";
    txHookSpeedEvent(manager, @"startFastPlayBack", YES);
    txHookSpeedEvent(manager, @"startFastPlayBack:", YES);
    txHookSpeedEvent(manager, @"stopFastPlayBack", NO);
    txHookSpeedEvent(manager, @"stopFastPlayBack:", NO);
    txHookSpeedEvent(manager, @"stopFastPlayBack:expectedPlaybackRate:", NO);
}

static BOOL txInstall(void) {
    static BOOL installed;
    txInstallSpeedHooks();
    if (installed) return YES;
    Class cell = NSClassFromString(@"AWEFeedViewTemplateCell");
    if (!cell) return NO;
    BOOL ok = txHook(cell, @selector(layoutSubviews), (IMP)txLayoutSubviews, (IMP *)&txOrigLayoutSubviews);
    ok = txHook(cell, @selector(didAddSubview:), (IMP)txDidAddSubview, (IMP *)&txOrigDidAddSubview) && ok;
    installed = ok;
    return ok;
}

__attribute__((constructor)) static void txInit(void) {
    @autoreleasepool {
        txButtons = [NSHashTable weakObjectsHashTable];
        txHooked = [NSMutableSet set];
        txLoadPosition();
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidEnterBackgroundNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
                                                          (void)note;
                                                          txSetSpeedingUp(NO);
                                                      }];
        if (txInstall()) return;
        // TikTok's feed class wasn't loaded yet; try again once the app has started.
        __block id observer = [[NSNotificationCenter defaultCenter]
            addObserverForName:UIApplicationDidFinishLaunchingNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
                        (void)note;
                        txInstall();
                        [[NSNotificationCenter defaultCenter] removeObserver:observer];
                        observer = nil;
                    }];
    }
}

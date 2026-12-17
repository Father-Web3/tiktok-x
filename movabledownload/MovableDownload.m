// MovableDownload — add-on for CleanTok.
// Lets you drag CleanTok's download button anywhere on the video and remembers the spot.
// Copyright (C) 2026 Father Lab. SPDX-License-Identifier: GPL-3.0-only
//
//   tap            -> download (unchanged, CleanTok)
//   press and hold -> CleanTok menu (unchanged)
//   touch and drag -> move the button
//   hold for 2x    -> the button fades out with TikTok's other buttons, and back after
//
// It also adds a "Support Father Lab" row at the end of CleanTok's settings, which opens
// fatherlab.dev/donate. CleanTok's own sections are left exactly as they are.
//
// And with CleanTok's ad switch on, it takes ads out of the lists TikTok downloads, before the
// feed ever sees them, so there's nothing left to skip (see "Ads left out before the feed").
// It also shows the name TikTok X where CleanTok shows its own name.
//
// The button is found by what it does (a UIButton whose touch-up action is
// -[CTFeedActions downloadTapped:]), not by CleanTok internals, so it keeps
// working across CleanTok versions as long as those names stay the same.
// Plain Objective-C runtime hooks, no Substrate.

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

static NSString *const kTXHelperVersion = @"1.2";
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

#pragma mark - Support row in CleanTok's settings

// CleanTok's settings screen (CTSettingsViewController, a UITableViewController) answers six
// table questions. Each hook answers for one extra section after CleanTok's own and passes every
// other section to CleanTok unchanged.
static NSString *const kTXDonateURL = @"https://fatherlab.dev/donate";

static NSInteger (*txOrigSections)(id, SEL, UITableView *);
static NSInteger (*txOrigRows)(id, SEL, UITableView *, NSInteger);
static NSString *(*txOrigHeader)(id, SEL, UITableView *, NSInteger);
static NSString *(*txOrigFooter)(id, SEL, UITableView *, NSInteger);
static UITableViewCell *(*txOrigCell)(id, SEL, UITableView *, NSIndexPath *);
static void (*txOrigSelect)(id, SEL, UITableView *, NSIndexPath *);

static BOOL txIsSupportSection(id self, UITableView *tableView, NSInteger section) {
    return section == txOrigSections(self, @selector(numberOfSectionsInTableView:), tableView);
}

static NSInteger txSections(id self, SEL _cmd, UITableView *tableView) {
    return txOrigSections(self, _cmd, tableView) + 1;
}

static NSInteger txRows(id self, SEL _cmd, UITableView *tableView, NSInteger section) {
    return txIsSupportSection(self, tableView, section) ? 1 : txOrigRows(self, _cmd, tableView, section);
}

static NSString *txHeader(id self, SEL _cmd, UITableView *tableView, NSInteger section) {
    return txIsSupportSection(self, tableView, section) ? @"Support" : txOrigHeader(self, _cmd, tableView, section);
}

static NSString *txFooter(id self, SEL _cmd, UITableView *tableView, NSInteger section) {
    if (txIsSupportSection(self, tableView, section)) {
        return @"TikTok X is free and stays free. Donations are optional, help keep it updated and don't unlock anything.";
    }
    return txOrigFooter(self, _cmd, tableView, section);
}

static UITableViewCell *txCell(id self, SEL _cmd, UITableView *tableView, NSIndexPath *indexPath) {
    if (!txIsSupportSection(self, tableView, indexPath.section)) return txOrigCell(self, _cmd, tableView, indexPath);
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.textLabel.text = @"Support Father Lab";
    cell.textLabel.textColor = tableView.tintColor;
    cell.imageView.image = [UIImage systemImageNamed:@"heart.fill"];
    cell.imageView.tintColor = UIColor.systemPinkColor;
    return cell;
}

static void txSelect(id self, SEL _cmd, UITableView *tableView, NSIndexPath *indexPath) {
    if (!txIsSupportSection(self, tableView, indexPath.section)) {
        txOrigSelect(self, _cmd, tableView, indexPath);
        return;
    }
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSURL *url = [NSURL URLWithString:kTXDonateURL];
    if (url) [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
}

static void txInstallSupportRow(void) {
    static BOOL installed;
    if (installed) return;
    Class settings = NSClassFromString(@"CTSettingsViewController");
    if (!settings) return;
    SEL sels[] = {
        @selector(numberOfSectionsInTableView:), @selector(tableView:numberOfRowsInSection:),
        @selector(tableView:titleForHeaderInSection:), @selector(tableView:titleForFooterInSection:),
        @selector(tableView:cellForRowAtIndexPath:), @selector(tableView:didSelectRowAtIndexPath:),
    };
    // All six or none: a half-hooked table would ask CleanTok about a section it doesn't have.
    for (size_t i = 0; i < sizeof(sels) / sizeof(sels[0]); i++) {
        if (!class_getInstanceMethod(settings, sels[i])) return;
    }
    installed = YES;
    txHook(settings, sels[0], (IMP)txSections, (IMP *)&txOrigSections);
    txHook(settings, sels[1], (IMP)txRows, (IMP *)&txOrigRows);
    txHook(settings, sels[2], (IMP)txHeader, (IMP *)&txOrigHeader);
    txHook(settings, sels[3], (IMP)txFooter, (IMP *)&txOrigFooter);
    txHook(settings, sels[4], (IMP)txCell, (IMP *)&txOrigCell);
    txHook(settings, sels[5], (IMP)txSelect, (IMP *)&txOrigSelect);
}

#pragma mark - TikTok X's name in CleanTok's screens

// CleanTok's sentences that mention its name were rewritten in its binary (same length, see
// tools/patch_cleantok_text.py). The bare name "CleanTok" was left there, because CleanTok also
// uses that string as a temp folder name, as the tag in its settings backups and to spot its own
// code in crash logs. Where that string is shown (the settings and welcome header, and the
// version row in Diagnostics), it's swapped here.
static id txShownName(id name) {
    return ([name isKindOfClass:[NSString class]] && [name isEqualToString:@"CleanTok"]) ? @"TikTok X" : name;
}

static id (*txOrigAppName)(id, SEL);
static id txAppName(id self, SEL _cmd) {
    return txShownName(txOrigAppName(self, _cmd));
}

static id (*txOrigSubtitleContent)(id, SEL, id, id);
static id txSubtitleContent(id self, SEL _cmd, id title, id detail) {
    return txOrigSubtitleContent(self, _cmd, txShownName(title), detail);
}

static void txInstallShownName(void) {
    Class style = NSClassFromString(@"CTBrandStyle");
    SEL appName = NSSelectorFromString(@"appName");
    Method m = style ? class_getInstanceMethod(style, appName) : NULL;
    if (m && strcmp(method_getTypeEncoding(m), "@16@0:8") == 0 && txOnce(style, appName)) {
        txHook(style, appName, (IMP)txAppName, (IMP *)&txOrigAppName);
    }
    Class diagnostics = NSClassFromString(@"CTDiagnosticsViewController");
    SEL row = NSSelectorFromString(@"subtitleContentWithTitle:detail:");
    m = diagnostics ? class_getInstanceMethod(diagnostics, row) : NULL;
    if (m && strcmp(method_getTypeEncoding(m), "@32@0:8@16@24") == 0 && txOnce(diagnostics, row)) {
        txHook(diagnostics, row, (IMP)txSubtitleContent, (IMP *)&txOrigSubtitleContent);
    }
}

#pragma mark - Ads left out before the feed

// CleanTok's ad switch jumps past an ad once it's on screen: a black cover saying "Ad skipped",
// then a scroll. This takes ads out of the lists TikTok downloads (the For You feed and the other
// feed tabs, the ads TikTok fetches to slot in later, and the ads it puts between a creator's
// videos), so the feed never gets them and there's nothing to skip. It follows the same switch
// and stays off while CleanTok's safe mode is on. CleanTok's skip stays as the fallback for
// anything that still gets through.
//
// An ad is whatever TikTok itself calls one: -[AWEAwemeModel isAds], -isSoftAds, and
// -isAdsOrPseudoAds, which also covers "pseudo" ads through the video's commerce model.

typedef NS_ENUM(NSInteger, TXAdList) {
    TXAdListFeed,    // feed downloads
    TXAdListLater,   // "candidate" ads TikTok fetches to slot into the feed later
    TXAdListProfile, // ads fetched to go between a creator's videos
    TXAdListCount
};

static atomic_bool txNoAds;
static atomic_long txListsChecked;
static atomic_long txAdsLeftOut[TXAdListCount];
static atomic_long txAdsLeftOutOnRead;
static atomic_long txProfileAdsTurnedDown;
static Class txAwemeClass;
static SEL txSelIsAds, txSelIsSoftAds, txSelIsAdsOrPseudoAds;
static NSMutableArray<NSString *> *txAdHooked, *txAdNotHooked; // main thread only
static NSString *const kTXAdGroup = @"Ads left out before the feed";

static BOOL txSendBool(id obj, SEL sel) {
    return obj && sel && [obj respondsToSelector:sel] && ((BOOL (*)(id, SEL))objc_msgSend)(obj, sel);
}

// `whenStored` adds TikTok's pseudo-ad check, which reads the video's commerce model. That runs
// once, as a list is stored. Reads only use the flags that come with the download (isAds,
// isSoftAds), so two reads of the same list always give the same items in the same order.
static BOOL txIsAd(id item, BOOL whenStored) {
    if (!txAwemeClass || ![item isKindOfClass:txAwemeClass]) return NO;
    if (txSendBool(item, txSelIsAds) || txSendBool(item, txSelIsSoftAds)) return YES;
    return whenStored && txSendBool(item, txSelIsAdsOrPseudoAds);
}

// Any thread: TikTok stores these lists while it parses downloads in the background.
static id txWithoutAds(id list, TXAdList kind, BOOL whenStored) {
    if (!atomic_load(&txNoAds) || ![list isKindOfClass:[NSArray class]]) return list;
    NSArray *items = list;
    if (whenStored) atomic_fetch_add(&txListsChecked, 1);
    NSIndexSet *ads = [items indexesOfObjectsPassingTest:^BOOL(id obj, NSUInteger idx, BOOL *stop) {
        return txIsAd(obj, whenStored);
    }];
    if (ads.count == 0) return list;
    atomic_fetch_add(whenStored ? &txAdsLeftOut[kind] : &txAdsLeftOutOnRead, (long)ads.count);
    NSMutableArray *kept = [items mutableCopy];
    [kept removeObjectsAtIndexes:ads];
    return [items isKindOfClass:[NSMutableArray class]] ? kept : [kept copy];
}

static BOOL txDefinesMethod(Class cls, SEL sel) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    BOOL found = NO;
    for (unsigned int i = 0; i < count && !found; i++) found = method_getName(methods[i]) == sel;
    free(methods);
    return found;
}

static void txRecordAdHook(NSString *item, BOOL ok) {
    [(ok ? txAdHooked : txAdNotHooked) addObject:item];
    Class diagnostics = NSClassFromString(@"CTDiagnostics");
    SEL record = NSSelectorFromString(@"recordGroup:item:ok:");
    if (![diagnostics respondsToSelector:record]) return;
    ((void (*)(id, SEL, NSString *, NSString *, BOOL))objc_msgSend)(diagnostics, record, kTXAdGroup, item, ok);
}

// Wraps a list property (getter and setter) on a class that defines it itself, so a subclass
// that inherits it isn't filtered twice. Stored lists are filtered; reads are filtered too, in
// case TikTok ever fills the list without going through the setter.
static void txFilterAdsInList(NSString *className, NSString *getterName, TXAdList kind) {
    Class cls = NSClassFromString(className);
    if (!cls) return; // not in this TikTok version; nothing to do
    NSString *item = [NSString stringWithFormat:@"%@ %@", className, getterName];
    SEL getter = NSSelectorFromString(getterName);
    SEL setter = NSSelectorFromString([NSString stringWithFormat:@"set%@%@:",
                                       [getterName substringToIndex:1].uppercaseString,
                                       [getterName substringFromIndex:1]]);
    if (!txDefinesMethod(cls, getter) || !txDefinesMethod(cls, setter) ||
        strcmp(method_getTypeEncoding(class_getInstanceMethod(cls, getter)), "@16@0:8") != 0 ||
        strcmp(method_getTypeEncoding(class_getInstanceMethod(cls, setter)), "v24@0:8@16") != 0) {
        txRecordAdHook(item, NO);
        return;
    }
    if (!txOnce(cls, setter)) return;
    IMP *originalGetter = calloc(1, sizeof(IMP)); // live for the life of the app
    IMP *originalSetter = calloc(1, sizeof(IMP));
    BOOL ok = txHook(cls, setter, imp_implementationWithBlock(^(id self, id list) {
        ((void (*)(id, SEL, id))*originalSetter)(self, setter, txWithoutAds(list, kind, YES));
    }), originalSetter);
    ok = ok && txHook(cls, getter, imp_implementationWithBlock(^id(id self) {
        return txWithoutAds(((id (*)(id, SEL))*originalGetter)(self, getter), kind, NO);
    }), originalGetter);
    txRecordAdHook(item, ok);
}

// TikTok asks this before it puts an ad between a creator's videos.
static BOOL (*txOrigShouldAddAdInProfile)(id, SEL);
static BOOL txShouldAddAdInProfile(id self, SEL _cmd) {
    if (atomic_load(&txNoAds)) {
        atomic_fetch_add(&txProfileAdsTurnedDown, 1);
        return NO;
    }
    return txOrigShouldAddAdInProfile(self, _cmd);
}

// CleanTok's ad switch, by CleanTok's own key. Off while CleanTok's safe mode is on.
// Read straight from where CleanTok keeps it (the standard user defaults, else CleanTok's
// default value) rather than through +[CTPrefs boolForKey:], which caches what it reads: this
// can run before CleanTok has registered its defaults, and must not leave a wrong value cached.
static void txReadAdSwitch(void) {
    static NSString *key;
    if (!key) {
        __unsafe_unretained NSString *const *exported =
            (__unsafe_unretained NSString *const *)dlsym(RTLD_DEFAULT, "CTKeyNoAds");
        key = (exported && [*exported isKindOfClass:[NSString class]]) ? *exported : @"CleanTok.noAds";
    }
    Class prefs = NSClassFromString(@"CTPrefs");
    id value = [[NSUserDefaults standardUserDefaults] objectForKey:key];
    SEL defaultValues = NSSelectorFromString(@"defaultValues");
    if (![value isKindOfClass:[NSNumber class]] && [prefs respondsToSelector:defaultValues]) {
        id defaults = ((id (*)(id, SEL))objc_msgSend)(prefs, defaultValues);
        value = [defaults isKindOfClass:[NSDictionary class]] ? defaults[key] : nil;
    }
    BOOL on = prefs && [value isKindOfClass:[NSNumber class]] && [value boolValue];
    if (on && txSendBool(NSClassFromString(@"CTSafeMode"), NSSelectorFromString(@"isActive"))) on = NO;
    atomic_store(&txNoAds, on);
}

// Adds what this did to CleanTok's diagnostics report (Settings > Diagnostics > Copy report).
static id (*txOrigReportText)(id, SEL);
static id txReportText(id self, SEL _cmd) {
    id text = txOrigReportText(self, _cmd);
    if (![text isKindOfClass:[NSString class]]) return text;
    NSMutableString *s = [text mutableCopy];
    [s appendFormat:@"\n\n== %@ (TikTok X helper %@) ==\n", kTXAdGroup, kTXHelperVersion];
    [s appendFormat:@"Switch: %@\n", atomic_load(&txNoAds) ? @"on" : @"off (CleanTok's ad switch is off, or safe mode is on)"];
    [s appendFormat:@"Lists checked: %ld\n", atomic_load(&txListsChecked)];
    [s appendFormat:@"Ads left out: %ld from feeds, %ld fetched to slot in later, %ld meant to go between a creator's videos\n",
                    atomic_load(&txAdsLeftOut[TXAdListFeed]), atomic_load(&txAdsLeftOut[TXAdListLater]),
                    atomic_load(&txAdsLeftOut[TXAdListProfile])];
    [s appendFormat:@"Ads caught on reading a list: %ld\n", atomic_load(&txAdsLeftOutOnRead)];
    [s appendFormat:@"Ads between a creator's videos turned down: %ld\n", atomic_load(&txProfileAdsTurnedDown)];
    [s appendFormat:@"Hooked: %@\n", txAdHooked.count ? [txAdHooked componentsJoinedByString:@", "] : @"nothing"];
    if (txAdNotHooked.count) [s appendFormat:@"Not hooked: %@\n", [txAdNotHooked componentsJoinedByString:@", "]];
    return s;
}

static void txInstallAdFilter(void) {
    static BOOL installed;
    Class aweme = NSClassFromString(@"AWEAwemeModel");
    if (installed || !aweme) return;
    installed = YES;
    txAwemeClass = aweme;
    txSelIsAds = NSSelectorFromString(@"isAds");
    txSelIsSoftAds = NSSelectorFromString(@"isSoftAds");
    txSelIsAdsOrPseudoAds = NSSelectorFromString(@"isAdsOrPseudoAds");
    txAdHooked = [NSMutableArray array];
    txAdNotHooked = [NSMutableArray array];
    txReadAdSwitch();

    // Feeds. AWEAwemeResponseModel is the For You feed's download; TTKFeedBaseResponseModel is
    // the base of the other feed tabs (STEM, LIVE, series, topics, reposts and so on).
    for (NSString *cls in @[ @"AWEAwemeResponseModel", @"TTKFeedBaseResponseModel", @"TTKFeedDataResponseResult",
                             @"AWEFreshAwemeResponseModel", @"TikTokNearbyFeedResponseModel",
                             @"TTKLandscapeRecommendFeedResponseModel" ]) {
        txFilterAdsInList(cls, @"awemeList", TXAdListFeed);
    }
    // Ads TikTok fetches on its own to slot into the feed later ("candidate" ads).
    txFilterAdsInList(@"TTKCommerceCandidateResponseModel", @"awemeList", TXAdListLater);
    // Ads TikTok puts between a creator's videos when you watch them from their profile.
    txFilterAdsInList(@"TTKProfileAdResponseModel", @"awemes", TXAdListProfile);
    Class component = NSClassFromString(@"TTKFeedDetailCommerceComponent");
    SEL shouldAdd = NSSelectorFromString(@"shouldAddAdInProfile");
    if (component) {
        Method m = class_getInstanceMethod(component, shouldAdd);
        BOOL ok = m && strcmp(method_getTypeEncoding(m), "B16@0:8") == 0 &&
                  txHook(component, shouldAdd, (IMP)txShouldAddAdInProfile, (IMP *)&txOrigShouldAddAdInProfile);
        txRecordAdHook(@"TTKFeedDetailCommerceComponent shouldAddAdInProfile", ok);
    }

    Class diagnostics = NSClassFromString(@"CTDiagnostics");
    SEL report = NSSelectorFromString(@"reportText");
    if (diagnostics && class_getClassMethod(diagnostics, report)) {
        txHook(object_getClass(diagnostics), report, (IMP)txReportText, (IMP *)&txOrigReportText);
    }

    // Follow the switch: CleanTok announces every settings change, and safe mode can change
    // between launches.
    __unsafe_unretained NSString *const *changed =
        (__unsafe_unretained NSString *const *)dlsym(RTLD_DEFAULT, "CTPrefsChangedNotification");
    NSString *changedName = (changed && [*changed isKindOfClass:[NSString class]]) ? *changed : @"CleanTokPrefsChanged";
    for (NSString *name in @[ changedName, UIApplicationDidFinishLaunchingNotification,
                              UIApplicationDidBecomeActiveNotification ]) {
        [[NSNotificationCenter defaultCenter] addObserverForName:name
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
                                                          (void)note;
                                                          txReadAdSwitch();
                                                      }];
    }
}

static BOOL txInstall(void) {
    static BOOL installed;
    txInstallAdFilter();
    txInstallShownName();
    txInstallSupportRow();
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

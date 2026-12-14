#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <AudioToolbox/AudioToolbox.h>
#import <substrate.h>
#include <math.h>

#pragma clang diagnostic ignored "-Wunused-function"
#pragma clang diagnostic ignored "-Wunused-variable"
#pragma clang diagnostic ignored "-Wunused-but-set-variable"
#pragma clang diagnostic ignored "-Wunused-parameter"

// =====================================================================
// ============================= VISIÓN ================================
// =====================================================================

@interface VNTarget : NSObject
@property (nonatomic, assign) CGRect box;
@property (nonatomic, assign) CFTimeInterval seen;
@property (nonatomic, assign) BOOL live;
@end
@implementation VNTarget
@end

@interface VNVision : NSObject
@property (nonatomic, strong) NSMutableArray<VNTarget *> *targets;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, strong) dispatch_source_t timer;
@property (nonatomic, assign) BOOL busy;
@property (nonatomic, assign) BOOL frameOK;
@property (nonatomic, assign) BOOL anyPixel;
@property (nonatomic, assign) NSUInteger frames;
@property (nonatomic, assign) CFTimeInterval startedAt;
@property (nonatomic, assign) CGSize outSize;
+ (instancetype)shared;
- (BOOL)running;
- (void)start;
- (void)stop;
- (NSArray<VNTarget *> *)snap;
@end

@implementation VNVision
+ (instancetype)shared {
    static VNVision *s; static dispatch_once_t o;
    dispatch_once(&o, ^{ s = [VNVision new]; });
    return s;
}
- (instancetype)init {
    self = [super init];
    if (self) {
        _targets = [NSMutableArray new];
        _queue = dispatch_queue_create("vn.vision", DISPATCH_QUEUE_SERIAL);
        _outSize = CGSizeMake(416, 234);
    }
    return self;
}
- (BOOL)running { return self.timer != nil; }
- (NSArray<VNTarget *> *)snap {
    @synchronized (self) { return self.targets.copy; }
}
- (void)publish:(NSArray<VNTarget *> *)fresh {
    CFTimeInterval now = CACurrentMediaTime();
    dispatch_async(dispatch_get_main_queue(), ^{
        @synchronized (self) {
            for (VNTarget *freshT in fresh) {
                VNTarget *best = nil; CGFloat bd = CGFLOAT_MAX;
                CGPoint c = CGPointMake(CGRectGetMidX(freshT.box), CGRectGetMidY(freshT.box));
                for (VNTarget *old in self.targets) {
                    CGPoint oc = CGPointMake(CGRectGetMidX(old.box), CGRectGetMidY(old.box));
                    CGFloat d = hypot(c.x - oc.x, c.y - oc.y);
                    if (d < bd && d < MAX(old.box.size.width, 70)) { best = old; bd = d; }
                }
                if (best) { best.box = freshT.box; best.seen = now; best.live = YES; }
                else { freshT.seen = now; [self.targets addObject:freshT]; }
            }
            NSIndexSet *dead = [self.targets indexesOfObjectsPassingTest:^BOOL(VNTarget *t, NSUInteger i, BOOL *stop) {
                return now - t.seen > 2.5;
            }];
            [self.targets removeObjectsAtIndexes:dead];
        }
        self.busy = NO;
    });
}
- (void)process:(CGImageRef)img {
    size_t w = CGImageGetWidth(img), h = CGImageGetHeight(img);
    if (w < 32 || h < 32) { dispatch_async(dispatch_get_main_queue(), ^{ self.busy = NO; }); return; }

    NSMutableData *buf = [NSMutableData dataWithLength:w * h * 4];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate((void *)buf.mutableBytes, w, h, 8, w * 4, cs,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) { dispatch_async(dispatch_get_main_queue(), ^{ self.busy = NO; }); return; }
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), img);
    CGContextRelease(ctx);

    const uint8_t *px = (const uint8_t *)buf.bytes;
    uint8_t *mask = (uint8_t *)calloc(w * h, 1);
    if (!mask) { dispatch_async(dispatch_get_main_queue(), ^{ self.busy = NO; }); return; }

    for (size_t y = (size_t)(h * 0.10); y < (size_t)(h * 0.78); y += 2) {
        for (size_t x = (size_t)(w * 0.06); x < (size_t)(w * 0.94); x += 2) {
            const uint8_t *p = px + (y * w + x) * 4;
            uint8_t r = p[0], g = p[1], b = p[2];
            if (r > 145 && r > g * 1.65 + 25 && r > b * 1.4 + 20 && g < 150) mask[y * w + x] = 1;
        }
    }

    NSMutableArray<VNTarget *> *found = [NSMutableArray new];
    int *stack = (int *)malloc(w * h * sizeof(int));
    for (size_t y = 0; y < h && stack; y += 2) {
        for (size_t x = 0; x < w; x += 2) {
            size_t seed = y * w + x;
            if (!mask[seed]) continue;
            mask[seed] = 0;
            int top = 0; stack[top++] = (int)seed;
            size_t minX = x, maxX = x, minY = y, maxY = y, cnt = 0;
            while (top > 0 && cnt < 6000) {
                int v = stack[--top];
                size_t pxx = (size_t)v % w, pyy = (size_t)v / w;
                minX = MIN(minX, pxx); maxX = MAX(maxX, pxx);
                minY = MIN(minY, pyy); maxY = MAX(maxY, pyy);
                cnt++;
                for (int dy = -2; dy <= 2; dy += 2) {
                    for (int dx = -2; dx <= 2; dx += 2) {
                        long nx = (long)pxx + dx, ny = (long)pyy + dy;
                        if (nx < 0 || ny < 0 || nx >= (long)w || ny >= (long)h) continue;
                        size_t ii = (size_t)ny * w + (size_t)nx;
                        if (mask[ii] && top < (int)(w * h)) { mask[ii] = 0; stack[top++] = (int)ii; }
                    }
                }
            }
            CGFloat bw = (CGFloat)(maxX - minX + 2), bh = (CGFloat)(maxY - minY + 2);
            if (cnt >= 3 && bw >= 2 && bh >= 2 && bw < w * 0.20 && bh < h * 0.13 && bw / bh > 0.25) {
                CGFloat fw = MAX(bw * 1.8, 15), fh = MAX(bh * 7.0, 38);
                VNTarget *t = [VNTarget new];
                t.box = CGRectMake(minX + bw / 2 - fw / 2, maxY + bh - fh, fw, fh);
                t.live = YES;
                [found addObject:t];
            }
        }
    }
    free(stack);
    free(mask);

    BOOL any = found.count > 0;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.anyPixel = self.anyPixel || any;
        self.frames++;
    });
    [self publish:found];
}

- (UIView *)gameView {
    UIApplication *app = UIApplication.sharedApplication;
    if (app.applicationState != UIApplicationStateActive) return nil;
    for (UIWindow *w in app.windows) {
        if (w.hidden || w.alpha < 0.01) continue;
        if (w.windowLevel != UIWindowLevelNormal) continue;
        if (w.bounds.size.width < 300) continue;
        if (@available(iOS 13.0, *)) {
            if (w.windowScene && w.windowScene.activationState != UISceneActivationStateForegroundActive) continue;
        }
        return w.rootViewController.view;
    }
    return nil;
}

- (void)capture:(UIView *)src {
    if (self.busy || !src || !src.window || src.bounds.size.width < 100) return;
    if (CACurrentMediaTime() - self.startedAt < 2.0) return;

    self.busy = YES;
    @try {
        CGFloat sc = self.outSize.width / src.bounds.size.width;
        CGSize size = CGSizeMake(floor(src.bounds.size.width * sc), floor(src.bounds.size.height * sc));
        if (size.width < 32 || size.height < 32) { self.busy = NO; return; }

        UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat];
        f.scale = 1; f.opaque = YES;
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:size format:f];
        UIImage *snap = [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
            [src drawViewHierarchyInRect:(CGRect){CGPointZero, size} afterScreenUpdates:NO];
        }];
        if (!snap.CGImage) { self.busy = NO; self.frameOK = NO; return; }
        self.frameOK = YES;

        CGImageRef copy = CGImageCreateCopy(snap.CGImage);
        if (!copy) { self.busy = NO; return; }
        dispatch_async(self.queue, ^{
            @autoreleasepool {
                [self process:copy];
                CGImageRelease(copy);
            }
        });
    } @catch (NSException *e) {
        self.busy = NO;
    }
}

- (void)start {
    if (self.timer) return;
    self.startedAt = CACurrentMediaTime();
    self.timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(self.timer, DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC, 35 * NSEC_PER_MSEC);
    __weak VNVision *weak = self;
    dispatch_source_set_event_handler(self.timer, ^{
        VNVision *s = weak; if (!s) return;
        UIView *v = [s gameView];
        if (v) [s capture:v];
    });
    dispatch_resume(self.timer);
}
- (void)stop {
    if (!self.timer) return;
    dispatch_source_cancel(self.timer);
    self.timer = nil;
    self.busy = NO;
    @synchronized (self) { [self.targets removeAllObjects]; }
}
@end

// =====================================================================
// ============================= OVERLAY ===============================
// =====================================================================

@interface VNOverlay : UIView
@property (nonatomic, assign) BOOL showCross;
@end
@implementation VNOverlay
- (void)drawRect:(CGRect)rect {
    CGPoint ch = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    if (self.showCross) {
        [[UIColor colorWithRed:0.25 green:1 blue:0.65 alpha:0.9] setStroke];
        UIBezierPath *p = [UIBezierPath bezierPath]; p.lineWidth = 1.5;
        CGFloat gap = 4, len = 10;
        [p moveToPoint:CGPointMake(ch.x - gap - len, ch.y)]; [p addLineToPoint:CGPointMake(ch.x - gap, ch.y)];
        [p moveToPoint:CGPointMake(ch.x + gap, ch.y)]; [p addLineToPoint:CGPointMake(ch.x + gap + len, ch.y)];
        [p moveToPoint:CGPointMake(ch.x, ch.y - gap - len)]; [p addLineToPoint:CGPointMake(ch.x, ch.y - gap)];
        [p moveToPoint:CGPointMake(ch.x, ch.y + gap)]; [p addLineToPoint:CGPointMake(ch.x, ch.y + gap + len)];
        [p stroke];
    }
    for (VNTarget *t in VNVision.shared.snap) {
        UIColor *col = t.live ? UIColor.redColor : UIColor.orangeColor;
        [col setStroke];
        UIBezierPath *b = [UIBezierPath bezierPathWithRect:t.box];
        b.lineWidth = t.live ? 1.7 : 1.0;
        if (!t.live) {
            CGFloat dash[2] = {4, 4};
            [b setLineDash:dash count:2 phase:0];
        }
        [b stroke];
        CGPoint head = CGPointMake(CGRectGetMidX(t.box), CGRectGetMinY(t.box));
        [[col colorWithAlphaComponent:0.5] setStroke];
        UIBezierPath *ln = [UIBezierPath bezierPath];
        [ln moveToPoint:ch]; [ln addLineToPoint:head]; ln.lineWidth = 0.7; [ln stroke];
    }
}
@end

// =====================================================================
// ============================== ESTADO ===============================
// =====================================================================

static BOOL gAim = NO, gSend = NO, gTake = NO, gBox = NO, gRapid = NO;
static CGFloat gSmooth = 0.35;
static BOOL gTouchSeen = NO;

static BOOL okAim = NO;
static BOOL okFire = NO;

static UIWindow *menuWin, *overWin;
static UIView *panel;
static VNOverlay *overlay;
static UILabel *stLbl, *infoLbl, *smoothLbl;
static UIView *page[3];
static UIButton *tabBtn[3];
static NSTimeInterval flashUntil = 0;
static int gTab = 0, gTick = 0;

static void flash(NSString *s, BOOL good) {
    if (!stLbl) return;
    stLbl.text = s;
    stLbl.textColor = good ? UIColor.greenColor : UIColor.redColor;
    flashUntil = CACurrentMediaTime() + 2.5;
}

static void select_tab(int t) {
    gTab = t;
    for (int i = 0; i < 3; i++) {
        page[i].hidden = (i != t);
        tabBtn[i].backgroundColor = (i == t) ? UIColor.greenColor : [UIColor colorWithWhite:0.18 alpha:1];
        [tabBtn[i] setTitleColor:(i == t) ? UIColor.blackColor : UIColor.whiteColor forState:UIControlStateNormal];
    }
}

static UIButton *mkToggle(CGRect f, NSString *title, BOOL *flag, BOOL *ok, NSString *fail) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = f;
    b.titleLabel.font = [UIFont boldSystemFontOfSize:10];
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    [b setTitle:title forState:UIControlStateNormal];
    b.backgroundColor = [UIColor colorWithWhite:0.17 alpha:1];
    b.layer.cornerRadius = 6;
    b.layer.borderWidth = 1;
    b.layer.borderColor = [UIColor colorWithWhite:0.3 alpha:1].CGColor;
    [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    [b addAction:[UIAction actionWithHandler:^(UIAction *a) {
        if (!*ok) { flash(fail, NO); return; }
        *flag = !*flag;
        b.backgroundColor = *flag ? UIColor.greenColor : [UIColor colorWithWhite:0.17 alpha:1];
        [b setTitleColor:*flag ? UIColor.blackColor : UIColor.whiteColor forState:UIControlStateNormal];
        flash([NSString stringWithFormat:@"%@: %@", title, *flag ? @"ON" : @"OFF"], YES);
    }] forControlEvents:UIControlEventTouchUpInside];
    return b;
}

static void collapse(BOOL c) {
    CGRect f = menuWin.frame;
    f.size.height = c ? 32 : 330;
    menuWin.frame = f;
    panel.frame = menuWin.bounds;
    for (UIView *v in panel.subviews) {
        if (v.tag == 99) continue;
        v.hidden = c;
    }
    if (!c) for (int i = 0; i < 3; i++) page[i].hidden = (i != gTab);
}

static NSString *info_text(void) {
    return [NSString stringWithFormat:
            @"VISION: %@\n"
            @"ENGINE: %@\n"
            @"FRAMES: %lu\n"
            @"TARGETS: %lu\n"
            @"TOUCH HOOK: %@\n"
            @"\n"
            @"AIM: %@\n"
            @"FIRE: %@\n"
            @"SMOOTH: %.2f",
            okAim ? @"OK" : @"FAIL",
            VNVision.shared.running ? @"RUNNING" : @"STOPPED",
            (unsigned long)VNVision.shared.frames,
            (unsigned long)VNVision.shared.snap.count,
            gTouchSeen ? @"OK" : @"IDLE",
            okAim ? @"OK" : @"FAIL",
            okFire ? @"OK" : @"WAIT",
            gSmooth];
}

static void tick(void) {
    gTick++;

    BOOL want = gAim || gSend || gTake || gBox;
    if (want && !VNVision.shared.running) [VNVision.shared start];
    if (!want && VNVision.shared.running) [VNVision.shared stop];

    if ((gTick % 30) == 0) {
        VNVision *v = VNVision.shared;
        okAim = v.frameOK && v.frames > 0;
        okFire = okAim && gTouchSeen;
    }
    if (CACurrentMediaTime() > flashUntil && stLbl) {
        stLbl.textColor = UIColor.lightGrayColor;
        stLbl.text = want
            ? (okAim ? [NSString stringWithFormat:@"VISION OK - %lu TARGETS", (unsigned long)VNVision.shared.snap.count]
                     : @"VISION STARTING...")
            : @"IDLE - TODO APAGADO";
    }
    if (infoLbl && gTab == 2 && (gTick % 10) == 0) infoLbl.text = info_text();
    if (smoothLbl && (gTick % 10) == 0)
        smoothLbl.text = [NSString stringWithFormat:@"SMOOTH: %.2f", gSmooth];

    if (overlay) {
        overlay.showCross = gBox;
        overWin.hidden = !gBox;
        if (gBox) [overlay setNeedsDisplay];
    }
}

// =====================================================================
// ============================== HOOKS ================================
// =====================================================================

static NSMutableDictionary *gStarts, *gPrev;
static BOOL gReplaying;

static CGFloat vnclamp(CGFloat v, CGFloat lo, CGFloat hi) { return MIN(MAX(v, lo), hi); }

static VNTarget *nearest(CGPoint from, CGFloat radius) {
    VNTarget *best = nil; CGFloat bd = radius;
    for (VNTarget *t in VNVision.shared.snap) {
        CGPoint head = CGPointMake(CGRectGetMidX(t.box), CGRectGetMinY(t.box) + t.box.size.height * 0.16);
        CGFloat d = hypot(head.x - from.x, head.y - from.y);
        if (d < bd) { bd = d; best = t; }
    }
    return best;
}

%hook UITouch
- (CGPoint)locationInView:(UIView *)view {
    CGPoint pt = %orig;
    if (!gAim && !gSend && !gTake) return pt;
    if (!view || view.bounds.size.width < 100) return pt;

    UIWindow *win = view.window;
    if (win && (win == menuWin || win == overWin)) return pt;

    @try {
        NSValue *key = [NSValue valueWithNonretainedObject:self];
        if (!gStarts) { gStarts = [NSMutableDictionary new]; gPrev = [NSMutableDictionary new]; }

        if (self.phase == UITouchPhaseBegan) {
            gTouchSeen = YES;
            gStarts[key] = @(self.timestamp);
            gPrev[key] = [NSValue valueWithCGPoint:pt];
            return pt;
        }
        if (self.phase == UITouchPhaseEnded || self.phase == UITouchPhaseCancelled) {
            [gStarts removeObjectForKey:key];
            [gPrev removeObjectForKey:key];
            return pt;
        }

        NSArray *snap = VNVision.shared.snap;
        if (snap.count == 0) return pt;

        NSValue *pv = gPrev[key];
        CGPoint prev = pv ? pv.CGPointValue : pt;
        CGFloat dx = pt.x - prev.x, dy = pt.y - prev.y;
        CGPoint ch = CGPointMake(CGRectGetMidX(view.bounds), CGRectGetMidY(view.bounds));

        CGFloat radius = gTake ? 120 : (gSend ? 220 : 180);
        CGFloat strength = gTake ? 0.85 : (gSend ? 0.95 : vnclamp(gSmooth, 0.08, 1));

        if (hypot(dx, dy) > 0.05) {
            VNTarget *t = nearest(ch, radius);
            if (t) {
                CGPoint head = CGPointMake(CGRectGetMidX(t.box), CGRectGetMinY(t.box) + t.box.size.height * 0.16);
                dx += (ch.x - head.x) * strength;
                dy += (ch.y - head.y) * strength;
            }
        }
        pt = CGPointMake(prev.x + dx, prev.y + dy);
        gPrev[key] = [NSValue valueWithCGPoint:pt];
    } @catch (NSException *e) {
    }
    return pt;
}
%end

%hook UIApplication
- (void)sendEvent:(UIEvent *)event {
    BOOL rapid = gRapid && (gSend || gAim);
    if (gReplaying || !rapid || event.type != UIEventTypeTouches) { %orig; return; }

    NSMutableArray<UITouch *> *ending = [NSMutableArray new];
    for (UITouch *t in event.allTouches) {
        if (t.phase == UITouchPhaseEnded) [ending addObject:t];
    }
    %orig;
    if (!ending.count) return;

    dispatch_async(dispatch_get_main_queue(), ^{
        gReplaying = YES;
        @try {
            for (UITouch *t in ending) {
                for (int i = 0; i < 5; i++) {
                    [t setValue:@(UITouchPhaseBegan) forKey:@"phase"];
                    [t setValue:@(CACurrentMediaTime()) forKey:@"timestamp"];
                    [self sendEvent:event];
                    [t setValue:@(UITouchPhaseEnded) forKey:@"phase"];
                    [t setValue:@(CACurrentMediaTime()) forKey:@"timestamp"];
                    [self sendEvent:event];
                }
            }
        } @catch (NSException *e) {
        } @finally { gReplaying = NO; }
    });
}
%end

// =====================================================================
// =============================== UI ==================================
// =====================================================================

@interface VNDrag : NSObject @end
@implementation VNDrag
- (void)pan:(UIPanGestureRecognizer *)g {
    UIView *w = g.view.window; if (!w) return;
    CGPoint t = [g translationInView:w.superview];
    w.center = CGPointMake(w.center.x + t.x, w.center.y + t.y);
    [g setTranslation:CGPointZero inView:w.superview];
}
@end
static VNDrag *gDrag;

static UIWindow *mkWindow(UIWindowScene *sc, CGRect f, UIWindowLevel lvl) {
    UIWindow *w = [[UIWindow alloc] initWithWindowScene:sc];
    w.frame = f; w.windowLevel = lvl; w.backgroundColor = UIColor.clearColor;
    w.rootViewController = [UIViewController new];
    w.rootViewController.view.backgroundColor = UIColor.clearColor;
    w.hidden = NO;
    return w;
}

static void build(UIWindowScene *sc) {
    overlay = [[VNOverlay alloc] initWithFrame:UIScreen.mainScreen.bounds];
    overlay.backgroundColor = UIColor.clearColor;
    overlay.opaque = NO;
    overlay.userInteractionEnabled = NO;
    overlay.contentMode = UIViewContentModeRedraw;
    overWin = mkWindow(sc, UIScreen.mainScreen.bounds, UIWindowLevelAlert);
    overWin.userInteractionEnabled = NO;
    [overWin.rootViewController.view addSubview:overlay];
    overWin.hidden = YES;

    menuWin = mkWindow(sc, CGRectMake(14, 80, 280, 330), UIWindowLevelAlert + 2);
    panel = [[UIView alloc] initWithFrame:menuWin.bounds];
    panel.backgroundColor = [UIColor colorWithWhite:0.07 alpha:0.94];
    panel.layer.cornerRadius = 12;
    panel.layer.borderWidth = 1;
    panel.layer.borderColor = [UIColor colorWithWhite:0.25 alpha:1].CGColor;
    panel.clipsToBounds = YES;
    [menuWin.rootViewController.view addSubview:panel];

    UIView *head = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 280, 32)];
    head.backgroundColor = [UIColor colorWithWhite:0.13 alpha:1];
    head.tag = 99;
    [panel addSubview:head];
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(10, 0, 200, 32)];
    title.text = @"VENICE  //  VISION";
    title.font = [UIFont boldSystemFontOfSize:12];
    title.textColor = UIColor.greenColor;
    [head addSubview:title];
    UIButton *min = [UIButton buttonWithType:UIButtonTypeSystem];
    min.frame = CGRectMake(240, 2, 32, 28);
    [min setTitle:@"_" forState:UIControlStateNormal];
    [min setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    [min addAction:[UIAction actionWithHandler:^(UIAction *a){ collapse(menuWin.frame.size.height > 40); }]
        forControlEvents:UIControlEventTouchUpInside];
    [head addSubview:min];
    gDrag = [VNDrag new];
    [head addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:gDrag action:@selector(pan:)]];

    NSArray *tabs = @[@"AIMBOT", @"AIMKILL", @"INFO"];
    for (int i = 0; i < 3; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.frame = CGRectMake(8 + i * 90, 36, 84, 26);
        [b setTitle:tabs[i] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont boldSystemFontOfSize:10];
        b.layer.cornerRadius = 6;
        b.backgroundColor = [UIColor colorWithWhite:0.18 alpha:1];
        [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        [b addAction:[UIAction actionWithHandler:^(UIAction *a){ select_tab(i); }]
            forControlEvents:UIControlEventTouchUpInside];
        [panel addSubview:b];
        tabBtn[i] = b;
    }

    CGRect cf = CGRectMake(8, 68, 264, 216);

    page[0] = [[UIView alloc] initWithFrame:cf];
    [panel addSubview:page[0]];
    [page[0] addSubview:mkToggle(CGRectMake(0, 0, 128, 28), @"AIMBOT", &gAim, &okAim, @"AIMBOT: FAILED TO INJECT")];
    [page[0] addSubview:mkToggle(CGRectMake(136, 0, 128, 28), @"TARGET BOX", &gBox, &okAim, @"BOX: FAILED TO INJECT")];
    smoothLbl = [[UILabel alloc] initWithFrame:CGRectMake(0, 36, 264, 16)];
    smoothLbl.font = [UIFont monospacedSystemFontOfSize:10 weight:UIFontWeightRegular];
    smoothLbl.textColor = UIColor.lightGrayColor;
    smoothLbl.text = @"SMOOTH: 0.35";
    [page[0] addSubview:smoothLbl];
    UISlider *sl = [[UISlider alloc] initWithFrame:CGRectMake(0, 54, 264, 24)];
    sl.minimumValue = 0.08f; sl.maximumValue = 1.0f; sl.value = (float)gSmooth;
    sl.minimumTrackTintColor = UIColor.greenColor;
    [sl addAction:[UIAction actionWithHandler:^(UIAction *a) {
        gSmooth = ((UISlider *)a.sender).value;
    }] forControlEvents:UIControlEventValueChanged];
    [page[0] addSubview:sl];
    UILabel *n0 = [[UILabel alloc] initWithFrame:CGRectMake(0, 86, 264, 90)];
    n0.numberOfLines = 0; n0.font = [UIFont systemFontOfSize:9];
    n0.textColor = [UIColor colorWithWhite:0.6 alpha:1];
    n0.text = @"Corrige el arrastre de cámara hacia el enemigo más cercano a la mira (radio 180 pt).\n\nBajo = suave y natural. Alto = casi lock. TARGET BOX dibuja cajas y la cruz.";
    [page[0] addSubview:n0];

    page[1] = [[UIView alloc] initWithFrame:cf];
    [panel addSubview:page[1]];
    [page[1] addSubview:mkToggle(CGRectMake(0, 0, 128, 28), @"AIMKILL SEND", &gSend, &okFire, @"SEND: FAILED TO INJECT")];
    [page[1] addSubview:mkToggle(CGRectMake(136, 0, 128, 28), @"AIMKILL TAKE", &gTake, &okFire, @"TAKE: FAILED TO INJECT")];
    [page[1] addSubview:mkToggle(CGRectMake(0, 34, 264, 28), @"RAPID FIRE", &gRapid, &okFire, @"RAPID: FAILED TO INJECT")];
    UILabel *n1 = [[UILabel alloc] initWithFrame:CGRectMake(0, 70, 264, 120)];
    n1.numberOfLines = 0; n1.font = [UIFont systemFontOfSize:9];
    n1.textColor = [UIColor colorWithWhite:0.6 alpha:1];
    n1.text = @"SEND - agresivo: lock al 0.95, radio 220, y RAPID FIRE repite el toque 5 veces al soltar.\n\nTAKE - preciso: lock al 0.85, radio 120, un disparo por arrastre sin repetición.\n\nRAPID FIRE también funciona con AIMBOT.";
    [page[1] addSubview:n1];

    page[2] = [[UIView alloc] initWithFrame:cf];
    [panel addSubview:page[2]];
    infoLbl = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 264, 200)];
    infoLbl.numberOfLines = 0;
    infoLbl.font = [UIFont monospacedSystemFontOfSize:9 weight:UIFontWeightRegular];
    infoLbl.textColor = UIColor.whiteColor;
    [page[2] addSubview:infoLbl];

    stLbl = [[UILabel alloc] initWithFrame:CGRectMake(8, 292, 264, 30)];
    stLbl.numberOfLines = 2;
    stLbl.font = [UIFont monospacedSystemFontOfSize:8 weight:UIFontWeightRegular];
    stLbl.textColor = UIColor.lightGrayColor;
    stLbl.text = @"IDLE - TODO APAGADO";
    [panel addSubview:stLbl];

    select_tab(0);
}

static void try_build(int attempt) {
    if (menuWin) return;
    UIWindowScene *sc = nil;
    if (@available(iOS 13.0, *)) {
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if (![s isKindOfClass:UIWindowScene.class]) continue;
            if (s.activationState != UISceneActivationStateForegroundActive) continue;
            sc = (UIWindowScene *)s;
            break;
        }
    }
    if (sc) {
        build(sc);
        [NSTimer scheduledTimerWithTimeInterval:1.0 / 60 repeats:YES block:^(NSTimer *t){ tick(); }];
        return;
    }
    if (attempt < 10) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            try_build(attempt + 1);
        });
    }
}

__attribute__((constructor)) static void vn_init(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 14 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        NSString *bid = NSBundle.mainBundle.bundleIdentifier;
        if (![bid isEqualToString:@"com.dts.freefireth"] && ![bid isEqualToString:@"com.dts.freefiremax"]) return;
        try_build(0);
    });
}

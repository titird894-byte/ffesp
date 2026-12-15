#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <mach/mach.h>
#import <dlfcn.h>
#include <math.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

typedef struct { float x, y, z; } V3;

static inline BOOL ok_ptr(void *p) {
    uintptr_t v = (uintptr_t)p;
    return v > 0x100000000ULL && v < 0x400000000ULL;
}
static inline BOOL rmem(uint64_t a, void *b, size_t n) {
    vm_size_t o = 0;
    return vm_read_overwrite(mach_task_self(), (vm_address_t)a, (vm_size_t)n, (vm_address_t)b, &o) == KERN_SUCCESS && o == n;
}
static inline BOOL wmem(uint64_t a, const void *b, size_t n) {
    return vm_write(mach_task_self(), (vm_address_t)a, (vm_offset_t)b, (mach_msg_type_number_t)n) == KERN_SUCCESS;
}
static inline float  rd_f(uint64_t a) { float v = 0;    rmem(a, &v, 4); return v; }
static inline int    rd_i(uint64_t a) { int v = 0;      rmem(a, &v, 4); return v; }
static inline void  *rd_p(uint64_t a) { void *v = NULL; rmem(a, &v, 8); return v; }
static inline size_t rd_z(uint64_t a) { size_t v = 0;   rmem(a, &v, 8); return v; }

typedef void** (*t_gasm)(void*, size_t*);
typedef void*  (*t_gimg)(void*);
typedef void*  (*t_gcls)(void*, const char*, const char*);
typedef void*  (*t_gmfld)(void*, const char*);
typedef size_t (*t_foff)(void*);
typedef void*  (*t_gmeth)(void*, const char*, int);

static t_gasm F1; static t_gimg F2; static t_gcls F3;
static t_gmfld F4; static t_foff F5; static t_gmeth F6;

static void *kPlayer, *kMgr, *kFacade, *kCam, *kCmp, *kTr;
static size_t o_hp, o_team, o_avatar, o_local, o_pm;
static void *(*f_getTransform)(void*);
static V3 (*f_getPos)(void*);
static V3 (*f_w2s)(void*, V3);
static void *(*f_mainCam)(void);
static void (*f_setAim)(void*, V3);
static void *m_fire;
static BOOL rdy = NO, gEsp = NO, gAim = NO, g360 = NO, busy = NO;
static double lastFire = 0;
static NSString *gStatus = @"...";
static NSMutableDictionary *gViews;
static UIWindow *espWin, *menuWin;
static UILabel *stLbl;

static const char *N_PLAYER[]  = {"Player", NULL};
static const char *N_MGR[]     = {"PlayerManager", NULL};
static const char *N_FACADE[]  = {"GameFacade", NULL};
static const char *N_CAM[]     = {"Camera", NULL};
static const char *N_CMP[]     = {"Component", NULL};
static const char *N_TR[]      = {"Transform", NULL};
static const char *N_HP[]      = {"m_Health", "Health", "health", NULL};
static const char *N_TEAM[]    = {"m_Team", "Team", "team", NULL};
static const char *N_AVATAR[]  = {"m_Avatar", "Avatar", "avatar", NULL};
static const char *N_LOCAL[]   = {"LocalPlayer", "localPlayer", "m_LocalPlayer", NULL};
static const char *N_PM[]      = {"PlayerManager", "m_PlayerManager", NULL};

static void *find_class(const char **names) {
    size_t n = 0;
    void **a = F1(NULL, &n);
    if (!a) return NULL;
    for (size_t i = 0; i < n; i++) {
        void *img = F2(a[i]);
        if (!img) continue;
        for (int j = 0; names[j]; j++) {
            void *k = F3(img, "", names[j]);
            if (k) return k;
        }
    }
    return NULL;
}
static size_t foff(void *k, const char **names) {
    if (!k) return 0;
    for (int i = 0; names[i]; i++) {
        void *f = F4(k, names[i]);
        if (f) return F5(f);
    }
    return 0;
}
static void *mptr(void *k, const char *n, int c) {
    if (!k) return NULL;
    void *m = F6(k, n, c);
    return m ? *(void**)m : NULL;
}

static void resolve(void) {
    F1 = (t_gasm)dlsym(RTLD_DEFAULT, "il2cpp_domain_get_assemblies");
    F2 = (t_gimg)dlsym(RTLD_DEFAULT, "il2cpp_assembly_get_image");
    F3 = (t_gcls)dlsym(RTLD_DEFAULT, "il2cpp_class_from_name");
    F4 = (t_gmfld)dlsym(RTLD_DEFAULT, "il2cpp_class_get_field_from_name");
    F5 = (t_foff)dlsym(RTLD_DEFAULT, "il2cpp_field_get_offset");
    F6 = (t_gmeth)dlsym(RTLD_DEFAULT, "il2cpp_class_get_method_from_name");
    if (!F1 || !F3) return;

    kPlayer = find_class(N_PLAYER);
    kMgr    = find_class(N_MGR);
    kFacade = find_class(N_FACADE);
    kCam    = find_class(N_CAM);
    kCmp    = find_class(N_CMP);
    kTr     = find_class(N_TR);

    o_hp     = foff(kPlayer, N_HP);
    o_team   = foff(kPlayer, N_TEAM);
    o_avatar = foff(kPlayer, N_AVATAR);
    o_local  = foff(kFacade, N_LOCAL);
    o_pm     = foff(kFacade, N_PM);

    f_getTransform = (void*(*)(void*))mptr(kCmp, "get_transform", 0);
    f_getPos       = (V3(*)(void*))mptr(kTr, "get_position", 0);
    f_w2s          = (V3(*)(void*,V3))mptr(kCam, "WorldToScreenPoint", 1);
    f_mainCam      = (void*(*)())mptr(kCam, "get_main", 0);
    f_setAim       = (void(*)(void*,V3))mptr(kPlayer, "SetAimRotation", 1);
    m_fire         = mptr(kPlayer, "StartFire", 0);
    if (!m_fire) m_fire = mptr(kPlayer, "Fire", 0);

    rdy = ok_ptr(kPlayer) && ok_ptr(kFacade) && o_local && ok_ptr(f_getTransform)
          && ok_ptr(f_getPos) && ok_ptr(f_setAim) && ok_ptr(f_mainCam);
    gStatus = [NSString stringWithFormat:@"P:%d C:%d HP:%d T:%d L:%d A:%d F:%d",
               ok_ptr(kPlayer), ok_ptr(kCam), (int)o_hp, (int)o_team, (int)o_local,
               ok_ptr(f_setAim), ok_ptr(m_fire)];
}

static void *av(void *p) {
    if (!o_avatar) return p;
    void *a = rd_p((uint64_t)p + o_avatar);
    return ok_ptr(a) ? a : p;
}
static BOOL pos_of(void *p, V3 *out) {
    if (!ok_ptr(p)) return NO;
    void *a = av(p);
    if (!ok_ptr(a) || !ok_ptr(f_getTransform) || !ok_ptr(f_getPos)) return NO;
    void *t = f_getTransform(a);
    if (!ok_ptr(t) && a != p) t = f_getTransform(p);
    if (!ok_ptr(t)) return NO;
    V3 v = f_getPos(t);
    if (v.x == 0 && v.y == 0 && v.z == 0) return NO;
    *out = v;
    return YES;
}
static float hp_of(void *p) {
    if (!o_hp) return 100;
    float h = rd_f((uint64_t)av(p) + o_hp);
    return (h > 0 && h <= 100) ? h : 0;
}
static void *local(void) {
    if (!ok_ptr(kFacade) || !o_local) return NULL;
    void *lp = rd_p((uint64_t)kFacade + o_local);
    return ok_ptr(lp) ? lp : NULL;
}

static int enemies(void *lp, void **out, int max) {
    if (!lp || !o_pm || !ok_ptr(kFacade)) return 0;
    void *mgr = rd_p((uint64_t)kFacade + o_pm);
    if (!ok_ptr(mgr)) return 0;
    void *list = rd_p((uint64_t)mgr + 0x10);
    size_t sz = rd_z((uint64_t)mgr + 0x18);
    if (!ok_ptr(list) || sz == 0 || sz > 120) return 0;
    int n = 0;
    int myT = o_team ? rd_i((uint64_t)lp + o_team) : -1;
    for (size_t i = 0; i < sz && n < max; i++) {
        void *p = rd_p((uint64_t)list + 0x20 + i * 8);
        if (!ok_ptr(p) || p == lp) continue;
        if (o_team && rd_i((uint64_t)p + o_team) == myT) continue;
        if (hp_of(p) <= 0) continue;
        out[n++] = p;
    }
    return n;
}

static V3 rot_to(V3 a, V3 b) {
    V3 r;
    float dx = b.x - a.x, dy = b.y - a.y, dz = b.z - a.z;
    r.x = -atan2f(dy, sqrtf(dx*dx + dz*dz)) * 180.f / M_PI;
    r.y =  atan2f(dx, dz) * 180.f / M_PI;
    r.z = 0;
    return r;
}

static void aimkill(void) {
    if (busy || !rdy) return;
    busy = YES;
    void *lp = local();
    V3 me;
    if (!lp || !pos_of(lp, &me)) { busy = NO; return; }

    void *e[40];
    int n = enemies(lp, e, 40);
    void *best = NULL;
    float bd = g360 ? 200.f : 80.f;
    for (int i = 0; i < n; i++) {
        V3 t;
        if (!pos_of(e[i], &t)) continue;
        float dx = t.x - me.x, dy = t.y - me.y, dz = t.z - me.z;
        float d = sqrtf(dx*dx + dy*dy + dz*dz);
        if (d < bd) { bd = d; best = e[i]; }
    }
    if (best) {
        V3 tp;
        if (pos_of(best, &tp)) {
            f_setAim(lp, rot_to(me, tp));
            double now = CACurrentMediaTime();
            if (m_fire && ok_ptr(m_fire) && now - lastFire > 0.12) {
                lastFire = now;
                ((void(*)(void*))m_fire)(lp);
            }
        }
    }
    busy = NO;
}

static void render(void) {
    void *lp = local();
    if (!lp || !ok_ptr(f_w2s)) return;
    void *cam = f_mainCam ? f_mainCam() : NULL;
    if (!ok_ptr(cam)) return;
    void *e[40];
    int n = enemies(lp, e, 40);
    NSMutableSet *used = [NSMutableSet new];
    for (int i = 0; i < n; i++) {
        V3 f, h;
        if (!pos_of(e[i], &f)) continue;
        h = f; h.y += 1.75f;
        V3 sf = f_w2s(cam, f);
        V3 sh = f_w2s(cam, h);
        if (sf.z < 0 || sh.z < 0) continue;
        float hh = fabsf(sf.y - sh.y);
        if (hh < 8 || hh > 900) continue;
        float ww = hh * 0.55f;
        NSNumber *key = [NSNumber numberWithUnsignedLongLong:(uintptr_t)e[i]];
        NSMutableDictionary *d = [gViews objectForKey:key];
        if (!d) {
            d = [NSMutableDictionary new];
            CAShapeLayer *b = [CAShapeLayer layer];
            b.strokeColor = UIColor.greenColor.CGColor;
            b.fillColor = UIColor.clearColor.CGColor;
            b.lineWidth = 1.5;
            [espWin.layer addSublayer:b];
            CALayer *hb = [CALayer layer];
            hb.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6].CGColor;
            [espWin.layer addSublayer:hb];
            CALayer *hf = [CALayer layer];
            [espWin.layer addSublayer:hf];
            [d setObject:b forKey:@"b"];
            [d setObject:hb forKey:@"hb"];
            [d setObject:hf forKey:@"hf"];
            [gViews setObject:d forKey:key];
        }
        CGRect r = CGRectMake(sh.x - ww/2, sh.y, ww, hh);
        CAShapeLayer *bl = [d objectForKey:@"b"];
        bl.path = [UIBezierPath bezierPathWithRect:r].CGPath;
        float hp = hp_of(e[i]);
        float bh = hh * (hp / 100.f);
        CALayer *hbg = [d objectForKey:@"hb"];
        hbg.frame = CGRectMake(r.origin.x - 5, r.origin.y, 3, hh);
        CALayer *hfl = [d objectForKey:@"hf"];
        hfl.frame = CGRectMake(r.origin.x - 5, r.origin.y + (hh - bh), 3, bh);
        hfl.backgroundColor = (hp > 50 ? UIColor.greenColor : hp > 25 ? UIColor.yellowColor : UIColor.redColor).CGColor;
        [used addObject:key];
    }
    NSArray *keys = [gViews allKeys];
    for (NSNumber *k in keys) {
        if ([used containsObject:k]) continue;
        NSDictionary *d = [gViews objectForKey:k];
        [[d objectForKey:@"b"] removeFromSuperlayer];
        [[d objectForKey:@"hb"] removeFromSuperlayer];
        [[d objectForKey:@"hf"] removeFromSuperlayer];
        [gViews removeObjectForKey:k];
    }
}

static void tick(void) {
    if (!rdy) return;
    stLbl.text = gStatus;
    if (gAim) aimkill();
    if (gEsp) render();
}

static void toggle(UIButton *b, BOOL *flag) {
    *flag = !*flag;
    b.backgroundColor = *flag ? UIColor.greenColor : UIColor.whiteColor;
}

__attribute__((constructor)) static void init(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        resolve();
        gViews = [NSMutableDictionary new];
        UIWindowScene *sc = nil;
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
            if ([s isKindOfClass:UIWindowScene.class]) { sc = (UIWindowScene*)s; break; }
        if (!sc) return;

        espWin = [[UIWindow alloc] initWithWindowScene:sc];
        espWin.windowLevel = UIWindowLevelAlert + 1;
        espWin.backgroundColor = UIColor.clearColor;
        espWin.rootViewController = [UIViewController new];
        espWin.userInteractionEnabled = NO;
        espWin.hidden = NO;

        menuWin = [[UIWindow alloc] initWithWindowScene:sc];
        menuWin.windowLevel = UIWindowLevelAlert + 2;
        menuWin.backgroundColor = UIColor.clearColor;
        menuWin.frame = CGRectMake(10, 100, 190, 150);
        UIViewController *vc = [UIViewController new];
        menuWin.rootViewController = vc;
        menuWin.hidden = NO;

        stLbl = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 190, 20)];
        stLbl.font = [UIFont monospacedSystemFontOfSize:8 weight:UIFontWeightRegular];
        stLbl.textColor = UIColor.yellowColor;
        stLbl.backgroundColor = [UIColor colorWithWhite:0 alpha:0.7];
        [vc.view addSubview:stLbl];

        NSArray *t = @[@"AIM", @"360", @"ESP"];
        for (int i = 0; i < 3; i++) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            b.frame = CGRectMake(0, 24 + i * 32, 90, 28);
            [b setTitle:[t objectAtIndex:i] forState:UIControlStateNormal];
            b.backgroundColor = UIColor.whiteColor;
            [vc.view addSubview:b];
        }
        UIButton *b0 = [[vc.view subviews] objectAtIndex:1];
        UIButton *b1 = [[vc.view subviews] objectAtIndex:2];
        UIButton *b2 = [[vc.view subviews] objectAtIndex:3];
        [b0 addAction:[UIAction actionWithHandler:^(UIAction *a){ toggle(b0, &gAim); }] forControlEvents:UIControlEventTouchUpInside];
        [b1 addAction:[UIAction actionWithHandler:^(UIAction *a){ toggle(b1, &g360); }] forControlEvents:UIControlEventTouchUpInside];
        [b2 addAction:[UIAction actionWithHandler:^(UIAction *a){ toggle(b2, &gEsp); }] forControlEvents:UIControlEventTouchUpInside];

        [NSTimer scheduledTimerWithTimeInterval:1.0/60 repeats:YES block:^(NSTimer *tm){ tick(); }];
    });
}

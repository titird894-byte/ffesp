#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <mach/mach.h>
#import <dlfcn.h>
#include <string.h>
#include <math.h>

typedef struct { float x, y, z; } V3;

static inline BOOL rmem(uint64_t a, void *b, size_t n) {
    mach_vm_size_t o = 0;
    return mach_vm_read_overwrite(mach_task_self(), a, n, (mach_vm_address_t)b, &o) == KERN_SUCCESS && o == n;
}
static inline BOOL wmem(uint64_t a, const void *b, size_t n) {
    return mach_vm_write(mach_task_self(), a, (vm_offset_t)b, n) == KERN_SUCCESS;
}
static inline float  rd_f(uint64_t a) { float v = 0;   rmem(a, &v, 4); return v; }
static inline int    rd_i(uint64_t a) { int v = 0;     rmem(a, &v, 4); return v; }
static inline void  *rd_p(uint64_t a) { void *v = NULL; rmem(a, &v, 8); return v; }
static inline size_t rd_z(uint64_t a) { size_t v = 0;  rmem(a, &v, 8); return v; }
static inline void   wr_v3(uint64_t a, V3 v) { wmem(a, &v, 12); }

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
static void (*f_getTransform)(void*);
static V3 (*f_getPos)(void*);
static V3 (*f_w2s)(void*, V3);
static void *(*f_mainCam)(void);
static void (*f_setAim)(void*, V3);
static void *m_fire;
static BOOL rdy = NO, gEsp = NO, gAim = NO, g360 = NO;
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

    f_getTransform = (void(*)(void*))mptr(kCmp, "get_transform", 0);
    f_getPos       = (V3(*)(void*))mptr(kTr, "get_position", 0);
    f_w2s          = (V3(*)(void*,V3))mptr(kCam, "WorldToScreenPoint", 1);
    f_mainCam      = (void*(*)())mptr(kCam, "get_main", 0);
    f_setAim       = (void(*)(void*,V3))mptr(kPlayer, "SetAimRotation", 1);
    m_fire         = mptr(kPlayer, "StartFire", 0);
    if (!m_fire) m_fire = mptr(kPlayer, "Fire", 0);

    rdy = kPlayer && kFacade && o_local && f_getTransform && f_getPos && f_w2s && f_mainCam;
    gStatus = [NSString stringWithFormat:@"P:%d M:%d C:%d HP:%d T:%d L:%d A:%d",
               !!kPlayer, !!kMgr, !!kCam, (int)o_hp, (int)o_team, (int)o_local, !!f_setAim];
}

static inline void *av(void *p) { return o_avatar ? rd_p((uint64_t)p + o_avatar) : p; }

static V3 pos_of(void *p) {
    V3 r = {0, 0, 0};
    void *a = av(p);
    if (!a) return r;
    void *t = f_getTransform(a);
    if (!t && a != p) t = f_getTransform(p);
    if (!t) return r;
    return f_getPos(t);
}
static float hp_of(void *p) {
    if (!o_hp) return 100;
    float h = rd_f((uint64_t)av(p) + o_hp);
    return (h > 0 && h <= 100) ? h : 0;
}
static void *local(void) { return o_local ? rd_p((uint64_t)kFacade + o_local) : NULL; }

static int enemies(void *lp, void **out, int max) {
    if (!lp || !o_pm) return 0;
    void *mgr = rd_p((uint64_t)kFacade + o_pm);
    if (!mgr) return 0;
    void *list = rd_p((uint64_t)mgr + 0x10);
    size_t sz = rd_z((uint64_t)mgr + 0x18);
    int n = 0;
    int myT = o_team ? rd_i((uint64_t)lp + o_team) : -1;
    if (list && sz > 0 && sz < 300) {
        for (size_t i = 0; i < sz && n < max; i++) {
            void *p = rd_p((uint64_t)list + 0x20 + i * 8);
            if (!p || p == lp) continue;
            if (o_team && rd_i((uint64_t)p + o_team) == myT) continue;
            if (hp_of(p) <= 0) continue;
            out[n++] = p;
        }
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

static void render(void) {
    void *lp = local();
    void *cam = f_mainCam ? f_mainCam() : NULL;
    if (!lp || !cam) return;
    void *e[64];
    int n = enemies(lp, e, 64);
    NSMutableSet *used = [NSMutableSet new];
    for (int i = 0; i < n; i++) {
        V3 f = pos_of(e[i]);
        if (f.x == 0 && f.y == 0) continue;
        V3 h = f; h.y += 1.75f;
        V3 sf = f_w2s(cam, f);
        V3 sh = f_w2s(cam, h);
        if (sf.z < 0 || sh.z < 0) continue;
        float hh = fabsf(sf.y - sh.y);
        if (hh < 8) continue;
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
        ((CAShapeLayer*)[d objectForKey:@"b"]).path = [UIBezierPath bezierPathWithRect:r].CGPath;
        float hp = hp_of(e[i]);
        float bh = hh * (hp / 100.f);
        ((CALayer*)[d objectForKey:@"hb"]).frame = CGRectMake(r.origin.x - 5, r.origin.y, 3, hh);
        CALayer *hf = [d objectForKey:@"hf"];
        hf.frame = CGRectMake(r.origin.x - 5, r.origin.y + (hh - bh), 3, bh);
        hf.backgroundColor = (hp > 50 ? UIColor.greenColor : hp > 25 ? UIColor.yellowColor : UIColor.redColor).CGColor;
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

static void aim(void) {
    void *lp = local();
    if (!lp || !f_setAim) return;
    V3 me = pos_of(lp);
    if (me.x == 0 && me.y == 0) return;
    void *e[64];
    int n = enemies(lp, e, 64);
    void *best = NULL;
    float bd = g360 ? 150.f : 60.f;
    for (int i = 0; i < n; i++) {
        V3 t = pos_of(e[i]);
        float dx = t.x - me.x, dy = t.y - me.y, dz = t.z - me.z;
        float d = sqrtf(dx*dx + dy*dy + dz*dz);
        if (d < bd) { bd = d; best = e[i]; }
    }
    if (!best) return;
    wr_v3((uint64_t)0, (V3){0,0,0});
    f_setAim(lp, rot_to(me, pos_of(best)));
    if (m_fire) ((void(*)(void*))m_fire)(lp);
}

static void tick(void) {
    if (!rdy) return;
    stLbl.text = gStatus;
    if (gEsp) render();
    if (gAim) aim();
}

static void toggle(UIButton *b, BOOL *flag) {
    *flag = !*flag;
    b.backgroundColor = *flag ? UIColor.greenColor : UIColor.whiteColor;
}

__attribute__((constructor)) static void init(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 9 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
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
        menuWin.frame = CGRectMake(10, 100, 190, 170);
        UIViewController *vc = [UIViewController new];
        menuWin.rootViewController = vc;
        menuWin.hidden = NO;

        stLbl = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 190, 20)];
        stLbl.font = [UIFont monospacedSystemFontOfSize:8 weight:UIFontWeightRegular];
        stLbl.textColor = UIColor.yellowColor;
        stLbl.backgroundColor = [UIColor colorWithWhite:0 alpha:0.7];
        [vc.view addSubview:stLbl];

        NSArray *t = @[@"ESP", @"AIM", @"360"];
        for (int i = 0; i < 3; i++) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            b.frame = CGRectMake(0, 24 + i * 32, 90, 28);
            [b setTitle:[t objectAtIndex:i] forState:UIControlStateNormal];
            b.backgroundColor = UIColor.whiteColor;
            [vc.view addSubview:b];
            if (i == 0) [b addTarget:vc action:@selector(x) forControlEvents:UIControlEventTouchUpInside];
        }
        UIButton *b0 = [[vc.view subviews] objectAtIndex:1];
        UIButton *b1 = [[vc.view subviews] objectAtIndex:2];
        UIButton *b2 = [[vc.view subviews] objectAtIndex:3];
        [b0 addAction:[UIAction actionWithHandler:^(UIAction *a){ toggle(b0, &gEsp); }] forControlEvents:UIControlEventTouchUpInside];
        [b1 addAction:[UIAction actionWithHandler:^(UIAction *a){ toggle(b1, &gAim); }] forControlEvents:UIControlEventTouchUpInside];
        [b2 addAction:[UIAction actionWithHandler:^(UIAction *a){ toggle(b2, &g360); }] forControlEvents:UIControlEventTouchUpInside];

        [NSTimer scheduledTimerWithTimeInterval:1.0/60 repeats:YES block:^(NSTimer *tm){ tick(); }];
    });
}

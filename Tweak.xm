#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <mach/mach.h>
#import <dlfcn.h>
#include <string.h>
#include <math.h>

typedef struct { float x, y, z; } V3;
typedef struct { void *klass, *monitor, *bounds; size_t len; void *vec[1]; } Arr;

static inline BOOL rmem(uint64_t a, void *b, size_t n) {
    mach_vm_size_t o = 0;
    return mach_vm_read_overwrite(mach_task_self(), a, n, (mach_vm_address_t)b, &o) == KERN_SUCCESS && o == n;
}
static inline BOOL wmem(uint64_t a, const void *b, size_t n) {
    return mach_vm_write(mach_task_self(), a, (vm_offset_t)b, n) == KERN_SUCCESS;
}
template<typename T> static inline T rd(uint64_t a) { T v{}; rmem(a, &v, sizeof(T)); return v; }
template<typename T> static inline void wr(uint64_t a, T v) { wmem(a, &v, sizeof(T)); }
static inline void *rdp(uint64_t a) { return rd<void*>(a); }

typedef void** (*t_gasm)(void*, size_t*);
typedef void*  (*t_gimg)(void*);
typedef void*  (*t_gcls)(void*, const char*, const char*);
typedef void*  (*t_gmfld)(void*, const char*);
typedef size_t (*t_foff)(void*);
typedef void*  (*t_gmeth)(void*, const char*, int);
typedef size_t (*t_ccount)(void*);
typedef void*  (*t_cat)(void*, size_t);
typedef const char* (*t_cname)(void*);
typedef void*  (*t_fields)(void*, void**);
typedef const char* (*t_fname)(void*);
typedef void*  (*t_methods)(void*, void**);
typedef const char* (*t_mname)(void*);

static t_gasm F1; static t_gimg F2; static t_gcls F3; static t_gmfld F4;
static t_foff F5; static t_gmeth F6; static t_ccount F7; static t_cat F8;
static t_cname F9; static t_fields F10; static t_fname F11; static t_methods F12; static t_mname F13;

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
    F7 = (t_ccount)dlsym(RTLD_DEFAULT, "il2cpp_image_get_class_count");
    F8 = (t_cat)dlsym(RTLD_DEFAULT, "il2cpp_image_get_class");
    F9 = (t_cname)dlsym(RTLD_DEFAULT, "il2cpp_class_get_name");
    F10 = (t_fields)dlsym(RTLD_DEFAULT, "il2cpp_class_get_fields");
    F11 = (t_fname)dlsym(RTLD_DEFAULT, "il2cpp_field_get_name");
    F12 = (t_methods)dlsym(RTLD_DEFAULT, "il2cpp_class_get_methods");
    F13 = (t_mname)dlsym(RTLD_DEFAULT, "il2cpp_method_get_name");
    if (!F1 || !F3) return;

    kPlayer = find_class((const char*[]){"Player", NULL});
    kMgr    = find_class((const char*[]){"PlayerManager", NULL});
    kFacade = find_class((const char*[]){"GameFacade", NULL});
    kCam    = find_class((const char*[]){"Camera", NULL});
    kCmp    = find_class((const char*[]){"Component", NULL});
    kTr     = find_class((const char*[]){"Transform", NULL});

    o_hp     = foff(kPlayer, (const char*[]){"m_Health", "Health", "health", NULL});
    o_team   = foff(kPlayer, (const char*[]){"m_Team", "Team", "team", NULL});
    o_avatar = foff(kPlayer, (const char*[]){"m_Avatar", "Avatar", "avatar", NULL});
    o_local  = foff(kFacade, (const char*[]){"LocalPlayer", "localPlayer", "m_LocalPlayer", NULL});
    o_pm     = foff(kFacade, (const char*[]){"PlayerManager", "m_PlayerManager", NULL});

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

static inline void *av(void *p) { return o_avatar ? rdp((uint64_t)p + o_avatar) : p; }
static V3 pos_of(void *p) {
    void *a = av(p);
    if (!a) return V3{};
    void *t = f_getTransform(a);
    if (!t && a != p) t = f_getTransform(p);
    return t ? f_getPos(t) : V3{};
}
static float hp_of(void *p) {
    if (!o_hp) return 100;
    float h = rd<float>((uint64_t)av(p) + o_hp);
    return (h > 0 && h <= 100) ? h : 0;
}
static void *local(void) { return o_local ? rdp((uint64_t)kFacade + o_local) : NULL; }

static int enemies(void *lp, void **out, int max) {
    if (!lp || !o_pm) return 0;
    void *mgr = rdp((uint64_t)kFacade + o_pm);
    if (!mgr) return 0;
    void *list = rdp((uint64_t)mgr + 0x10);
    size_t sz = rd<size_t>((uint64_t)mgr + 0x18);
    int n = 0;
    int myT = o_team ? rd<int>((uint64_t)lp + o_team) : -1;
    if (list && sz > 0 && sz < 300) {
        void **vec = (void**)((uint64_t)list + 0x20);
        for (size_t i = 0; i < sz && n < max; i++) {
            void *p = rdp((uint64_t)vec + i * 8);
            if (!p || p == lp) continue;
            if (o_team && rd<int>((uint64_t)p + o_team) == myT) continue;
            if (hp_of(p) <= 0) continue;
            out[n++] = p;
        }
    }
    return n;
}

static V3 rot_to(V3 a, V3 b) {
    float dx = b.x - a.x, dy = b.y - a.y, dz = b.z - a.z;
    return V3{ -atan2f(dy, sqrtf(dx*dx + dz*dz)) * 180.f / M_PI,
                atan2f(dx, dz) * 180.f / M_PI, 0 };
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
        V3 sf = f_w2s(cam, f), sh = f_w2s(cam, h);
        if (sf.z < 0 || sh.z < 0) continue;
        float hh = fabsf(sf.y - sh.y);
        if (hh < 8) continue;
        float ww = hh * 0.55f;
        NSNumber *key = @((uintptr_t)e[i]);
        NSMutableDictionary *d = gViews[key];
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
            d[@"b"] = b; d[@"hb"] = hb; d[@"hf"] = hf;
            gViews[key] = d;
        }
        CGRect r = CGRectMake(sh.x - ww/2, sh.y, ww, hh);
        ((CAShapeLayer*)d[@"b"]).path = [UIBezierPath bezierPathWithRect:r].CGPath;
        float hp = hp_of(e[i]);
        float bh = hh * (hp / 100.f);
        ((CALayer*)d[@"hb"]).frame = CGRectMake(r.origin.x - 5, r.origin.y, 3, hh);
        ((CALayer*)d[@"hf"]).frame = CGRectMake(r.origin.x - 5, r.origin.y + (hh - bh), 3, bh);
        ((CALayer*)d[@"hf"]).backgroundColor = (hp > 50 ? UIColor.greenColor : hp > 25 ? UIColor.yellowColor : UIColor.redColor).CGColor;
        [used addObject:key];
    }
    for (NSNumber *k in gViews.allKeys) {
        if ([used containsObject:k]) continue;
        NSDictionary *d = gViews[k];
        [d[@"b"] removeFromSuperlayer];
        [d[@"hb"] removeFromSuperlayer];
        [d[@"hf"] removeFromSuperlayer];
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
    void *best = NULL; float bd = g360 ? 150.f : 60.f;
    for (int i = 0; i < n; i++) {
        V3 t = pos_of(e[i]);
        float dx = t.x - me.x, dy = t.y - me.y, dz = t.z - me.z;
        float d = sqrtf(dx*dx + dy*dy + dz*dz);
        if (d < bd) { bd = d; best = e[i]; }
    }
    if (!best) return;
    f_setAim(lp, rot_to(me, pos_of(best)));
    if (m_fire) ((void(*)(void*))m_fire)(lp);
}

static void tick(void) {
    if (!rdy) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        stLbl.text = gStatus;
        if (gEsp) render();
        if (gAim) aim();
    });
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

        NSArray *t = @[@"ESP", @"AIM", @"360", @"DUMP"];
        for (int i = 0; i < 4; i++) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            b.frame = CGRectMake(0, 24 + i * 32, 90, 28);
            [b setTitle:t[i] forState:UIControlStateNormal];
            b.backgroundColor = UIColor.whiteColor;
            b.tag = i;
            [b addAction:[UIAction actionWithHandler:^(UIAction *a) {
                if (a.sender.tag == 0) { gEsp = !gEsp; a.sender.backgroundColor = gEsp ? UIColor.greenColor : UIColor.whiteColor; }
                if (a.sender.tag == 1) { gAim = !gAim; a.sender.backgroundColor = gAim ? UIColor.greenColor : UIColor.whiteColor; }
                if (a.sender.tag == 2) { g360 = !g360; a.sender.backgroundColor = g360 ? UIColor.greenColor : UIColor.whiteColor; }
            }] forControlEvents:UIControlEventTouchUpInside];
            [vc.view addSubview:b];
        }
        [NSTimer scheduledTimerWithTimeInterval:1.0/60 repeats:YES block:^(NSTimer *tm){ tick(); }];
    });
}

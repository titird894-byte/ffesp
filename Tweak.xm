#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <mach/mach.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach-o/nlist.h>
#import <dlfcn.h>
#import <sys/stat.h>
#import <sys/sysctl.h>
#import <sys/proc.h>
#import <unistd.h>
#import <fcntl.h>
#import <errno.h>
#import <stdio.h>
#import <string.h>
#include <math.h>

#pragma clang diagnostic ignored "-Wunused-function"
#pragma clang diagnostic ignored "-Wunused-variable"
#pragma clang diagnostic ignored "-Wunused-but-set-variable"

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif
#ifndef INDIRECT_SYMBOL_LOCAL
#define INDIRECT_SYMBOL_LOCAL 0x80000000
#endif
#ifndef INDIRECT_SYMBOL_ABS
#define INDIRECT_SYMBOL_ABS 0x40000000
#endif

typedef struct { float x, y, z; } V3;

// =====================================================================
// ============================ BYPASS =================================
// =====================================================================

static BOOL gBypass = NO;
static BOOL gDylibHidden = NO;
static uint32_t gHideIdx = UINT32_MAX;

static uint32_t (*o_image_count)(void);
static const char *(*o_image_name)(uint32_t);
static const struct mach_header *(*o_image_header)(uint32_t);
static int (*o_stat)(const char *, struct stat *);
static int (*o_lstat)(const char *, struct stat *);
static int (*o_fstatat)(int, const char *, struct stat *, int);
static int (*o_access)(const char *, int);
static int (*o_open)(const char *, int, ...);
static FILE *(*o_fopen)(const char *, const char *);
static char *(*o_getenv)(const char *);
static int (*o_sysctl)(int *, u_int, void *, size_t *, void *, size_t);

static const char *JB[] = {
    "/var/jb", "/Applications/Cydia.app", "/usr/sbin/sshd", "/etc/apt",
    "/private/var/lib/dpkg", "/var/lib/dpkg", "/usr/bin/ssh", "/bin/bash",
    "/usr/libexec/cydia", "/.installed_unc0ver", "/.installed_odyssey",
    "/.bootstrapped", "/usr/lib/substrate", "/usr/lib/libhooker.dylib",
    "/var/mobile/Library/Preferences/com.saurik.Cydia.plist", NULL
};

static BOOL pfx(const char *p, const char *q) {
    size_t n = strlen(q);
    if (strncmp(p, q, n)) return NO;
    return p[n] == 0 || p[n] == '/';
}

static BOOL is_jb(const char *p) {
    if (!p || !gBypass) return NO;
    for (int i = 0; JB[i]; i++) if (pfx(p, JB[i])) return YES;
    return NO;
}

static uint32_t h_image_count(void) {
    uint32_t n = o_image_count();
    if (gBypass && gHideIdx != UINT32_MAX && n > gHideIdx) n--;
    return n;
}

static const char *h_image_name(uint32_t i) {
    uint32_t n = o_image_count();
    if (gBypass && gHideIdx != UINT32_MAX) {
        if (i >= gHideIdx) i++;
        if (i >= n) return NULL;
    }
    return o_image_name(i);
}

static const struct mach_header *h_image_header(uint32_t i) {
    uint32_t n = o_image_count();
    if (gBypass && gHideIdx != UINT32_MAX) {
        if (i >= gHideIdx) i++;
        if (i >= n) return NULL;
    }
    return o_image_header(i);
}

static int h_stat(const char *p, struct stat *b) {
    if (is_jb(p)) { errno = ENOENT; return -1; }
    return o_stat(p, b);
}
static int h_lstat(const char *p, struct stat *b) {
    if (is_jb(p)) { errno = ENOENT; return -1; }
    return o_lstat(p, b);
}
static int h_fstatat(int d, const char *p, struct stat *b, int f) {
    if (d == AT_FDCWD && is_jb(p)) { errno = ENOENT; return -1; }
    return o_fstatat(d, p, b, f);
}
static int h_access(const char *p, int m) {
    if (is_jb(p)) { errno = ENOENT; return -1; }
    return o_access(p, m);
}
static int h_open(const char *p, int f, ...) {
    if (is_jb(p)) { errno = ENOENT; return -1; }
    return o_open(p, f);
}
static FILE *h_fopen(const char *p, const char *m) {
    if (is_jb(p)) { errno = ENOENT; return NULL; }
    return o_fopen(p, m);
}
static char *h_getenv(const char *n) {
    if (gBypass && n && !strcmp(n, "DYLD_INSERT_LIBRARIES")) return NULL;
    return o_getenv(n);
}
static int h_sysctl(int *name, u_int nl, void *oldp, size_t *oldlenp, void *newp, size_t newl) {
    int r = o_sysctl(name, nl, oldp, oldlenp, newp, newl);
    if (r == 0 && gBypass && oldp && nl == 4 &&
        name[0] == CTL_KERN && name[1] == KERN_PROC && name[2] == KERN_PROC_PID) {
        struct kinfo_proc *kp = (struct kinfo_proc *)oldp;
        kp->kp_proc.p_flag &= ~P_TRACED;
    }
    return r;
}

struct rbd { const char *n; void *r; void **o; };

static void do_rebind(struct rbd *r, int n) {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const struct mach_header_64 *mh = (const struct mach_header_64 *)_dyld_get_image_header(i);
        if (!mh || mh->magic != MH_MAGIC_64) continue;

        const struct symtab_command *st = NULL;
        const struct dysymtab_command *dt = NULL;
        const struct load_command *lc = (const struct load_command *)(mh + 1);

        for (uint32_t c = 0; c < mh->ncmds; c++) {
            if (lc->cmd == LC_SYMTAB) st = (const struct symtab_command *)lc;
            else if (lc->cmd == LC_DYSYMTAB) dt = (const struct dysymtab_command *)lc;
            lc = (const struct load_command *)((const char *)lc + lc->cmdsize);
        }
        if (!st || !dt) continue;

        char *strs = (char *)mh + st->stroff;
        struct nlist_64 *nl = (struct nlist_64 *)((char *)mh + st->symoff);
        uint32_t *ind = (uint32_t *)((char *)mh + dt->indirectsymoff);

        lc = (const struct load_command *)(mh + 1);
        for (uint32_t c = 0; c < mh->ncmds; c++) {
            if (lc->cmd != LC_SEGMENT_64) {
                lc = (const struct load_command *)((const char *)lc + lc->cmdsize);
                continue;
            }

            const struct segment_command_64 *sg = (const struct segment_command_64 *)lc;
            const struct section_64 *s = (const struct section_64 *)(sg + 1);

            for (uint32_t k = 0; k < sg->nsects; k++, s++) {
                if (!(s->flags & (S_LAZY_SYMBOL_POINTERS | S_NON_LAZY_SYMBOL_POINTERS))) continue;

                void **ptrs = (void **)((char *)mh + s->offset);
                uint32_t cnt = (uint32_t)(s->size / sizeof(void *));

                for (uint32_t p = 0; p < cnt; p++) {
                    uint32_t idx = s->reserved1 + p;
                    if (idx >= dt->nindirectsyms) continue;

                    uint32_t symi = ind[idx];
                    if (symi == INDIRECT_SYMBOL_LOCAL || symi == INDIRECT_SYMBOL_ABS) continue;

                    const char *nm = strs + nl[symi].n_un.n_strx;

                    for (int q = 0; q < n; q++) {
                        if (strcmp(nm, r[q].n)) continue;

                        vm_address_t pg = (vm_address_t)&ptrs[p] & ~((vm_address_t)vm_page_size - 1);
                        vm_protect(mach_task_self(), pg, (vm_size_t)vm_page_size * 2,
                                   false, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);

                        if (*(r[q].o) == NULL) *(r[q].o) = ptrs[p];
                        ptrs[p] = r[q].r;
                    }
                }
            }
            lc = (const struct load_command *)((const char *)lc + lc->cmdsize);
        }
    }
}

static BOOL install_bypass(void) {
    Dl_info di;
    if (!dladdr((void *)&install_bypass, &di) || !di.dli_fname) return NO;
    const char *base = strrchr(di.dli_fname, '/');
    base = base ? base + 1 : di.dli_fname;

    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *nm = _dyld_get_image_name(i);
        if (nm && strstr(nm, base)) { gHideIdx = i; break; }
    }
    if (gHideIdx == UINT32_MAX) return NO;

    struct rbd items[] = {
        {"_dyld_image_count",     (void *)h_image_count,  (void **)&o_image_count},
        {"_dyld_get_image_name",  (void *)h_image_name,   (void **)&o_image_name},
        {"_dyld_get_image_header",(void *)h_image_header, (void **)&o_image_header},
        {"_stat",                 (void *)h_stat,         (void **)&o_stat},
        {"_lstat",                (void *)h_lstat,        (void **)&o_lstat},
        {"_fstatat",              (void *)h_fstatat,      (void **)&o_fstatat},
        {"_access",               (void *)h_access,       (void **)&o_access},
        {"_open",                 (void *)h_open,         (void **)&o_open},
        {"_fopen",                (void *)h_fopen,        (void **)&o_fopen},
        {"_getenv",               (void *)h_getenv,       (void **)&o_getenv},
        {"_sysctl",               (void *)h_sysctl,       (void **)&o_sysctl},
    };
    do_rebind(items, (int)(sizeof(items) / sizeof(items[0])));

    gBypass = YES;
    gDylibHidden = (gHideIdx != UINT32_MAX);
    return YES;
}

static BOOL bypass_check(void) {
    if (!gBypass) return NO;
    if (!o_image_count || !o_image_name || !o_stat) return NO;
    if (gHideIdx == UINT32_MAX) return NO;

    uint32_t raw = o_image_count();
    if (h_image_count() != raw - 1) return NO;

    const char *self = o_image_name(gHideIdx);
    if (self) {
        for (uint32_t i = 0; i < h_image_count(); i++) {
            const char *nm = h_image_name(i);
            if (nm && !strcmp(nm, self)) return NO;
        }
    }

    struct stat sb;
    if (o_stat("/var/jb", &sb) == 0 && h_stat("/var/jb", &sb) == 0) return NO;
    if (o_getenv && o_getenv("DYLD_INSERT_LIBRARIES") && h_getenv("DYLD_INSERT_LIBRARIES")) return NO;
    return YES;
}

// =====================================================================
// =========================== MEMORIA =================================
// =====================================================================

static inline BOOL rmem(uint64_t a, void *b, size_t s) {
    vm_size_t o = 0;
    return vm_read_overwrite(mach_task_self(), (vm_address_t)a, s, (vm_address_t)b, &o) == KERN_SUCCESS && o == s;
}
static inline BOOL wmem(uint64_t a, const void *b, size_t s) {
    vm_address_t pg = a & ~((vm_address_t)vm_page_size - 1);
    size_t len = (size_t)(((a + s) - pg + vm_page_size - 1) & ~((vm_address_t)vm_page_size - 1));
    if (vm_protect(mach_task_self(), pg, len, false,
                   VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS) return NO;
    return vm_write(mach_task_self(), (vm_address_t)a, (vm_offset_t)b, (mach_msg_type_number_t)s) == KERN_SUCCESS;
}

static inline float  rd_f(uint64_t a) { float v = 0; rmem(a, &v, 4); return v; }
static inline int    rd_i(uint64_t a) { int v = 0;   rmem(a, &v, 4); return v; }
static inline void  *rd_p(uint64_t a) { void *v = NULL; rmem(a, &v, 8); return v; }
static inline size_t rd_z(uint64_t a) { size_t v = 0; rmem(a, &v, 8); return v; }

// prueba real de escritura sobre nuestra propia memoria
static int gProbe = 0x5A5A;
static BOOL write_ok(void) {
    int v = 0;
    if (!wmem((uint64_t)(uintptr_t)&gProbe, &gProbe, sizeof(int))) return NO;
    if (!rmem((uint64_t)(uintptr_t)&gProbe, &v, sizeof(int))) return NO;
    return v == 0x5A5A;
}

// =====================================================================
// ============================ IL2CPP =================================
// =====================================================================

typedef void** (*t_gasm)(void *, size_t *);
typedef void*  (*t_gimg)(void *);
typedef void*  (*t_gcls)(void *, const char *, const char *);
typedef void*  (*t_gmfld)(void *, const char *);
typedef size_t (*t_foff)(void *);
typedef void*  (*t_gmeth)(void *, const char *, int);

static t_gasm F1; static t_gimg F2; static t_gcls F3;
static t_gmfld F4; static t_foff F5; static t_gmeth F6;

static void *kPlayer, *kMgr, *kFacade, *kCam, *kCmp, *kTr;
static size_t o_hp, o_team, o_avatar, o_local, o_pm;
static void *(*f_getTransform)(void *);
static V3 (*f_getPos)(void *);
static V3 (*f_w2s)(void *, V3);
static void *(*f_mainCam)(void);
static void (*f_setAim)(void *, V3);
static void *m_fire;

static BOOL rdy = NO;
static BOOL okCore = NO, okAim = NO, okFire = NO;
static BOOL gAim = NO, g360 = NO, gAutoFire = NO, gHead = NO;
static BOOL gSend = NO, gTake = NO;
static float gFov = 60.f;

static const char *N_PLAYER[] = {"Player", NULL};
static const char *N_MGR[]    = {"PlayerManager", NULL};
static const char *N_FACADE[] = {"GameFacade", NULL};
static const char *N_CAM[]    = {"Camera", NULL};
static const char *N_CMP[]    = {"Component", NULL};
static const char *N_TR[]     = {"Transform", NULL};
static const char *N_HP[]     = {"m_Health", "Health", "health", NULL};
static const char *N_TEAM[]   = {"m_Team", "Team", "team", NULL};
static const char *N_AVATAR[] = {"m_Avatar", "Avatar", "avatar", NULL};
static const char *N_LOCAL[]  = {"LocalPlayer", "localPlayer", "m_LocalPlayer", NULL};
static const char *N_PM[]     = {"PlayerManager", "m_PlayerManager", NULL};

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
    return m ? *(void **)m : NULL;
}

static BOOL resolve(void) {
    F1 = (t_gasm)dlsym(RTLD_DEFAULT, "il2cpp_domain_get_assemblies");
    F2 = (t_gimg)dlsym(RTLD_DEFAULT, "il2cpp_assembly_get_image");
    F3 = (t_gcls)dlsym(RTLD_DEFAULT, "il2cpp_class_from_name");
    F4 = (t_gmfld)dlsym(RTLD_DEFAULT, "il2cpp_class_get_field_from_name");
    F5 = (t_foff)dlsym(RTLD_DEFAULT, "il2cpp_field_get_offset");
    F6 = (t_gmeth)dlsym(RTLD_DEFAULT, "il2cpp_class_get_method_from_name");
    if (!F1 || !F3 || !F6) return NO;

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

    f_getTransform = (void *(*)(void *))mptr(kCmp, "get_transform", 0);
    f_getPos       = (V3 (*)(void *))mptr(kTr, "get_position", 0);
    f_w2s          = (V3 (*)(void *, V3))mptr(kCam, "WorldToScreenPoint", 1);
    f_mainCam      = (void *(*)(void))mptr(kCam, "get_main", 0);
    f_setAim       = (void (*)(void *, V3))mptr(kPlayer, "SetAimRotation", 1);
    m_fire         = mptr(kPlayer, "StartFire", 0);
    if (!m_fire) m_fire = mptr(kPlayer, "Fire", 0);

    okCore = kPlayer && kFacade && o_local && f_getTransform && f_getPos;
    okAim  = okCore && f_setAim && f_w2s;
    okFire = okAim && m_fire;

    rdy = okCore;
    return rdy;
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
    r.x = -atan2f(dy, sqrtf(dx * dx + dz * dz)) * 180.f / (float)M_PI;
    r.y =  atan2f(dx, dz) * 180.f / (float)M_PI;
    r.z = 0;
    return r;
}

// =====================================================================
// ============================= COMBATE ===============================
// =====================================================================

static int gTick = 0;
static double gLastTake = 0;
static void *gTakeTarget = NULL;

static void *pick(float range) {
    void *lp = local();
    if (!lp) return NULL;
    V3 me = pos_of(lp);
    if (me.x == 0 && me.y == 0) return NULL;

    void *e[96];
    int n = enemies(lp, e, 96);
    void *best = NULL;
    float bd = range;

    for (int i = 0; i < n; i++) {
        V3 t = pos_of(e[i]);
        float dx = t.x - me.x, dy = t.y - me.y, dz = t.z - me.z;
        float d = sqrtf(dx * dx + dy * dy + dz * dz);
        if (d > 0.05f && d < bd) { bd = d; best = e[i]; }
    }
    return best;
}

static void aim_at(void *lp, void *t) {
    V3 me = pos_of(lp);
    V3 tp = pos_of(t);
    if (gHead) tp.y += 0.15f;
    f_setAim(lp, rot_to(me, tp));
}

static void fire_now(void *lp) { if (m_fire) ((void (*)(void *))m_fire)(lp); }

// =====================================================================
// ============================== UI ===================================
// =====================================================================

@interface VeniceDrag : NSObject @end
@implementation VeniceDrag
- (void)pan:(UIPanGestureRecognizer *)g {
    UIView *w = g.view.window;
    if (!w) return;
    CGPoint t = [g translationInView:w.superview];
    w.center = CGPointMake(w.center.x + t.x, w.center.y + t.y);
    [g setTranslation:CGPointZero inView:w.superview];
}
@end

static VeniceDrag *gDrag;
static UIWindow *menuWin;
static UIView *panel;
static UILabel *stLbl;
static UILabel *infoLbl;
static UILabel *fovLbl;
static UIView *pageView[3];
static UIButton *tabBtn[3];
static NSTimeInterval flashUntil = 0;
static int gTab = 0;
static int gBpState = 0;      // 0 off, 1 ok, 2 fail
static int gWrState = 0;      // 0 sin probar, 1 ok, 2 fail
static float gFovShown = -1.f;

static void flash(NSString *s, BOOL good) {
    if (!stLbl) return;
    stLbl.text = s;
    stLbl.textColor = good ? UIColor.greenColor : UIColor.redColor;
    flashUntil = CACurrentMediaTime() + 2.5;
}

static void select_tab(int t) {
    gTab = t;
    for (int i = 0; i < 3; i++) {
        pageView[i].hidden = (i != t);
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
        v.hidden = c ? YES : NO;
    }
    if (!c) {
        for (int i = 0; i < 3; i++) pageView[i].hidden = (i != gTab);
    }
}

static NSString *info_text(void) {
    NSString *bp = gBpState == 1 ? @"ACTIVE  (SAFE)"
                 : (gBpState == 2 ? @"FAILED TO INJECT" : @"OFF  (BAN RISK)");
    NSString *wr = gWrState == 1 ? @"OK" : (gWrState == 2 ? @"DENIED" : @"-");
    void *lp = rdy ? local() : NULL;
    void *e[64];
    int n = lp ? enemies(lp, e, 64) : 0;
    return [NSString stringWithFormat:
            @"BYPASS: %@\n"
            @"DYLIB HIDE: %@\n"
            @"JB HIDE: %@\n"
            @"DEBUGGER HIDE: %@\n"
            @"\n"
            @"CORE: %@\n"
            @"AIM API: %@\n"
            @"FIRE API: %@\n"
            @"MGR CLASS: %@\n"
            @"CAMERA: %@\n"
            @"WRITE: %@\n"
            @"\n"
            @"LOCAL PLAYER: %@\n"
            @"ENEMIES: %d\n"
            @"FOV: %.0f",
            bp,
            gDylibHidden ? @"YES" : @"NO",
            gBypass ? @"ON" : @"OFF",
            gBypass ? @"ON" : @"OFF",
            okCore ? @"OK" : @"FAIL",
            okAim ? @"OK" : @"FAIL",
            okFire ? @"OK" : @"FAIL",
            kMgr ? @"OK" : @"FAIL",
            f_mainCam ? @"OK" : @"FAIL",
            wr,
            lp ? @"FOUND" : @"NONE",
            n, gFov];
}

static void tick(void) {
    gTick++;

    if ((gTick % 30) == 0) {
        gBpState = !gBypass ? 0 : (bypass_check() ? 1 : 2);
        if (gBypass && gWrState == 0) gWrState = write_ok() ? 1 : 2;
        if (!gBypass) gWrState = 0;
    }

    if (CACurrentMediaTime() > flashUntil && stLbl) {
        stLbl.textColor = UIColor.lightGrayColor;
        stLbl.text = gBpState == 1 ? @"BYPASS ACTIVE - SAFE"
                   : (gBpState == 2 ? @"BYPASS FAILED TO INJECT" : @"BYPASS OFF - BAN RISK");
    }
    if (infoLbl && gTab == 2 && (gTick % 10) == 0) infoLbl.text = info_text();
    if (fovLbl && gFov != gFovShown) {
        gFovShown = gFov;
        fovLbl.text = [NSString stringWithFormat:@"FOV: %.0f", gFov];
    }

    if (!rdy) return;

    void *lp = local();
    if (!lp) return;

    if (gSend) {
        void *t = pick(g360 ? 500.f : 90.f);
        if (t) {
            aim_at(lp, t);
            if ((gTick % 3) == 0) fire_now(lp);
        }
    } else if (gTake) {
        if (!gTakeTarget || hp_of(gTakeTarget) <= 0) { gTakeTarget = pick(60.f); gLastTake = 0; }
        if (gTakeTarget) {
            aim_at(lp, gTakeTarget);
            double now = CACurrentMediaTime();
            if (now - gLastTake > 0.35) { fire_now(lp); gLastTake = now; }
        }
    } else if (gAim) {
        void *t = pick(g360 ? 500.f : gFov);
        if (t) {
            aim_at(lp, t);
            if (gAutoFire && (gTick % 3) == 0) fire_now(lp);
        }
    }
}

static void build_ui(UIWindowScene *sc) {
    menuWin = [[UIWindow alloc] initWithWindowScene:sc];
    menuWin.windowLevel = UIWindowLevelAlert + 2;
    menuWin.backgroundColor = UIColor.clearColor;
    menuWin.frame = CGRectMake(14, 80, 280, 330);

    UIViewController *vc = [UIViewController new];
    menuWin.rootViewController = vc;
    menuWin.hidden = NO;

    panel = [[UIView alloc] initWithFrame:menuWin.bounds];
    panel.backgroundColor = [UIColor colorWithWhite:0.07 alpha:0.94];
    panel.layer.cornerRadius = 12;
    panel.layer.borderWidth = 1;
    panel.layer.borderColor = [UIColor colorWithWhite:0.25 alpha:1].CGColor;
    panel.clipsToBounds = YES;
    [vc.view addSubview:panel];

    UIView *head = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 280, 32)];
    head.backgroundColor = [UIColor colorWithWhite:0.13 alpha:1];
    head.tag = 99;
    [panel addSubview:head];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(10, 0, 180, 32)];
    title.text = @"VENICE  FF  HUB";
    title.font = [UIFont boldSystemFontOfSize:12];
    title.textColor = UIColor.greenColor;
    [head addSubview:title];

    UIButton *min = [UIButton buttonWithType:UIButtonTypeSystem];
    min.frame = CGRectMake(240, 2, 32, 28);
    [min setTitle:@"_" forState:UIControlStateNormal];
    [min setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    [min addAction:[UIAction actionWithHandler:^(UIAction *a) {
        collapse(menuWin.frame.size.height > 40);
    }] forControlEvents:UIControlEventTouchUpInside];
    [head addSubview:min];

    if (!gDrag) gDrag = [VeniceDrag new];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:gDrag action:@selector(pan:)];
    [head addGestureRecognizer:pan];

    NSArray *tabs = @[@"AIMBOT", @"EXTRA", @"INFO"];
    for (int i = 0; i < 3; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.frame = CGRectMake(8 + i * 90, 36, 84, 26);
        [b setTitle:tabs[i] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont boldSystemFontOfSize:10];
        b.layer.cornerRadius = 6;
        b.backgroundColor = [UIColor colorWithWhite:0.18 alpha:1];
        [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        [b addAction:[UIAction actionWithHandler:^(UIAction *a) { select_tab(i); }]
            forControlEvents:UIControlEventTouchUpInside];
        [panel addSubview:b];
        tabBtn[i] = b;
    }

    CGRect cf = CGRectMake(8, 68, 264, 216);

    // ---------- AIMBOT ----------
    pageView[0] = [[UIView alloc] initWithFrame:cf];
    [panel addSubview:pageView[0]];
    [pageView[0] addSubview:mkToggle(CGRectMake(0, 0, 128, 28), @"AIMBOT", &gAim, &okAim,
        @"AIMBOT: FAILED TO INJECT")];
    [pageView[0] addSubview:mkToggle(CGRectMake(136, 0, 128, 28), @"360 LOCK", &g360, &okAim,
        @"360: FAILED TO INJECT")];
    [pageView[0] addSubview:mkToggle(CGRectMake(0, 34, 128, 28), @"AUTO FIRE", &gAutoFire, &okFire,
        @"AUTOFIRE: FAILED TO INJECT")];
    [pageView[0] addSubview:mkToggle(CGRectMake(136, 34, 128, 28), @"HEAD OFFSET", &gHead, &okCore,
        @"HEAD: FAILED TO INJECT")];

    UIButton *fd = [UIButton buttonWithType:UIButtonTypeSystem];
    fd.frame = CGRectMake(0, 68, 128, 28);
    [fd setTitle:@"FOV -" forState:UIControlStateNormal];
    [fd addAction:[UIAction actionWithHandler:^(UIAction *a) {
        gFov = MAX(10.f, gFov - 10.f);
        flash([NSString stringWithFormat:@"FOV: %.0f", gFov], YES);
    }] forControlEvents:UIControlEventTouchUpInside];
    [pageView[0] addSubview:fd];

    UIButton *fu = [UIButton buttonWithType:UIButtonTypeSystem];
    fu.frame = CGRectMake(136, 68, 128, 28);
    [fu setTitle:@"FOV +" forState:UIControlStateNormal];
    [fu addAction:[UIAction actionWithHandler:^(UIAction *a) {
        gFov = MIN(400.f, gFov + 10.f);
        flash([NSString stringWithFormat:@"FOV: %.0f", gFov], YES);
    }] forControlEvents:UIControlEventTouchUpInside];
    [pageView[0] addSubview:fu];

    for (UIView *v in pageView[0].subviews) {
        if (![v isKindOfClass:UIButton.class]) continue;
        UIButton *b = (UIButton *)v;
        b.titleLabel.font = [UIFont boldSystemFontOfSize:10];
        if (!b.backgroundColor) b.backgroundColor = [UIColor colorWithWhite:0.17 alpha:1];
        b.layer.cornerRadius = 6;
        [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    }

    fovLbl = [[UILabel alloc] initWithFrame:CGRectMake(0, 102, 264, 18)];
    fovLbl.font = [UIFont monospacedSystemFontOfSize:10 weight:UIFontWeightRegular];
    fovLbl.textColor = UIColor.lightGrayColor;
    [pageView[0] addSubview:fovLbl];

    UILabel *note = [[UILabel alloc] initWithFrame:CGRectMake(0, 124, 264, 60)];
    note.numberOfLines = 0;
    note.font = [UIFont systemFontOfSize:9];
    note.textColor = [UIColor colorWithWhite:0.6 alpha:1];
    note.text = @"360 LOCK removes the FOV limit. HEAD OFFSET lifts the aim point. AUTO FIRE sprays every 3 ticks.";
    [pageView[0] addSubview:note];

    // ---------- EXTRA ----------
    pageView[1] = [[UIView alloc] initWithFrame:cf];
    [panel addSubview:pageView[1]];
    [pageView[1] addSubview:mkToggle(CGRectMake(0, 0, 128, 28), @"AIMKILL SEND", &gSend, &okFire,
        @"SEND: FAILED TO INJECT")];
    [pageView[1] addSubview:mkToggle(CGRectMake(136, 0, 128, 28), @"AIMKILL TAKE", &gTake, &okFire,
        @"TAKE: FAILED TO INJECT")];

    UILabel *en = [[UILabel alloc] initWithFrame:CGRectMake(0, 36, 264, 90)];
    en.numberOfLines = 0;
    en.font = [UIFont systemFontOfSize:9];
    en.textColor = [UIColor colorWithWhite:0.6 alpha:1];
    en.text = @"SEND  - aggressive: locks the nearest enemy on 360, sprays continuously, swaps target on death.\n\n"
              @"TAKE  - precise: locks within a tight 60m cone, fires one shot every 350ms, re-acquires after kill.";
    [pageView[1] addSubview:en];

    // ---------- INFO ----------
    pageView[2] = [[UIView alloc] initWithFrame:cf];
    [panel addSubview:pageView[2]];

    infoLbl = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 264, 156)];
    infoLbl.numberOfLines = 0;
    infoLbl.font = [UIFont monospacedSystemFontOfSize:9 weight:UIFontWeightRegular];
    infoLbl.textColor = UIColor.whiteColor;
    [pageView[2] addSubview:infoLbl];

    UIButton *bp = [UIButton buttonWithType:UIButtonTypeSystem];
    bp.frame = CGRectMake(0, 160, 264, 30);
    [bp setTitle:@"ENABLE BYPASS" forState:UIControlStateNormal];
    bp.titleLabel.font = [UIFont boldSystemFontOfSize:11];
    bp.backgroundColor = [UIColor colorWithWhite:0.17 alpha:1];
    bp.layer.cornerRadius = 6;
    [bp setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    [bp addAction:[UIAction actionWithHandler:^(UIAction *a) {
        if (gBypass) {
            gBypass = NO;
            gDylibHidden = NO;
            gBpState = 0;
            gWrState = 0;
            bp.backgroundColor = [UIColor colorWithWhite:0.17 alpha:1];
            flash(@"BYPASS: OFF - BAN RISK", NO);
            return;
        }
        if (!install_bypass() || !bypass_check()) {
            gBypass = NO;
            gDylibHidden = NO;
            gBpState = 2;
            bp.backgroundColor = [UIColor colorWithWhite:0.17 alpha:1];
            flash(@"BYPASS: FAILED TO INJECT", NO);
            return;
        }
        gBpState = 1;
        gWrState = write_ok() ? 1 : 2;
        bp.backgroundColor = UIColor.greenColor;
        flash(@"BYPASS: ACTIVE - SAFE", YES);
    }] forControlEvents:UIControlEventTouchUpInside];
    [pageView[2] addSubview:bp];

    // ---------- footer ----------
    stLbl = [[UILabel alloc] initWithFrame:CGRectMake(8, 292, 264, 30)];
    stLbl.numberOfLines = 2;
    stLbl.font = [UIFont monospacedSystemFontOfSize:8 weight:UIFontWeightRegular];
    stLbl.textColor = UIColor.lightGrayColor;
    stLbl.text = @"BYPASS OFF - BAN RISK";
    [panel addSubview:stLbl];

    select_tab(0);
}

__attribute__((constructor)) static void init(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 9 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        for (int i = 0; i < 5 && !rdy; i++) {
            if (resolve()) break;
            usleep(700000);
        }

        UIWindowScene *sc = nil;
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
            if ([s isKindOfClass:UIWindowScene.class]) { sc = (UIWindowScene *)s; break; }
        if (!sc) return;

        build_ui(sc);
        [NSTimer scheduledTimerWithTimeInterval:1.0 / 60 repeats:YES block:^(NSTimer *tm){ tick(); }];
    });
}

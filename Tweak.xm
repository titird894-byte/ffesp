#import <UIKit/UIKit.h>
#import <dlfcn.h>
#include <string.h>

typedef void** (*t_gasm)(void*, size_t*);
typedef void*  (*t_gimg)(void*);
typedef size_t (*t_ccount)(void*);
typedef void*  (*t_cat)(void*, size_t);
typedef const char* (*t_cname)(void*);
typedef const char* (*t_cns)(void*);
typedef void*  (*t_fields)(void*, void**);
typedef const char* (*t_fname)(void*);
typedef size_t (*t_foff)(void*);
typedef void*  (*t_methods)(void*, void**);
typedef const char* (*t_mname)(void*);
typedef uint32_t (*t_pcount)(void*);

static t_gasm F1; static t_gimg F2; static t_ccount F3; static t_cat F4;
static t_cname F5; static t_cns F6; static t_fields F7; static t_fname F8;
static t_foff F9; static t_methods F10; static t_mname F11; static t_pcount F12;

static NSMutableString *gOut;

static BOOL interesting(const char *n) {
    if (!n) return NO;
    static const char *k[] = {"Player","Avatar","Camera","Facade","Manager","Health","Character","Entity"};
    for (int i = 0; i < 8; i++) if (strcasestr(n, k[i])) return YES;
    return NO;
}

static void do_dump(void) {
    gOut = [NSMutableString new];
    size_t n = 0;
    void **asms = F1(NULL, &n);
    if (!asms) { [gOut appendString:@"sin assemblies"]; return; }
    int cls = 0;
    for (size_t i = 0; i < n && cls < 150; i++) {
        void *img = F2(asms[i]);
        if (!img) continue;
        size_t cc = F3(img);
        for (size_t c = 0; c < cc && cls < 150; c++) {
            void *k = F4(img, c);
            if (!k) continue;
            const char *nm = F5(k);
            if (!interesting(nm)) continue;
            cls++;
            const char *ns = F6(k);
            [gOut appendFormat:@"\nCLASS %s::%s\n", ns ?: "", nm];
            void *it = NULL; void *f; int fc = 0;
            while ((f = F7(k, &it)) && fc < 60) {
                const char *fn = F8(f);
                if (fn) { [gOut appendFormat:@"  F %s = %zu\n", fn, F9(f)]; fc++; }
            }
            it = NULL; void *m; int mc = 0;
            while ((m = F10(k, &it)) && mc < 40) {
                const char *mn = F11(m);
                if (mn) { [gOut appendFormat:@"  M %s(%u)\n", mn, F12(m)]; mc++; }
            }
        }
    }
    if (gOut.length == 0) [gOut appendString:@"sin coincidencias"];
}

static void show_text(NSString *s) {
    UIWindowScene *scene = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes)
        if ([sc isKindOfClass:UIWindowScene.class]) { scene = (UIWindowScene*)sc; break; }
    if (!scene) return;

    UIWindow *w = [[UIWindow alloc] initWithWindowScene:scene];
    w.windowLevel = UIWindowLevelAlert + 2;
    UIViewController *vc = [UIViewController new];
    w.rootViewController = vc;
    w.hidden = NO;

    UITextView *tv = [[UITextView alloc] initWithFrame:w.bounds];
    tv.text = s;
    tv.editable = NO;
    tv.font = [UIFont monospacedSystemFontOfSize:9 weight:UIFontWeightRegular];
    tv.backgroundColor = [UIColor colorWithWhite:0 alpha:0.9];
    tv.textColor = UIColor.greenColor;
    tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [vc.view addSubview:tv];

    UIButton *cp = [UIButton buttonWithType:UIButtonTypeSystem];
    cp.frame = CGRectMake(20, 50, 130, 40);
    [cp setTitle:@"Copiar todo" forState:UIControlStateNormal];
    cp.backgroundColor = UIColor.whiteColor;
    [cp addAction:[UIAction actionWithHandler:^(UIAction *a) {
        UIPasteboard.generalPasteboard.string = s;
    }] forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:cp];

    UIButton *cl = [UIButton buttonWithType:UIButtonTypeSystem];
    cl.frame = CGRectMake(w.bounds.size.width - 90, 50, 70, 40);
    [cl setTitle:@"Cerrar" forState:UIControlStateNormal];
    cl.backgroundColor = UIColor.whiteColor;
    [cl addAction:[UIAction actionWithHandler:^(UIAction *a) {
        w.hidden = YES;
    }] forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:cl];
}

__attribute__((constructor)) static void init(void) {
    F1 = dlsym(RTLD_DEFAULT,"il2cpp_domain_get_assemblies");
    F2 = dlsym(RTLD_DEFAULT,"il2cpp_assembly_get_image");
    F3 = dlsym(RTLD_DEFAULT,"il2cpp_image_get_class_count");
    F4 = dlsym(RTLD_DEFAULT,"il2cpp_image_get_class");
    F5 = dlsym(RTLD_DEFAULT,"il2cpp_class_get_name");
    F6 = dlsym(RTLD_DEFAULT,"il2cpp_class_get_namespace");
    F7 = dlsym(RTLD_DEFAULT,"il2cpp_class_get_fields");
    F8 = dlsym(RTLD_DEFAULT,"il2cpp_field_get_name");
    F9 = dlsym(RTLD_DEFAULT,"il2cpp_field_get_offset");
    F10 = dlsym(RTLD_DEFAULT,"il2cpp_class_get_methods");
    F11 = dlsym(RTLD_DEFAULT,"il2cpp_method_get_name");
    F12 = dlsym(RTLD_DEFAULT,"il2cpp_method_get_param_count");

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC),
                   dispatch_get_global_queue(0, 0), ^{
        do_dump();
        dispatch_async(dispatch_get_main_queue(), ^{ show_text(gOut); });
    });
}

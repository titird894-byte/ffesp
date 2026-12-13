#import <UIKit/UIKit.h>

__attribute__((constructor)) static void init(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC),
                   dispatch_get_main_queue(), ^{
        UIWindow *w = nil;
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
            for (UIWindow *win in ((UIWindowScene*)s).windows)
                if (win.isKeyWindow) w = win;
        if (!w) return;
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(20, 80, 300, 40)];
        l.text = @"FFEsp cargado OK";
        l.textColor = UIColor.redColor;
        l.font = [UIFont boldSystemFontOfSize:20];
        [w addSubview:l];
    });
}

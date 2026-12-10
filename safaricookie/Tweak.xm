// SafariCookie - inject cookie FB vao MobileSafari GOC (login san tren Safari web).
// Chay TRONG com.apple.mobilesafari (da nhet dylib qua ElleKit).
//
// KENH = CLIPBOARD (da test live 5.21/iOS15: inject OK -> Safari web login that).
//   XXTouch set clipboard "FBCK:c_user=..;xs=..;fr=..;datr=.." roi (re)launch Safari.
//   %ctor doc clipboard luc +3s/+7s -> ghi WKHTTPCookieStore cua default data store
//   (= cookie jar Safari dung) + NSHTTPCookieStorage, domain .facebook.com -> xoa clipboard.
//   Mo FB web bang cach GO thanh dia chi (open_url bi universal-link chuyen sang app FB).
//
// Vi sao CLIPBOARD (khong HTTP socket): sandbox MobileSafari CHAN listening socket
// (test 5.248/iOS16: connect refused). Clipboard chong-sandbox, chay moi iOS.
// HttpOnly khong can: trinh duyet gui cookie bat ke co co HttpOnly; FB xet gia tri o server.
// AN TOAN: @try/@catch het, tuyet doi khong lam crash Safari/FB.
//
// v1.1.3 THEM nhanh APP FB (com.facebook.Facebook): cung kenh clipboard "FBCK:" nhung
// inject COOKIE-ONLY (KHONG token) vao NSHTTPCookieStorage + ghi Documents/
// FBAPISessionLoggedInUserIDCache = c_user -> TEST xem app co tu restore session /
// tu doi cookie->token khong. KHONG keychain, KHONG token, KHONG dung 3 deb cu.
#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>
#import <UIKit/UIKit.h>

static BOOL gFBApp = NO;   // YES neu dang chay trong app Facebook (nhanh cookie-only no-token)

// ---------- INJECT ----------
// raw = "c_user=..;xs=..;fr=..;datr=..". Tra so cookie da parse (set bat dong bo tren main).
static NSUInteger injectCookies(NSString *raw) {
    if (raw.length == 0) return 0;
    NSMutableArray<NSHTTPCookie *> *cookies = [NSMutableArray array];
    @try {
        for (NSString *pair in [raw componentsSeparatedByString:@";"]) {
            NSString *p = [pair stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            NSRange eq = [p rangeOfString:@"="];
            if (eq.location == NSNotFound || eq.location == 0) continue;
            NSString *name = [p substringToIndex:eq.location];
            NSString *val  = [p substringFromIndex:eq.location + 1];
            if (name.length == 0 || val.length == 0) continue;
            NSHTTPCookie *c = [NSHTTPCookie cookieWithProperties:@{
                NSHTTPCookieName:    name,
                NSHTTPCookieValue:   val,
                NSHTTPCookieDomain:  @".facebook.com",
                NSHTTPCookiePath:    @"/",
                NSHTTPCookieSecure:  @"TRUE",
                NSHTTPCookieExpires: [NSDate dateWithTimeIntervalSinceNow:94608000] }];
            if (c) [cookies addObject:c];
        }
    } @catch (__unused NSException *e) {}
    if (cookies.count == 0) return 0;

    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            WKHTTPCookieStore *store = [[WKWebsiteDataStore defaultDataStore] httpCookieStore];
            NSHTTPCookieStorage *shared = [NSHTTPCookieStorage sharedHTTPCookieStorage];
            @try { [shared setCookieAcceptPolicy:NSHTTPCookieAcceptPolicyAlways]; } @catch (__unused NSException *e) {}
            for (NSHTTPCookie *c in cookies) {
                @try { if (store) [store setCookie:c completionHandler:nil]; } @catch (__unused NSException *e) {}
                @try { [shared setCookie:c]; } @catch (__unused NSException *e) {}
            }
        } @catch (__unused NSException *e) {}
    });
    return cookies.count;
}

// ---------- INJECT APP FB (cookie-only, NO token) ----------
// Dung injectCookies (NSHTTPCookieStorage + WK store) roi ghi LoggedInUserIDCache = c_user
// lam tin hieu cho app FB tu restore session. KHONG ghi keychain, KHONG token.
static NSUInteger injectFBApp(NSString *raw) {
    NSUInteger n = injectCookies(raw);
    @try {
        NSString *cu = nil;
        for (NSString *pair in [raw componentsSeparatedByString:@";"]) {
            NSString *p = [pair stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if ([p hasPrefix:@"c_user="]) { cu = [p substringFromIndex:7]; break; }
        }
        if (cu.length) {
            NSString *f = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/FBAPISessionLoggedInUserIDCache"];
            [cu writeToFile:f atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
    } @catch (__unused NSException *e) {}
    return n;
}

// ---------- TOAST ----------
static UIWindow *frontWindow(void) {
    UIApplication *app = [UIApplication sharedApplication];
    @try {
        if ([app respondsToSelector:@selector(connectedScenes)]) {
            for (UIScene *sc in app.connectedScenes) {
                if (![sc isKindOfClass:[UIWindowScene class]]) continue;
                if (sc.activationState != UISceneActivationStateForegroundActive) continue;
                UIWindowScene *ws = (UIWindowScene *)sc;
                for (UIWindow *w in ws.windows) { if (w.isKeyWindow && !w.isHidden) return w; }
                if (ws.windows.count) return ws.windows.firstObject;
            }
        }
    } @catch (__unused NSException *e) {}
    @try {
        for (UIWindow *w in app.windows) { if (w.isKeyWindow && !w.isHidden) return w; }
        return app.windows.firstObject;
    } @catch (__unused NSException *e) {}
    return nil;
}

static void showToast(NSString *msg) {
    @try {
        UIWindow *win = frontWindow();
        if (!win) return;
        [[win viewWithTag:0x7B11] removeFromSuperview];
        UILabel *lbl = [[UILabel alloc] init];
        lbl.tag = 0x7B11;
        lbl.text = msg;
        lbl.numberOfLines = 0;
        lbl.textColor = [UIColor whiteColor];
        lbl.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.88];
        lbl.textAlignment = NSTextAlignmentCenter;
        lbl.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
        lbl.layer.cornerRadius = 12; lbl.clipsToBounds = YES;
        lbl.userInteractionEnabled = NO;
        CGFloat W = win.bounds.size.width - 40;
        CGSize sz = [lbl sizeThatFits:CGSizeMake(W - 24, 600)];
        lbl.frame = CGRectMake(20, 120, W, sz.height + 26);
        lbl.alpha = 0;
        [win addSubview:lbl];
        __weak UILabel *wlbl = lbl;
        [UIView animateWithDuration:0.25 animations:^{ UILabel *s=wlbl; if (s) s.alpha = 1; } completion:^(BOOL _f){
            [UIView animateWithDuration:0.4 delay:3.0 options:0 animations:^{ UILabel *s=wlbl; if (s) s.alpha = 0; }
                             completion:^(BOOL _f2){ UILabel *s=wlbl; if (s) [s removeFromSuperview]; }];
        }];
    } @catch (__unused NSException *e) {}
}

// ---------- CLIPBOARD ----------
// Doc clipboard; neu co "FBCK:<cookie>" thi inject + xoa clipboard (chay 1 lan). Tra YES neu da inject.
static BOOL tryClipboard(void) {
    @try {
        UIPasteboard *pb = [UIPasteboard generalPasteboard];
        if (!pb.hasStrings) return NO;
        NSString *cb = pb.string;
        if (cb.length == 0) return NO;
        NSRange m = [cb rangeOfString:@"FBCK:"];
        if (m.location == NSNotFound) return NO;
        NSString *raw = [cb substringFromIndex:m.location + m.length];
        NSUInteger n = gFBApp ? injectFBApp(raw) : injectCookies(raw);
        if (n == 0) return NO;
        @try { pb.string = @""; } @catch (__unused NSException *e) {}   // chay 1 lan
        NSString *msg = gFBApp
            ? [NSString stringWithFormat:@"🍪 FB app nhan %lu cookie (NO token)\nmo lai app de thu restore", (unsigned long)n]
            : [NSString stringWithFormat:@"🍪 Safari nhan %lu cookie FB\nmo facebook.com de login", (unsigned long)n];
        dispatch_async(dispatch_get_main_queue(), ^{ showToast(msg); });
        return YES;
    } @catch (__unused NSException *e) { return NO; }
}

%ctor {
    @autoreleasepool {
        @try { gFBApp = [[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"com.facebook.Facebook"]; } @catch (__unused NSException *e) {}
        // Doc clipboard luc +3s va +7s (cho WebKit/data store san sang). Da inject thi khong lap.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ if (!tryClipboard()) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ tryClipboard(); });
        } });
    }
}

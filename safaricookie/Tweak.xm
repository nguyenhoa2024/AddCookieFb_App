// SafariCookie - inject cookie FB vao MobileSafari GOC (login san tren Safari).
// Chay TRONG com.apple.mobilesafari (da nhet dylib qua ElleKit).
// Mo endpoint HTTP localhost 127.0.0.1:46982: XXTouch day chuoi cookie toi,
// tweak ghi vao WKHTTPCookieStore cua default data store (= cookie jar Safari dung)
// + NSHTTPCookieStorage (du phong). Sau do XXTouch mo facebook.com -> login san.
//
//   GET /set?ck=<url-encoded "c_user=..;xs=..;fr=..;datr=..;sb=..">   (XXTouch http.get)
//   hoac body POST = chuoi cookie tho.
//   Clipboard fallback luc %ctor: chuoi bat dau "FBCK:" (vd FBCK:c_user=..;xs=..).
//
// LUU Y HttpOnly: trinh duyet GUI cookie bat ke co co HttpOnly hay khong; FB xet theo
// GIA TRI o server. Nen chi can tao dung name=value cho .facebook.com la web login.
// AN TOAN: @try/@catch het, tuyet doi khong lam crash Safari.
#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>
#import <UIKit/UIKit.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <unistd.h>
#import <errno.h>
#import <string.h>

static const int kPort = 46982;

// ---------- INJECT ----------
// raw = "c_user=..;xs=..;fr=..;datr=..;sb=..". Tra so cookie da parse (set bat dong bo tren main).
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

// ---------- HTTP param ----------
static NSString *percentDecode(NSString *s) {
    if (!s) return nil;
    @try {
        NSString *plus = [s stringByReplacingOccurrencesOfString:@"+" withString:@" "];
        NSString *dec = [plus stringByRemovingPercentEncoding];
        return dec ?: s;
    } @catch (__unused NSException *e) { return s; }
}

// Lay cookie tho tu request: uu tien ?ck=... , fallback body sau \r\n\r\n
static NSString *cookieFromRequest(NSString *req) {
    if (req.length == 0) return nil;
    @try {
        NSRange k = [req rangeOfString:@"ck="];
        if (k.location != NSNotFound) {
            NSUInteger start = k.location + k.length, i = start;
            while (i < req.length) {
                unichar c = [req characterAtIndex:i];
                if (c == '&' || c == ' ' || c == '\r' || c == '\n' || c == '\t') break;
                i++;
            }
            if (i > start) return percentDecode([req substringWithRange:NSMakeRange(start, i - start)]);
        }
        NSRange sep = [req rangeOfString:@"\r\n\r\n"];
        if (sep.location != NSNotFound) {
            NSString *body = [[req substringFromIndex:sep.location + sep.length]
                              stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (body.length && [body rangeOfString:@"="].location != NSNotFound) return percentDecode(body);
        }
    } @catch (__unused NSException *e) {}
    return nil;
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

// ---------- HTTP ----------
static void sendResponse(int fd, int status, NSString *body) {
    body = body ?: @"";
    NSData *b = [body dataUsingEncoding:NSUTF8StringEncoding];
    NSString *head = [NSString stringWithFormat:
        @"HTTP/1.1 %d %@\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: %lu\r\nConnection: close\r\n\r\n",
        status, (status == 200 ? @"OK" : @"Service Unavailable"), (unsigned long)b.length];
    NSData *h = [head dataUsingEncoding:NSUTF8StringEncoding];
    send(fd, h.bytes, h.length, 0);
    if (b.length) send(fd, b.bytes, b.length, 0);
}

static void serverLoop(void) {
    for (;;) {
        int fd = socket(AF_INET, SOCK_STREAM, 0);
        if (fd < 0) { sleep(3); continue; }
        int yes = 1;
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
        struct sockaddr_in addr; memset(&addr, 0, sizeof(addr));
        addr.sin_family = AF_INET;
        addr.sin_port   = htons((uint16_t)kPort);
        addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) { close(fd); sleep(3); continue; }
        if (listen(fd, 4) < 0) { close(fd); sleep(3); continue; }

        for (;;) {
            int c = accept(fd, NULL, NULL);
            if (c < 0) { if (errno == EINTR) continue; break; }
            int on = 1; setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
            @autoreleasepool {
                char buf[8192];
                ssize_t n = recv(c, buf, sizeof(buf) - 1, 0);
                NSString *req = nil;
                if (n > 0) { buf[n] = 0; req = [NSString stringWithUTF8String:buf]; }
                NSString *raw = cookieFromRequest(req);
                NSUInteger cnt = raw ? injectCookies(raw) : 0;
                if (cnt > 0) {
                    NSString *info = [NSString stringWithFormat:@"%lu", (unsigned long)cnt];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        showToast([NSString stringWithFormat:@"🍪 Safari nhan %@ cookie FB (XXTouch day)\nmo facebook.com de login", info]);
                    });
                    sendResponse(c, 200, [NSString stringWithFormat:@"OK %@", info]);
                } else {
                    sendResponse(c, 503, @"");
                }
            }
            close(c);
        }
        close(fd);
        sleep(2);
    }
}

// ---------- Clipboard fallback luc mo Safari ----------
static void tryClipboard(void) {
    @try {
        NSString *cb = [UIPasteboard generalPasteboard].string;
        if (cb.length == 0) return;
        NSRange m = [cb rangeOfString:@"FBCK:"];
        if (m.location == NSNotFound) return;
        NSString *raw = [cb substringFromIndex:m.location + m.length];
        NSUInteger cnt = injectCookies(raw);
        if (cnt > 0) {
            @try { [UIPasteboard generalPasteboard].string = @""; } @catch (__unused NSException *e) {}
            dispatch_async(dispatch_get_main_queue(), ^{
                showToast([NSString stringWithFormat:@"🍪 Safari nhan %lu cookie FB (clipboard)", (unsigned long)cnt]);
            });
        }
    } @catch (__unused NSException *e) {}
}

%ctor {
    @autoreleasepool {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ serverLoop(); });
        // clipboard tre 3s cho WebKit/data store san sang
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ tryClipboard(); });
    }
}

// FBTokenLogin (ban TIPA / nojb) - inject FB session (token+datr+cookie) de login
// app Facebook khong can password. CHAY TRONG com.facebook.Facebook (da nhet dylib).
// KHAC ban JB: nojb khong ai ghi duoc Documents/fb_login.txt -> doc data tu CLIPBOARD.
//   Nguon data, theo thu tu:
//     1) Documents/fb_login.txt  (neu co - giu tuong thich JB/XXTouch)
//     2) Clipboard: chuoi bat dau "FBLOGIN:" HOAC co ca "EAA" + "c_user=".
//        Doc xong XOA clipboard (chay 1 lan, giong xoa file).
//   Format raw giong het ban goc: uid|pass|cookie|token  (tu parse c_user/xs/fr/datr + token EAA).
// AN TOAN: @try/@catch het, tuyet doi khong lam crash FB.
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <UIKit/UIKit.h>
#import <unistd.h>

static void kcSet(NSString *svc, NSString *agrp, CFTypeRef access, id account, NSData *data) {
    @try {
        NSDictionary *del = @{ (__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
                               (__bridge id)kSecAttrService:svc };
        SecItemDelete((__bridge CFDictionaryRef)del);
        NSDictionary *add = @{ (__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
                               (__bridge id)kSecAttrService:svc,
                               (__bridge id)kSecAttrAccount:account,
                               (__bridge id)kSecAttrAccessGroup:agrp,
                               (__bridge id)kSecAttrAccessible:(__bridge id)access,
                               (__bridge id)kSecValueData:data };
        SecItemAdd((__bridge CFDictionaryRef)add, NULL);
    } @catch (__unused NSException *e) {}
}

static void ckSet(NSString *name, NSString *value) {
    @try {
        if (name.length == 0 || value.length == 0) return;
        NSHTTPCookie *c = [NSHTTPCookie cookieWithProperties:@{
            NSHTTPCookieName:name, NSHTTPCookieValue:value,
            NSHTTPCookieDomain:@".facebook.com", NSHTTPCookiePath:@"/",
            NSHTTPCookieExpires:[NSDate dateWithTimeIntervalSinceNow:94608000] }];
        if (c) [[NSHTTPCookieStorage sharedHTTPCookieStorage] setCookie:c];
    } @catch (__unused NSException *e) {}
}

static NSString* pick(NSString *s, NSString *key) {
    @try {
        NSRange r = [s rangeOfString:key];
        if (r.location == NSNotFound) return nil;
        NSUInteger start = r.location + r.length, i = start;
        while (i < s.length) {
            unichar c = [s characterAtIndex:i];
            if (c == ';' || c == '|' || c == '\n' || c == '\r' || c == ' ' || c == '\t') break;
            i++;
        }
        return i > start ? [s substringWithRange:NSMakeRange(start, i - start)] : nil;
    } @catch (__unused NSException *e) { return nil; }
}

static NSString* pickToken(NSString *s) {
    @try {
        NSString *best = nil; NSUInteger from = 0;
        while (from < s.length) {
            NSRange r = [s rangeOfString:@"EAA" options:0 range:NSMakeRange(from, s.length - from)];
            if (r.location == NSNotFound) break;
            NSUInteger start = r.location, i = start;
            while (i < s.length) {
                unichar c = [s characterAtIndex:i];
                BOOL ok = (c>='A'&&c<='Z')||(c>='a'&&c<='z')||(c>='0'&&c<='9');
                if (!ok) break;
                i++;
            }
            NSUInteger len = i - start;
            if (len >= 20 && (!best || len > best.length))
                best = [s substringWithRange:NSMakeRange(start, len)];
            from = (i > start) ? i : start + 1;
        }
        return best;
    } @catch (__unused NSException *e) { return nil; }
}

// Lay raw tu file (JB) hoac clipboard (nojb). Tra nil neu khong co nguon hop le.
static NSString* loadRaw(void) {
    @try {
        NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/fb_login.txt"];
        if (access(path.fileSystemRepresentation, F_OK) == 0) {                 // 1) file (JB)
            NSString *raw = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
            [[NSFileManager defaultManager] removeItemAtPath:path error:nil];   // xoa ngay chong crash-loop
            return raw;
        }
    } @catch (__unused NSException *e) {}

    @try {                                                                      // 2) clipboard (nojb/.tipa)
        NSString *cb = [UIPasteboard generalPasteboard].string;
        if (cb.length == 0) return nil;
        NSString *raw = nil;
        NSRange m = [cb rangeOfString:@"FBLOGIN:"];
        if (m.location != NSNotFound) {
            raw = [cb substringFromIndex:m.location + m.length];
        } else if ([cb rangeOfString:@"EAA"].location != NSNotFound
                && [cb rangeOfString:@"c_user="].location != NSNotFound) {
            raw = cb;                                                           // nhin giong data login
        }
        if (raw.length) {
            @try { [UIPasteboard generalPasteboard].string = @""; } @catch (__unused NSException *e) {} // chay 1 lan
            return raw;
        }
    } @catch (__unused NSException *e) {}
    return nil;
}

%ctor {
    @autoreleasepool {
        @try {
            NSString *raw = loadRaw();
            if (raw.length == 0) return;

            NSString *token  = pickToken(raw);
            NSString *c_user = pick(raw, @"c_user=");
            NSString *xs     = pick(raw, @"xs=");
            NSString *fr     = pick(raw, @"fr=");
            NSString *datr   = pick(raw, @"datr=");
            NSString *fbid   = c_user;
            if (fbid.length == 0) {
                NSArray *parts = [raw componentsSeparatedByString:@"|"];
                if (parts.count > 0) fbid = [parts[0] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            }
            if (fbid.length == 0 || token.length == 0) return; // thieu du lieu -> bo qua

            NSData *fbidData = [fbid  dataUsingEncoding:NSUTF8StringEncoding];
            NSData *tokData  = [token dataUsingEncoding:NSUTF8StringEncoding];

            // GHI CHU ENTITLEMENTS (quan trong cho .tipa): cac access group duoi day
            // (T84QZS65DQ = Team ID cua Facebook) PHAI co trong keychain-access-groups
            // + application-groups cua app da ky. TrollStore (ldid/CoreTrust) cho phep
            // giu entitlements goc cua FB -> SecItemAdd moi thanh cong. Thieu = token khong vao.
            kcSet(@"com.facebook.graph", @"T84QZS65DQ.platformFamily",
                  kSecAttrAccessibleAfterFirstUnlock, fbidData, tokData);
            kcSet(@"facebook.activeaccount", @"group.com.facebook.family",
                  kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, fbid, tokData);
            kcSet(@"group.com.facebook.family.appgrouptokenshare", @"group.com.facebook.family",
                  kSecAttrAccessibleAfterFirstUnlock, fbidData, tokData);
            if (datr.length)
                kcSet(@"com.facebook.datr", @"T84QZS65DQ.platformFamily",
                      kSecAttrAccessibleAfterFirstUnlock, @"",
                      [datr dataUsingEncoding:NSUTF8StringEncoding]);

            @try { [[NSHTTPCookieStorage sharedHTTPCookieStorage] setCookieAcceptPolicy:NSHTTPCookieAcceptPolicyAlways]; } @catch (__unused NSException *e) {}
            ckSet(@"datr", datr);
            ckSet(@"c_user", c_user ?: fbid);
            ckSet(@"xs", xs);
            ckSet(@"fr", fr);

            @try { [fbid writeToFile:[NSHomeDirectory() stringByAppendingPathComponent:@"Documents/FBAPISessionLoggedInUserIDCache"]
                          atomically:YES encoding:NSUTF8StringEncoding error:nil]; } @catch (__unused NSException *e) {}
        } @catch (__unused NSException *e) {}   // tuyet doi khong lam crash FB
    }
}

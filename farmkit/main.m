// FBFarmKit - app TrollStore/JB RIENG (build MOI, KHONG dung FBTokenExport/FBTokenReader cu).
// Gom 3 thu trong 1 app:
//   1) Trich cookie|token thang tu container FB (file + keychain) - nhu FBTokenReader.
//   2) Goi API FB native (Graph REST b-graph, token first-party) - comment/like/react/follow/share/me/custom.
//   3) UI test tay: nhap object/uid + text, bam nut -> xem request + response ngay tren app.
// Van serve HTTP 127.0.0.1:9090 (JSON cookie|token) + audio keepalive -> lua farm van xai duoc.
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <sys/utsname.h>
#import <unistd.h>
#import <errno.h>
#import <string.h>
#import <stdlib.h>
#import <AVFoundation/AVFoundation.h>
#import <UserNotifications/UserNotifications.h>
#import <BackgroundTasks/BackgroundTasks.h>

// ============================================================================
// PHAN 1: TRICH cookie|token (copy tu FBTokenReader - da test tren 6.32)
// ============================================================================
static NSString *readCookies(NSString *path) {
    NSData *d = [NSData dataWithContentsOfFile:path];
    if (!d || d.length < 8) return @"";
    const uint8_t *b = d.bytes; NSUInteger len = d.length;
    if (memcmp(b, "cook", 4) != 0) return @"";
    uint32_t np = (b[4]<<24)|(b[5]<<16)|(b[6]<<8)|b[7];
    NSUInteger pos = 8;
    if (np == 0 || np > 1000) return @"";
    uint32_t *sizes = (uint32_t *)malloc(sizeof(uint32_t)*np);
    for (uint32_t i=0;i<np;i++){ if(pos+4>len){np=i;break;} sizes[i]=(b[pos]<<24)|(b[pos+1]<<16)|(b[pos+2]<<8)|b[pos+3]; pos+=4; }
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    NSUInteger pstart = pos;
    for (uint32_t i=0;i<np;i++){
        NSUInteger ps = pstart;
        if (ps+8 > len) break;
        uint32_t nc = b[ps+4]|(b[ps+5]<<8)|(b[ps+6]<<16)|(b[ps+7]<<24);
        for (uint32_t c=0;c<nc;c++){
            NSUInteger oo = ps+8+(NSUInteger)c*4;
            if (oo+4>len) break;
            uint32_t coff = b[oo]|(b[oo+1]<<8)|(b[oo+2]<<16)|(b[oo+3]<<24);
            NSUInteger cs = ps+coff;
            if (cs+32>len) continue;
            uint32_t noff = b[cs+20]|(b[cs+21]<<8)|(b[cs+22]<<16)|(b[cs+23]<<24);
            uint32_t voff = b[cs+28]|(b[cs+29]<<8)|(b[cs+30]<<16)|(b[cs+31]<<24);
            NSString* (^z)(uint32_t) = ^NSString*(uint32_t off){
                NSUInteger s = cs+off; if (s>=len) return @"";
                NSUInteger e=s; while (e<len && b[e]!=0) e++;
                NSString *r=[[NSString alloc] initWithBytes:b+s length:e-s encoding:NSUTF8StringEncoding];
                return r ?: @"";
            };
            NSString *nm=z(noff), *vl=z(voff);
            if (nm.length && vl.length) m[nm]=vl;
        }
        pstart += sizes[i];
    }
    free(sizes);
    NSMutableArray *parts=[NSMutableArray array];
    for (NSString *k in @[@"c_user",@"xs",@"fr",@"datr",@"sb"]) if (m[k]) [parts addObject:[NSString stringWithFormat:@"%@=%@",k,m[k]]];
    return [parts componentsJoinedByString:@";"];
}

static NSString *famContainer(NSString *bid){
    NSString *base=@"/var/mobile/Containers/Data/Application";
    NSArray *subs=[[NSFileManager defaultManager] contentsOfDirectoryAtPath:base error:nil];
    for (NSString *s in subs){
        NSString *meta=[NSString stringWithFormat:@"%@/%@/.com.apple.mobile_container_manager.metadata.plist",base,s];
        NSDictionary *d=[NSDictionary dictionaryWithContentsOfFile:meta];
        if ([d[@"MCMMetadataIdentifier"] isEqualToString:bid]) return [NSString stringWithFormat:@"%@/%@",base,s];
    }
    return nil;
}
static NSString *fbContainer(void){ return famContainer(@"com.facebook.Facebook"); }

static NSString *trimZDZD(NSString *t){
    if (!t.length) return t;
    NSRange r=[t rangeOfString:@"ZDZD" options:NSBackwardsSearch];
    return r.location==NSNotFound ? t : [t substringToIndex:r.location+4];
}
static NSString *tokenFromStr(NSString *s){
    if (!s.length) return nil;
    NSRegularExpression *re=[NSRegularExpression regularExpressionWithPattern:@"EAAAAA[A-Za-z0-9]+" options:0 error:nil];
    __block NSString *best=nil;
    [re enumerateMatchesInString:s options:0 range:NSMakeRange(0,s.length) usingBlock:^(NSTextCheckingResult *r, NSMatchingFlags f, BOOL *st){
        NSString *m=[s substringWithRange:r.range];
        if (m.length>=150 && (best==nil || m.length<best.length)) best=m;
    }];
    return best;
}
static NSString *tokenFromData(NSData *d){
    if (!d.length) return nil;
    return tokenFromStr([[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding]);
}
static NSString *acctStr(id a){
    if ([a isKindOfClass:[NSString class]]) return a;
    if ([a isKindOfClass:[NSData class]]) return [[NSString alloc] initWithData:a encoding:NSUTF8StringEncoding];
    return nil;
}
static NSString *keychainToken(NSString *wantUID){
    NSArray *services=@[@"com.facebook.graph",@"com.facebook.account.zmshimmed",@"com.facebook.accountstatus",@"com.facebook.tim",
                        @"facebook.activeaccount",@"group.com.facebook.family.appgrouptokenshare"];  // 2 svc cuoi = token EAAAAA family-share (bat ca acc chi login Messenger)
    NSString *matched=nil,*any=nil;
    for (NSString *svc in services){
        NSDictionary *q=@{ (__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
                           (__bridge id)kSecAttrService:svc,
                           (__bridge id)kSecReturnData:(__bridge id)kCFBooleanTrue,
                           (__bridge id)kSecReturnAttributes:(__bridge id)kCFBooleanTrue,
                           (__bridge id)kSecMatchLimit:(__bridge id)kSecMatchLimitAll };
        CFTypeRef res=NULL;
        if (SecItemCopyMatching((__bridge CFDictionaryRef)q,&res)==errSecSuccess && res){
            for (id it in (__bridge NSArray*)res){
                if (![it isKindOfClass:[NSDictionary class]]) continue;
                NSString *tok=tokenFromData(((NSDictionary*)it)[(__bridge id)kSecValueData]);
                if (!tok) continue;
                any=tok;
                NSString *a=acctStr(((NSDictionary*)it)[(__bridge id)kSecAttrAccount]);
                if (wantUID.length && a.length && [a isEqualToString:wantUID]) matched=tok;
            }
        }
        if (res) CFRelease(res);
    }
    return matched ?: any;
}
// Token EAA bat ky prefix (Messenger prefix khac FB EAAAAA). Lay ban NGAN NHAT >=100 (tranh bat lo).
static NSString *reEAA(NSString *s){
    if (!s.length) return nil;
    NSRegularExpression *re=[NSRegularExpression regularExpressionWithPattern:@"EAA[A-Za-z0-9]+" options:0 error:nil];
    __block NSString *best=nil;
    [re enumerateMatchesInString:s options:0 range:NSMakeRange(0,s.length) usingBlock:^(NSTextCheckingResult *r, NSMatchingFlags f, BOOL *st){
        NSString *m=[s substringWithRange:r.range];
        if (m.length>=100 && (best==nil || m.length<best.length)) best=m;
    }];
    return best;
}
// Enumerate MOI keychain item FarmKit doc duoc (qua 3 access group entitlement) -> dump chan doan + token EAA khop UID.
static NSString *keychainDumpAndToken(NSString *wantUID, NSString **tokOut){
    NSDictionary *q=@{ (__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
                       (__bridge id)kSecReturnAttributes:(__bridge id)kCFBooleanTrue,
                       (__bridge id)kSecReturnData:(__bridge id)kCFBooleanTrue,
                       (__bridge id)kSecMatchLimit:(__bridge id)kSecMatchLimitAll };
    CFTypeRef res=NULL; OSStatus st=SecItemCopyMatching((__bridge CFDictionaryRef)q,&res);
    NSMutableArray *lines=[NSMutableArray arrayWithObject:[NSString stringWithFormat:@"status=%d",(int)st]];
    NSString *matched=nil,*any=nil;
    if (st==errSecSuccess && res){
        for (id it in (__bridge NSArray*)res){
            if (![it isKindOfClass:[NSDictionary class]]) continue;
            NSDictionary *d=it;
            NSString *svc=acctStr(d[(__bridge id)kSecAttrService]);
            NSString *acct=acctStr(d[(__bridge id)kSecAttrAccount]);
            NSString *grp=acctStr(d[(__bridge id)kSecAttrAccessGroup]);
            NSData *val=d[(__bridge id)kSecValueData];
            NSString *tok=reEAA(val.length?[[NSString alloc] initWithData:val encoding:NSISOLatin1StringEncoding]:nil);
            if (tok){ any=tok; if (wantUID.length && [acct isEqualToString:wantUID]) matched=tok; }
            [lines addObject:[NSString stringWithFormat:@"svc=%@|acct=%@|grp=%@|vlen=%lu|eaa=%@",
                svc?:@"-",acct?:@"-",grp?:@"-",(unsigned long)val.length,tok?[NSString stringWithFormat:@"Y%lu",(unsigned long)tok.length]:@"n"]];
        }
    }
    if (res) CFRelease(res);
    if (tokOut) *tokOut = matched?:any;
    return [lines componentsJoinedByString:@"\n"];
}
static NSString *fileToken(NSString *container){
    NSMutableArray *cand=[NSMutableArray array];
    for (NSString *rel in @[@"Library/Preferences/com.facebook.Facebook.plist", @"Documents/FFLogger.sql", @"Documents/FFLogger.sql-wal"]){
        NSString *t=tokenFromData([NSData dataWithContentsOfFile:[container stringByAppendingPathComponent:rel]]);
        if (t) [cand addObject:t];
    }
    if (cand.count==0){
        NSDirectoryEnumerator *en=[[NSFileManager defaultManager] enumeratorAtPath:container];
        NSString *rel; int n=0;
        while ((rel=[en nextObject]) && n<5000){
            n++;
            NSDictionary *at=[en fileAttributes];
            if ([at.fileType isEqualToString:NSFileTypeDirectory] || at.fileSize==0 || at.fileSize>1000000) continue;
            NSString *t=tokenFromData([NSData dataWithContentsOfFile:[container stringByAppendingPathComponent:rel]]);
            if (t){ [cand addObject:t]; break; }
        }
    }
    NSString *best=nil;
    for (NSString *m in cand) if (best==nil || m.length<best.length) best=m;
    return best ?: @"";
}
static NSString *cuserFromCookie(NSString *cookie){
    NSRange r=[cookie rangeOfString:@"c_user="];
    if (r.location==NSNotFound) return nil;
    NSUInteger i=r.location+r.length, s=i;
    while (i<cookie.length){ unichar c=[cookie characterAtIndex:i]; if(c<'0'||c>'9') break; i++; }
    return i>s ? [cookie substringWithRange:NSMakeRange(s,i-s)] : nil;
}
static void getCookieToken(NSString **cookieOut, NSString **tokenOut, NSString **srcOut){
    NSString *fb=fbContainer();
    NSString *cookie = fb ? readCookies([fb stringByAppendingPathComponent:@"Library/Cookies/Cookies.binarycookies"]) : @"";
    NSString *src=@"keychain";
    NSString *token = fb ? keychainToken(cuserFromCookie(cookie)) : nil;
    if (!token.length){ token = fb ? fileToken(fb) : @""; src=@"file"; }
    token = trimZDZD(token ?: @"");
    if (cookieOut) *cookieOut = cookie ?: @"";
    if (tokenOut)  *tokenOut  = token ?: @"";
    if (srcOut)    *srcOut    = src;
}

// Cache token|cookie hien tai (UI + server dung chung). Refresh = doc lai container.
static NSString *gCookie=@"", *gToken=@"", *gSrc=@"";
// Token dang DUNG de goi API: acc goc (gToken) HOAC page token (sau khi chon o nut Pages).
static NSString *gActToken=@"", *gActLabel=@"Acc chính";
static NSString *actToken(void){ return gActToken.length?gActToken:gToken; }   // fallback acc
// Doc lai cookie|token tu container, CO throttle (tranh doc keychain/file moi request tu farm).
// force=YES bo qua cache; neu chua co token (chua login) thi luon doc lai de bat token ngay khi co.
// KHONG dung toi gActToken/gActLabel -> server poll khong lam reset token Page dang chon.
static NSTimeInterval gLastLoad=0;
static void loadCookieToken(BOOL force){
    NSTimeInterval now=[NSDate timeIntervalSinceReferenceDate];
    if (!force && gToken.length && (now-gLastLoad)<15.0) return;   // cache 15s khi da co token
    NSString *ck=nil,*tk=nil,*sr=nil; getCookieToken(&ck,&tk,&sr);
    gCookie=ck?:@""; gToken=tk?:@""; gSrc=sr?:@"";
    gLastLoad=now;
}
static void refreshToken(void){                 // UI "Làm mới": doc lai NGAY + ve token ACC goc
    loadCookieToken(YES);
    gActToken=gToken; gActLabel=@"Acc chính";   // Lam moi = LUON ve token ACC (khong phai page)
}

// ============================================================================
// PHAN 2: GOI API FB NATIVE (Graph REST, token first-party EAAAAA)
// ============================================================================
static NSString *urlenc(NSString *s){
    if (![s isKindOfClass:[NSString class]]) return @"";
    NSCharacterSet *ok=[NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~"];
    return [s stringByAddingPercentEncodingWithAllowedCharacters:ok] ?: @"";
}
// UA app FB that (HWMachine + iOS lay tu device). HW/OS khong doi luc chay -> cache 1 lan.
static NSString *fbUA(void){
    static NSString *ua=nil; static dispatch_once_t once;
    dispatch_once(&once, ^{
        struct utsname u; uname(&u);
        NSString *hw=[NSString stringWithUTF8String:u.machine];
        NSString *os=[[UIDevice currentDevice].systemVersion stringByReplacingOccurrencesOfString:@"." withString:@"_"];
        ua=[NSString stringWithFormat:
            @"[FBAN/FBIOS;FBAV/588.1.0.66.71;FBBV/1119078847;FBDV/%@;FBMD/iPhone;FBSN/iOS;FBSV/%@;FBSS/3;FBID/phone;FBLC/vi_VN;FBOP/5;FBRV/0]",
            hw, os];
    });
    return ua;
}
// Goi dong bo (tren background thread). method GET/POST/DELETE. params -> query (GET) hoac body (POST/DELETE).
// Tra body string; *statusOut = HTTP code (0 = loi mang/-1 err).
static NSString *fbCall(NSString *method, NSString *path, NSDictionary *params, NSInteger *statusOut){
    if (!actToken().length) refreshToken();
    NSString *urlStr=[@"https://b-graph.facebook.com/" stringByAppendingString:path];
    NSString *body=nil;
    if (params.count){
        NSMutableArray *q=[NSMutableArray array];
        for (NSString *k in params) [q addObject:[NSString stringWithFormat:@"%@=%@", k, urlenc([params[k] description])]];
        NSString *qs=[q componentsJoinedByString:@"&"];
        if ([method isEqualToString:@"GET"])
            urlStr=[urlStr stringByAppendingFormat:([path rangeOfString:@"?"].location!=NSNotFound?@"&%@":@"?%@"), qs];
        else body=qs;
    }
    NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlStr]];
    req.HTTPMethod=method; req.timeoutInterval=30;
    [req setValue:[NSString stringWithFormat:@"OAuth %@", actToken()] forHTTPHeaderField:@"Authorization"];
    [req setValue:fbUA() forHTTPHeaderField:@"User-Agent"];
    if (body){ [req setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
               req.HTTPBody=[body dataUsingEncoding:NSUTF8StringEncoding]; }
    dispatch_semaphore_t sem=dispatch_semaphore_create(0);
    __block NSString *out=@""; __block NSInteger code=0;
    NSURLSessionDataTask *t=[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data,NSURLResponse *resp,NSError *err){
        if ([resp isKindOfClass:[NSHTTPURLResponse class]]) code=((NSHTTPURLResponse*)resp).statusCode;
        if (err){ out=[NSString stringWithFormat:@"ERR: %@",err.localizedDescription]; code=-1; }
        else out=[[NSString alloc] initWithData:(data?:[NSData data]) encoding:NSUTF8StringEncoding] ?: @"(binary)";
        dispatch_semaphore_signal(sem);
    }];
    [t resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW,(int64_t)35*NSEC_PER_SEC));
    if (statusOut) *statusOut=code;
    return out;
}

static NSString *fbCallTok(NSString *method, NSString *path, NSDictionary *params, NSString *tok, NSInteger *statusOut){
    NSString *urlStr=[@"https://b-graph.facebook.com/" stringByAppendingString:path];
    NSString *body=nil;
    if (params.count){
        NSMutableArray *q=[NSMutableArray array];
        for (NSString *k in params) [q addObject:[NSString stringWithFormat:@"%@=%@", k, urlenc([params[k] description])]];
        NSString *qs=[q componentsJoinedByString:@"&"];
        if ([method isEqualToString:@"GET"]) urlStr=[urlStr stringByAppendingFormat:([path rangeOfString:@"?"].location!=NSNotFound?@"&%@":@"?%@"), qs];
        else body=qs;
    }
    NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlStr]];
    req.HTTPMethod=method; req.timeoutInterval=30;
    [req setValue:[NSString stringWithFormat:@"OAuth %@", tok] forHTTPHeaderField:@"Authorization"];
    [req setValue:fbUA() forHTTPHeaderField:@"User-Agent"];
    if (body){ [req setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"]; req.HTTPBody=[body dataUsingEncoding:NSUTF8StringEncoding]; }
    dispatch_semaphore_t sem=dispatch_semaphore_create(0);
    __block NSString *out=@""; __block NSInteger code=0;
    NSURLSessionDataTask *t=[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data,NSURLResponse *resp,NSError *err){
        if ([resp isKindOfClass:[NSHTTPURLResponse class]]) code=((NSHTTPURLResponse*)resp).statusCode;
        if (err){ out=[NSString stringWithFormat:@"ERR: %@",err.localizedDescription]; code=-1; }
        else out=[[NSString alloc] initWithData:(data?:[NSData data]) encoding:NSUTF8StringEncoding] ?: @"(binary)";
        dispatch_semaphore_signal(sem);
    }];
    [t resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW,(int64_t)35*NSEC_PER_SEC));
    if (statusOut) *statusOut=code;
    return out;
}

// Regex: tra capture group 1 cua match dau tien (nil neu khong khop).
static NSString *firstGroup(NSString *s, NSString *pat){
    if (!s.length) return nil;
    NSRegularExpression *re=[NSRegularExpression regularExpressionWithPattern:pat options:0 error:nil];
    NSTextCheckingResult *m=[re firstMatchInString:s options:0 range:NSMakeRange(0,s.length)];
    if (m && m.numberOfRanges>1){ NSRange r=[m rangeAtIndex:1]; if (r.location!=NSNotFound) return [s substringWithRange:r]; }
    return nil;
}
// Resolve input bat ky -> GROUP ID so. Nhan: id so / link web / link phone (m.facebook) / /share/g/ / vanity / fb://group.
// link phone va web tra CUNG trang (~5KB) chua fb://group/?id=<so> (test LIVE 2026-12-03 ca 6 dang).
static NSString *resolveGroupId(NSString *x){
    if (!x.length) return nil;
    x=[x stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!x.length) return nil;
    if ([x rangeOfString:@"^[0-9]+$" options:NSRegularExpressionSearch].location!=NSNotFound) return x;  // da la id so
    NSString *i1=firstGroup(x,@"group/?\\?id=([0-9]+)"); if (i1) return i1;                               // fb://group/?id=
    NSString *i2=firstGroup(x,@"groups/([0-9]+)");       if (i2) return i2;                               // /groups/<so>
    NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:x]];                // share/vanity: GET body
    req.timeoutInterval=20;
    [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1" forHTTPHeaderField:@"User-Agent"];
    dispatch_semaphore_t sem=dispatch_semaphore_create(0);
    __block NSString *b=@"";
    NSURLSessionDataTask *t=[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data,NSURLResponse *resp,NSError *err){
        if (data) b=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
        dispatch_semaphore_signal(sem);
    }];
    [t resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW,(int64_t)25*NSEC_PER_SEC));
    NSString *i3=firstGroup(b,@"fb://group/\\?id=([0-9]+)"); if (i3) return i3;
    return firstGroup(b,@"groups/([0-9]+)");
}

// GET 1 URL LOGGED-OUT (browser UA, KHONG cookie) -> FB tra trang nhe (~5KB) co link canonical /posts/N.
// Neu gui cookie: may da login -> FB tra trang JS dang-nhap (~45KB) KHONG co /posts/N -> boc id fail
// (da can tren 248 cookie_len=185: NOcookie extract OK, cookie extract=nil). -> finalOut = URL cuoi sau redirect.
static NSString *httpGetBody(NSString *url, NSString **finalOut){
    NSURL *u=[NSURL URLWithString:url]; if (!u){ if (finalOut) *finalOut=url; return @""; }
    NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:u]; req.timeoutInterval=20;
    req.HTTPShouldHandleCookies=NO;   // ep logged-out, khong dinh cookie tu shared store
    [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1" forHTTPHeaderField:@"User-Agent"];
    dispatch_semaphore_t sem=dispatch_semaphore_create(0);
    __block NSString *b=@""; __block NSString *fin=url;
    NSURLSessionDataTask *t=[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *d,NSURLResponse *r,NSError *e){
        if (r.URL) fin=r.URL.absoluteString;
        if (d) b=[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]?:@"";
        dispatch_semaphore_signal(sem);
    }];
    [t resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW,(int64_t)25*NSEC_PER_SEC));
    if (finalOut) *finalOut=fin;
    return b;
}
// Chuan hoa Object: link bai copy tu phone (share/p, story.php, permalink, reel, watch, fb.watch, /posts/...)
// -> ID Graph dung duoc. Khong phai URL -> giu nguyen (id so / {owner}_{post} / pfbid / path).
static NSString *extractObjectId(NSString *s){
    if (!s.length) return nil;
    NSString *sf=firstGroup(s,@"story_fbid=([0-9]+)"), *ow=firstGroup(s,@"[?&]id=([0-9]+)");
    if (sf && ow) return [NSString stringWithFormat:@"%@_%@",ow,sf];       // {owner}_{post}
    NSString *fb=firstGroup(s,@"fbid=([0-9]+)");         if (fb) return fb; // photo
    NSString *rl=firstGroup(s,@"/reel/([0-9]+)");        if (rl) return rl;
    NSString *vv=firstGroup(s,@"[?&]v=([0-9]+)");        if (vv) return vv; // watch?v=
    NSString *vd=firstGroup(s,@"/videos?/(?:[^/?]+/)?([0-9]+)"); if (vd) return vd;   // /videos/<slug>/<id> hoac /videos/<id>
    NSString *ps=firstGroup(s,@"/posts/(?:[^/?]+/)?([0-9]+)");   if (ps) return ps;   // /posts/<slug>/<id> (vanity+slug) hoac /posts/<id>
    NSString *pl=firstGroup(s,@"/permalink/([0-9]+)");   if (pl) return pl;           // groups/.../permalink/<id>
    NSString *js=firstGroup(s,@"\"story_fbid\":\"?([0-9]+)");
    NSString *jo=firstGroup(s,@"\"(?:actor_id|page_id|owner_id)\":\"?([0-9]+)");
    if (js && jo) return [NSString stringWithFormat:@"%@_%@",jo,js];
    NSString *tl=firstGroup(s,@"\"top_level_post_id\":\"?([0-9]+)"); if (tl) return tl;
    NSString *pi=firstGroup(s,@"\"post_id\":\"?([0-9]+)");           if (pi) return pi;
    // Profile/UID (CUOI cung -> post luon uu tien): profile.php?id= tren URL; vanity -> body co fb://profile/<uid>.
    NSString *uf=firstGroup(s,@"profile\\.php\\?id=([0-9]+)");       if (uf) return uf;
    NSString *fp=firstGroup(s,@"fb://profile/([0-9]+)");             if (fp) return fp;
    return nil;
}
static NSString *resolveObject(NSString *x){
    if (!x.length) return x;
    x=[x stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!x.length) return x;
    NSString *r1=extractObjectId(x); if (r1) return r1;        // parse THANG truoc gate URL: bat ca fb://profile/<uid>, profile.php, /posts, photo... (id so tran khong khop pattern nao nen vo hai)
    BOOL isURL=([x rangeOfString:@"http"].location!=NSNotFound)
            || ([x rangeOfString:@"facebook.com"].location!=NSNotFound)
            || ([x rangeOfString:@"fb.watch"].location!=NSNotFound);
    if (!isURL) return x;                      // id so / path thuan -> giu (canonicalId nang neu can)
    NSString *fin=nil; NSString *body=httpGetBody(x,&fin);     // share/pfbid: tai LOGGED-OUT roi parse
    NSString *r2=extractObjectId([NSString stringWithFormat:@"%@\n%@", fin?:@"", body?:@""]);
    return r2?:x;                              // khong resolve duoc -> tra nguyen de user thay
}
// Chuan hoa id so TRAN -> {owner}_{post}. FB chi cho WRITE (like/comment/react) tren dang {owner}_{post};
// id bai tran OK cho GET nhung 400 "does not exist/missing permissions" khi like/cmt (nhat la bai GROUP).
// GET /{id}?fields=id tra id day du. Non-numeric (path/edge/custom) hoac da co "_" -> giu nguyen.
static NSString *canonicalId(NSString *oid){
    if (!oid.length) return oid;
    if ([oid rangeOfString:@"_"].location!=NSNotFound) return oid;
    if ([oid rangeOfString:@"^[0-9]+$" options:NSRegularExpressionSearch].location==NSNotFound) return oid;
    NSString *b=fbCall(@"GET",[oid stringByAppendingString:@"?fields=id"],nil,NULL);
    return firstGroup(b,@"\"id\"\\s*:\\s*\"([0-9]+_[0-9]+)\"")?:oid;
}
// Link SACH de FB scrape tot nhat = facebook.com/<owner>/posts/<post>. Phone/share/fb.watch/m.* la redirect
// rut gon FB kho scrape -> post RONG. Resolve ve {owner}_{post} roi build /posts/ (va /permalink.php de retry).
static NSString *normFbDomain(NSString *s){
    if (!s.length) return s;
    for (NSString *m in @[@"m.facebook.com",@"web.facebook.com",@"mbasic.facebook.com",@"l.facebook.com"])
        s=[s stringByReplacingOccurrencesOfString:[@"://" stringByAppendingString:m] withString:@"://www.facebook.com"];
    return s;
}
// Tao danh sach URL www ung vien (tot nhat -> fallback) de share theo LADDER. Build dung DANG theo loai doi tuong:
//   group post -> /groups/{gid}/permalink/{post}/   | timeline post -> /{owner}/posts/{post} (+ permalink.php)
//   reel -> /reel/{id}   video -> /watch/?v={id}     | photo -> /photo.php?fbid={id}
// Shortlink (share/pfbid/fb.watch) tai LOGGED-OUT roi doc final+body de phan loai. KHONG BAO GIO reshare pfbid raw.
static NSArray<NSString*> *shareCandidates(NSString *link){
    NSString *x=[link stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!x.length) return @[];
    BOOL shortLink=([x rangeOfString:@"/share/"].location!=NSNotFound)||([x rangeOfString:@"pfbid"].location!=NSNotFound)||([x rangeOfString:@"fb.watch"].location!=NSNotFound);
    NSString *probe=x, *fin=nil;
    if (shortLink){ NSString *b=httpGetBody(x,&fin); probe=[NSString stringWithFormat:@"%@\n%@\n%@",fin?:@"",b?:@"",x]; }
    NSMutableArray *c=[NSMutableArray array];
    void(^add)(NSString*)=^(NSString *u){ if (u.length && ![c containsObject:u]) [c addObject:u]; };
    NSString *(^g)(NSString*)=^(NSString *pat){ return firstGroup(probe,pat); };
    NSString *gid=g(@"/groups/([0-9]+)"), *gpost=g(@"/permalink/([0-9]+)")?:g(@"multi_permalinks=([0-9]+)");
    if (gid && gpost) add([NSString stringWithFormat:@"https://www.facebook.com/groups/%@/permalink/%@/",gid,gpost]);
    NSArray *p=[canonicalId(resolveObject(x)) componentsSeparatedByString:@"_"];   // timeline post {owner}_{post}
    if (p.count==2 && [p[0] length] && [p[1] length]){
        add([NSString stringWithFormat:@"https://www.facebook.com/%@/posts/%@",p[0],p[1]]);
        add([NSString stringWithFormat:@"https://www.facebook.com/permalink.php?story_fbid=%@&id=%@",p[1],p[0]]);
    }
    NSString *reel=g(@"/reel/([0-9]+)"), *vid=g(@"[?&]v=([0-9]+)")?:g(@"/videos?/(?:[^/?]+/)?([0-9]+)"), *photo=g(@"fbid=([0-9]+)");
    if (reel)  add([NSString stringWithFormat:@"https://www.facebook.com/reel/%@",reel]);
    if (vid)   add([NSString stringWithFormat:@"https://www.facebook.com/watch/?v=%@",vid]);
    if (photo) add([NSString stringWithFormat:@"https://www.facebook.com/photo.php?fbid=%@",photo]);
    NSString *bare=g(@"\"top_level_post_id\":\"?([0-9]+)")?:g(@"\"post_id\":\"?([0-9]+)");
    if (bare)  add([NSString stringWithFormat:@"https://www.facebook.com/%@",bare]);
    if (!shortLink) add(normFbDomain(x));           // link thuong khong resolve duoc -> giu (shortlink thi bo, dung reshare raw)
    return c;
}

// Doc bai VUA tao: co attachments (link card) / shared_story = SHARE DUOC (co link); khong co = RONG (acc/link bi chan).
static BOOL postHasLink(NSString *pid, NSString **detailOut){
    NSInteger c=0;
    NSString *r=fbCall(@"GET",[NSString stringWithFormat:@"v19.0/%@?fields=type,status_type,attachments%%7Bmedia_type,title,unshimmed_url%%7D",pid],nil,&c);
    if (detailOut) *detailOut=[NSString stringWithFormat:@"[HTTP %ld] %@",(long)c,r?:@""];
    BOOL att=([r rangeOfString:@"\"attachments\"\\s*:\\s*\\{\\s*\"data\"\\s*:\\s*\\[\\s*\\{" options:NSRegularExpressionSearch].location!=NSNotFound);
    return att || ([r rangeOfString:@"shared_story"].location!=NSNotFound);
}
static NSString *postFeedLink(NSString *link, NSString *msg, NSString **pidOut){
    NSMutableDictionary *pr=[@{@"link":link} mutableCopy]; if (msg.length) pr[@"message"]=msg;
    NSInteger c=0; NSString *r=fbCall(@"POST",@"me/feed",pr,&c);
    if (pidOut) *pidOut=firstGroup(r,@"\"id\"\\s*:\\s*\"([0-9_]+)\"");
    return [NSString stringWithFormat:@"[HTTP %ld] %@",(long)c,r?:@""];
}
static void deletePost(NSString *pid){ if (pid.length){ NSInteger c=0; fbCall(@"DELETE",pid,nil,&c); } }

// Share + tu check CO LINK/RONG theo LADDER: thu lan luot tung dang URL ung vien, dang nao CO link preview -> GIU & dung;
// dang nao RONG -> xoa post rong, thu dang ke tiep. Het dang van rong = acc/link BI CHAN.
static NSString *shareAndCheck(NSString *link, NSString *msg){
    NSArray<NSString*> *cands=shareCandidates(link);
    if (!cands.count) cands=@[normFbDomain(link)?:link];
    NSMutableString *trail=[NSMutableString string]; NSString *lastDet=@"";
    for (NSString *u in cands){
        NSString *pid=nil, *post=postFeedLink(u,msg,&pid);
        if (!pid.length){ [trail appendFormat:@"• %@ → lỗi tạo post\n",u]; lastDet=post; continue; }
        NSString *det=nil;
        if (postHasLink(pid,&det))
            return [NSString stringWithFormat:@"✅ SHARE OK — có link preview\nlink→ %@\npost=%@\n%@\n%@",u,pid,post,det];
        lastDet=det?:@""; deletePost(pid);
        [trail appendFormat:@"• %@ → RỖNG (đã xoá)\n",u];
    }
    return [NSString stringWithFormat:@"❌ RỖNG mọi dạng link — acc/link BỊ CHẶN\n%@%@",trail,lastDet];
}

// Tai anh tu URL bang CHINH app (device-side) -> NSData. Chay ca URL LAN 192.168.* (device trong mang LAN)
// LAN URL FB-fetch (url=) KHONG duoc vi FB fetch server-side; tai o app roi multipart moi vao duoc.
static NSData *downloadImage(NSString *url, NSInteger *codeOut){
    NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    req.timeoutInterval=25;
    [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1" forHTTPHeaderField:@"User-Agent"];
    dispatch_semaphore_t sem=dispatch_semaphore_create(0);
    __block NSData *out=nil; __block NSInteger code=0;
    NSURLSessionDataTask *t=[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *d,NSURLResponse *r,NSError *e){
        if ([r isKindOfClass:[NSHTTPURLResponse class]]) code=((NSHTTPURLResponse*)r).statusCode;
        if (d.length) out=d;
        dispatch_semaphore_signal(sem);
    }];
    [t resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW,(int64_t)30*NSEC_PER_SEC));
    if (codeOut) *codeOut=code;
    return out;
}
// URL anh LAN mac dinh khi Up AVT khong truyen URL (server pinterest LAN tra anh ngau nhien).
#define DEFAULT_AVT_URL @"http://192.168.4.251:3001/pinterest/api/photos"
// Caption ngau nhien cho AVT (tranh FB chong trung noi dung); kem 1 so ngau nhien cho doc nhat.
static NSString *randomCaption(void){
    NSArray *caps=@[@"Ảnh mới nè 📸", @"Cập nhật avatar ✨", @"Thay hình chút nào 💫", @"Avatar mới 🌸",
                    @"Hình mới toanh 😍", @"Chút nắng cho ngày mới ☀️", @"Mới mẻ tí 🍃", @"Năng lượng tích cực 💐",
                    @"Góc nhỏ bình yên 🌿", @"Một ngày vui vẻ 🌈"];
    NSString *c=caps[arc4random_uniform((uint32_t)caps.count)];
    return [NSString stringWithFormat:@"%@ %u", c, (unsigned)(arc4random_uniform(9000)+1000)];
}
// Multipart upload bytes anh -> /me/photos?published=<...> ; tra body, *statusOut=code.
static NSString *fbUploadPhotoData(NSData *img, BOOL published, NSInteger *statusOut){
    if (!actToken().length) refreshToken();
    NSString *bd=[NSString stringWithFormat:@"----FBAVT%ld%u",(long)time(NULL),arc4random_uniform(999999)];
    NSMutableData *body=[NSMutableData data];
    void(^add)(NSString*)=^(NSString*s){ [body appendData:[s dataUsingEncoding:NSUTF8StringEncoding]]; };
    add([NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"source\"; filename=\"a.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n",bd]);
    [body appendData:img];
    add([NSString stringWithFormat:@"\r\n--%@--\r\n",bd]);
    NSString *url=[NSString stringWithFormat:@"https://b-graph.facebook.com/me/photos?published=%@",published?@"true":@"false"];
    NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    req.HTTPMethod=@"POST"; req.timeoutInterval=45;
    [req setValue:[NSString stringWithFormat:@"OAuth %@",actToken()] forHTTPHeaderField:@"Authorization"];
    [req setValue:fbUA() forHTTPHeaderField:@"User-Agent"];
    [req setValue:[NSString stringWithFormat:@"multipart/form-data; boundary=%@",bd] forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody=body;
    dispatch_semaphore_t sem=dispatch_semaphore_create(0);
    __block NSString *out=@""; __block NSInteger code=0;
    NSURLSessionDataTask *t=[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *d,NSURLResponse *r,NSError *e){
        if ([r isKindOfClass:[NSHTTPURLResponse class]]) code=((NSHTTPURLResponse*)r).statusCode;
        if (e){ out=[NSString stringWithFormat:@"ERR: %@",e.localizedDescription]; code=-1; }
        else out=[[NSString alloc] initWithData:(d?:[NSData data]) encoding:NSUTF8StringEncoding]?:@"(bin)";
        dispatch_semaphore_signal(sem);
    }];
    [t resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW,(int64_t)50*NSEC_PER_SEC));
    if (statusOut) *statusOut=code;
    return out;
}

// ============================================================================
// PHAN 2.5: TDTT (Trao Doi Tuong Tac) API client + helper farm job (native, port tu FARM_TDTT_API.lua)
// Token TDTT KHONG hardcode: user dan 1 lan o Farm page, luu NSUserDefaults (key tdtt_token).
// ============================================================================
#define TDTT_BASE   @"https://public.traodoituongtac.com"
#define TDTT_VER    @"public_ver_1"
// CHI xin tuong tac CHAY DUOC bang page token REST: 6 reaction co dien + like + follow.
// BO commentfb (page comment bai nguoi khac -> 403) + care (#200, chi GUI/GraphQL doc_id).
#define TDTT_FIELDS @"like_all,love_all,haha_all,wow_all,sad_all,angry_all,follow_all"

static void setTdttToken(NSString *t){ [[NSUserDefaults standardUserDefaults] setObject:(t?:@"") forKey:@"tdtt_token"]; }
// Tra token da chuan hoa: tu them "Bearer " neu user dan thieu (thieu prefix = TDTT tra code=UNAUTHORIZED du HTTP 200).
static NSString *tdttToken(void){
    NSString *t=[[[NSUserDefaults standardUserDefaults] stringForKey:@"tdtt_token"]?:@"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (t.length && ![t.lowercaseString hasPrefix:@"bearer "]) t=[@"Bearer " stringByAppendingString:t];
    return t;
}

// POST/GET JSON toi TDTT. auth = header Authorization (vd "Bearer xxx|yyy"). Tra NSDictionary parse (nil loi). *codeOut=HTTP.
static NSDictionary *tdttCall(NSString *method, NSString *path, NSDictionary *bodyObj, NSString *auth, NSInteger *codeOut){
    NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:[TDTT_BASE stringByAppendingString:path]]];
    req.HTTPMethod=method; req.timeoutInterval=30;
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [req setValue:(auth?:@"")        forHTTPHeaderField:@"Authorization"];
    [req setValue:TDTT_VER           forHTTPHeaderField:@"x-api-version"];
    if (bodyObj){ req.HTTPBody=[NSJSONSerialization dataWithJSONObject:bodyObj options:0 error:nil]; }
    dispatch_semaphore_t sem=dispatch_semaphore_create(0);
    __block NSDictionary *out=nil; __block NSInteger code=0;
    NSURLSessionDataTask *t=[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data,NSURLResponse *resp,NSError *err){
        if ([resp isKindOfClass:[NSHTTPURLResponse class]]) code=((NSHTTPURLResponse*)resp).statusCode;
        if (!err && data.length){ id o=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]; if ([o isKindOfClass:[NSDictionary class]]) out=o; }
        dispatch_semaphore_signal(sem);
    }];
    [t resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW,(int64_t)35*NSEC_PER_SEC));
    if (codeOut) *codeOut=code;
    return out;
}
static NSString *farmStr(id v){
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v isKindOfClass:[NSNumber class]]) return [v stringValue];
    return @"";
}
// UID acc chinh (profile dang login) de farm bang chinh acc: cookie c_user truoc, fallback me?fields=id.
static NSString *farmSelfUid(void){
    NSString *u=cuserFromCookie(gCookie);
    if (u.length) return u;
    NSString *saved=gActToken; gActToken=gToken;
    NSInteger c=0; NSString *r=fbCall(@"GET",@"me?fields=id",nil,&c);
    gActToken=saved;
    return firstGroup(r,@"\"id\"\\s*:\\s*\"?([0-9]+)")?:@"";
}
// Bo hau to _all/_thailand/_us/_cmt -> action goc (commentfb|comment|like|love|care|haha|wow|sad|angry|follow|share)
static NSString *farmBaseAction(NSString *a){
    NSString *s=a?:@""; NSArray *suf=@[@"_all",@"_thailand",@"_us",@"_cmt"]; BOOL ch=YES;
    while (ch){ ch=NO; for (NSString *x in suf) if ([s hasSuffix:x]){ s=[s substringToIndex:s.length-x.length]; ch=YES; } }
    return s;
}
static NSString *farmJobText(NSDictionary *job){
    for (NSString *k in @[@"job_info",@"content",@"comment",@"text",@"message"]){ id v=job[k]; if ([v isKindOfClass:[NSString class]]&&[v length]) return v; }
    static NSArray *CMT; static dispatch_once_t o; dispatch_once(&o,^{ CMT=@[@"Hay qua",@"Dep qua",@"Tuyet voi",@"Qua dinh",@"Ung ho ban",@"Thich qua",@"Qua hay",@"Xuat sac",@"Qua tuyet",@"Chat luong",@"Qua ok luon",@"Rat hay",@"Qua chat"]; });
    return CMT[arc4random_uniform((uint32_t)CMT.count)];
}
// ===== Tu khoa CASINO/co bac — SUA THU CONG tren app (luu NSUserDefaults "casino_kw", moi dong 1 tu). =====
// Trong = dung danh sach mac dinh. User go tu nhien (co dau/khoang trang) van khop vi chuan hoa ca 2 phia.
static NSArray *casinoDefaultKW(void){   // dang CO DAU de doc; khop giong het vi casinoNorm() chuan hoa 2 phia
    static NSArray *KW; static dispatch_once_t o; dispatch_once(&o,^{ KW=@[
        @"nổ hũ",@"tài xỉu",@"xóc đĩa",@"cá cược",@"nhà cái",@"lô đề",@"đánh bài",@"game bài",@"đánh lô",@"đánh đề",
        @"đổi thưởng",@"soi cầu",@"kèo nhà cái",@"bầu cua",@"slot game",@"quay hũ",@"nạp thẻ",@"nạp rút",
        @"sunwin",@"hit club",@"b52 club",@"rikvip",@"go88",@"iwin",@"jun88",@"fun88",@"789bet",@"78win",
        @"new88",@"sv388",@"debet",@"f8bet",@"sodo66",@"kubet",@"tỷ phú 88",@"may88",@"vn88",@"shbet",
        @"8xbet",@"mu88",@"qh88",@"fb88",@"33win",@"hi88",@"win79",@"lucky88",@"nbet",@"789 club"
    ]; });
    return KW;
}
static NSString *casinoDefaultText(void){ return [casinoDefaultKW() componentsJoinedByString:@"\n"]; }
static void setCasinoKW(NSString *t){ [[NSUserDefaults standardUserDefaults] setObject:(t?:@"") forKey:@"casino_kw"]; }
static NSString *casinoKWText(void){   // text hien trong editor: list user (neu co) hoac mac dinh
    NSString *u=[[NSUserDefaults standardUserDefaults] stringForKey:@"casino_kw"];
    return ([u isKindOfClass:[NSString class]] && [u stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length) ? u : casinoDefaultText();
}
// Gap ky tu ve dang thuong: NFKD (gap font/in dam 𝐍/Ｎ/ⓝ.. -> n, fullwidth, ligature) + thuong hoa + d->d + bo dau.
// GIU ky tu (chua bo punctuation) de con check "t.me/". -> bo qua in dam / HOA thuong / dau het.
static NSString *casinoFold(NSString *s){
    NSMutableString *m=[[[s?:@"" decomposedStringWithCompatibilityMapping] lowercaseString] mutableCopy];
    [m replaceOccurrencesOfString:@"đ" withString:@"d" options:0 range:NSMakeRange(0,m.length)];
    CFStringTransform((__bridge CFMutableStringRef)m, NULL, kCFStringTransformStripCombiningMarks, false);
    return m;
}
// Flat de so khop keyword: fold xong bo moi ky tu khong alnum -> 1 chuoi lien ("nổ hũ"/"n o h u"/"𝐍𝐎̂̉𝐇𝐔̃" deu -> nohu).
static NSString *casinoNorm(NSString *s){
    return [[casinoFold(s) componentsSeparatedByCharactersInSet:[[NSCharacterSet alphanumericCharacterSet] invertedSet]] componentsJoinedByString:@""];
}
// Tu khoa (user/mac dinh) da chuan hoa. Cache theo chuoi raw -> sua trong app la cap nhat ngay, khong can build lai.
static NSArray *casinoNormKW(void){
    static NSString *lastRaw=nil; static NSArray *cache=nil;
    @synchronized(@"ckw"){
        NSString *raw=casinoKWText();
        if (cache && [raw isEqualToString:lastRaw]) return cache;
        NSMutableArray *out=[NSMutableArray array];
        for (NSString *line in [raw componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]])
            for (NSString *tok in [line componentsSeparatedByString:@","]){ NSString *n=casinoNorm(tok); if (n.length>=2) [out addObject:n]; }
        lastRaw=[raw copy]; cache=[out copy];
        return cache;
    }
}
static BOOL farmTextIsCasino(NSString *s){
    if (![s isKindOfClass:[NSString class]] || !s.length) return NO;
    NSString *fold=casinoFold(s);                                        // da gap in dam/HOA thuong/dau
    if ([fold rangeOfString:@"t.me/"].location!=NSNotFound) return YES;   // telegram luon chan (keyword flat khong giu dau /)
    NSString *flat=[[fold componentsSeparatedByCharactersInSet:[[NSCharacterSet alphanumericCharacterSet] invertedSet]] componentsJoinedByString:@""];
    for (NSString *k in casinoNormKW()) if ([flat rangeOfString:k].location!=NSNotFound) return YES;
    return NO;
}
static NSString *farmBareId(NSDictionary *job){
    id oid=job[@"object_id"]; if ([oid isKindOfClass:[NSString class]]&&[oid length]) return oid;
    id lnk=job[@"link"];      if ([lnk isKindOfClass:[NSString class]]&&[lnk length]) return lnk;
    NSString *full=[job[@"full_link"] isKindOfClass:[NSString class]]?job[@"full_link"]:@"";
    for (NSString *pat in @[@"story_fbid=([0-9]+)",@"fbid=([0-9]+)",@"/permalink/([0-9]+)",@"/posts/([0-9]+)",@"/reels?/([0-9]+)",@"([0-9]{8,})"]){ NSString *g=firstGroup(full,pat); if (g.length) return g; }
    return nil;
}
// Bai group -> composite gid_pid (cho /likes an khi la thanh vien); con lai -> bare id.
static NSString *farmJobObject(NSDictionary *job){
    NSString *full=[job[@"full_link"] isKindOfClass:[NSString class]]?job[@"full_link"]:@"";
    NSString *gid=firstGroup(full,@"/groups/([0-9]+)/permalink/[0-9]+");
    NSString *pid=firstGroup(full,@"/groups/[0-9]+/permalink/([0-9]+)");
    if (!gid.length){ gid=firstGroup(full,@"/groups/([0-9]+)/posts/[0-9]+"); pid=firstGroup(full,@"/groups/[0-9]+/posts/([0-9]+)"); }
    if (gid.length&&pid.length) return [NSString stringWithFormat:@"%@_%@",gid,pid];
    return farmBareId(job);
}
static NSString *farmFollowTarget(NSDictionary *job){
    NSString *as=farmStr(job[@"author_id"]);
    if (as.length && ![as isEqualToString:@"null"]) return as;
    NSString *full=[job[@"full_link"] isKindOfClass:[NSString class]]?job[@"full_link"]:@"";
    NSString *g=firstGroup(full,@"profile\\.php\\?id=([0-9]+)"); if (g.length) return g;
    g=firstGroup(full,@"facebook\\.com/([0-9]+)"); if (g.length) return g;
    return farmBareId(job);
}
static BOOL farmRespOK(NSInteger code, NSString *res){
    if (code!=200) return NO;
    NSString *t=[res stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([t isEqualToString:@"true"]) return YES;
    if ([res rangeOfString:@"\"id\""].location!=NSNotFound) return YES;
    if ([res rangeOfString:@"\"success\""].location!=NSNotFound && [res rangeOfString:@"true"].location!=NSNotFound) return YES;
    if ([res rangeOfString:@"\"post_id\""].location!=NSNotFound) return YES;
    return NO;
}
static BOOL farmRespDie(NSString *res){
    NSString *s=res.lowercaseString;
    return [s rangeOfString:@"does not exist"].location!=NSNotFound || [s rangeOfString:@"cannot be loaded"].location!=NSNotFound || [s rangeOfString:@"deleted"].location!=NSNotFound;
}
// Doc body loi FB (JSON {"error":{message,code,error_subcode}}) -> 1 cau tieng Viet ngan de doc tren log. "" neu khong ro.
static NSString *farmErrReason(NSString *res){
    if (![res isKindOfClass:[NSString class]] || !res.length) return @"";
    id o=[NSJSONSerialization JSONObjectWithData:([res dataUsingEncoding:NSUTF8StringEncoding]?:[NSData data]) options:0 error:nil];
    NSDictionary *e=([o isKindOfClass:[NSDictionary class]]&&[o[@"error"] isKindOfClass:[NSDictionary class]])?o[@"error"]:nil;
    NSString *msg=[e[@"message"] isKindOfClass:[NSString class]]?e[@"message"]:@"";
    NSString *low=(msg.length?msg:res).lowercaseString;
    if ([low rangeOfString:@"does not exist"].location!=NSNotFound||[low rangeOfString:@"cannot be loaded"].location!=NSNotFound||[low rangeOfString:@"deleted"].location!=NSNotFound) return @"object đã xoá/không còn (job die)";
    NSInteger code=[e[@"code"] isKindOfClass:[NSNumber class]]?[e[@"code"] integerValue]:0;
    switch (code){
        case 190: return @"token hết hạn/sai — làm mới token";
        case 341: return @"giới hạn tần suất — làm quá nhanh, nghỉ rồi thử lại";
        case 368: return @"acc bị CHẶN hành động tạm (spam block)";
        case 506: return @"trùng — nội dung vừa đăng rồi";
        case 10: case 200: return @"thiếu quyền trên object/page";
        case 100: return @"tham số sai / object không hợp lệ";
        case 1: case 2:   return @"FB trục trặc tạm thời — thử lại";
    }
    return msg.length?(msg.length>60?[[msg substringToIndex:60] stringByAppendingString:@"…"]:msg):@"";
}
// ============================================================================
// PHAN 2.6: NVC (Nhiem Vu Cheo - nhiemvucheo.com) API client
// Token NVC KHONG hardcode: user dan o Farm page, luu NSUserDefaults (key nvc_token).
// ============================================================================
#define NVC_BASE @"https://nhiemvucheo.com/api/v1/account"

static void setNvcToken(NSString *t){ [[NSUserDefaults standardUserDefaults] setObject:(t?:@"") forKey:@"nvc_token"]; }
static NSString *nvcToken(void){
    NSString *t=[[[NSUserDefaults standardUserDefaults] stringForKey:@"nvc_token"]?:@"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (t.length && ![t hasPrefix:@"Bearer "] && ![t hasPrefix:@"bearer "]) t=[@"Bearer " stringByAppendingString:t];
    return t;
}

static NSDictionary *nvcCall(NSString *method, NSString *path, NSDictionary *bodyObj, NSString *auth, NSInteger *codeOut){
    NSString *url=[NVC_BASE stringByAppendingString:path];
    NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    req.HTTPMethod=method; req.timeoutInterval=35;
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [req setValue:(auth?:@"") forHTTPHeaderField:@"Authorization"];
    if (bodyObj) req.HTTPBody=[NSJSONSerialization dataWithJSONObject:bodyObj options:0 error:nil];
    dispatch_semaphore_t sem=dispatch_semaphore_create(0);
    __block NSDictionary *out=nil; __block NSInteger code=0;
    NSURLSessionDataTask *t=[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data,NSURLResponse *resp,NSError *err){
        if ([resp isKindOfClass:[NSHTTPURLResponse class]]) code=((NSHTTPURLResponse*)resp).statusCode;
        if (!err && data.length){ id o=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]; if ([o isKindOfClass:[NSDictionary class]]) out=o; }
        dispatch_semaphore_signal(sem);
    }];
    [t resume]; dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW,(int64_t)40*NSEC_PER_SEC));
    if (codeOut) *codeOut=code; return out;
}

// NVC GET voi query string
static NSDictionary *nvcGet(NSString *path, NSDictionary *params, NSString *auth, NSInteger *codeOut){
    NSMutableString *url=[NSMutableString stringWithString:[NVC_BASE stringByAppendingString:path]];
    if (params.count){
        [url appendString:@"?"]; NSInteger i=0;
        for (NSString *k in params){ if (i++) [url appendString:@"&"]; [url appendFormat:@"%@=%@",k,[params[k] stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]]]; }
    }
    NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    req.HTTPMethod=@"GET"; req.timeoutInterval=35;
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [req setValue:(auth?:@"") forHTTPHeaderField:@"Authorization"];
    dispatch_semaphore_t sem=dispatch_semaphore_create(0);
    __block NSDictionary *out=nil; __block NSInteger code=0;
    NSURLSessionDataTask *t=[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data,NSURLResponse *resp,NSError *err){
        if ([resp isKindOfClass:[NSHTTPURLResponse class]]) code=((NSHTTPURLResponse*)resp).statusCode;
        if (!err && data.length){ id o=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]; if ([o isKindOfClass:[NSDictionary class]]) out=o; }
        dispatch_semaphore_signal(sem);
    }];
    [t resume]; dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW,(int64_t)40*NSEC_PER_SEC));
    if (codeOut) *codeOut=code; return out;
}

// Map TDTT fields (like_all,love_all...) → NVC category+reaction
static void nvcFieldsToParams(NSString *fields, NSMutableString *cats, NSMutableString *reacts){
    NSMutableSet *sc=[NSMutableSet set], *sr=[NSMutableSet set];
    NSSet *REACT=[NSSet setWithArray:@[@"like",@"love",@"care",@"haha",@"wow",@"sad",@"angry"]];
    for (NSString *tok in [fields componentsSeparatedByString:@","]){
        NSString *base=farmBaseAction(tok);
        if ([base isEqualToString:@"commentfb"]||[base isEqualToString:@"comment"]){ [sc addObject:@"comment"]; }
        else if ([base isEqualToString:@"follow"]){ [sc addObject:@"follow"]; [sc addObject:@"join"]; }
        else if ([base isEqualToString:@"share"]){ [sc addObject:@"share"]; }
        else if ([REACT containsObject:base]){ [sc addObject:@"reaction"]; [sr addObject:base]; }
    }
    if (!sc.count) [sc addObjectsFromArray:@[@"reaction",@"comment",@"follow"]];
    [cats appendString:[[sc allObjects] componentsJoinedByString:@","]];
    [reacts appendString:[[sr allObjects] componentsJoinedByString:@","]];
}

// NVC get-jobs: GET /jobs → normalize job shape (giong TDTT)
static NSArray *nvcGetJobs(NSString *uid, NSString *fields, NSString *auth, NSString **outStatus, BOOL *outBatch){
    NSMutableString *cats=[NSMutableString string], *reacts=[NSMutableString string];
    nvcFieldsToParams(fields, cats, reacts);
    NSMutableDictionary *p=[NSMutableDictionary dictionaryWithDictionary:@{@"uid":uid, @"category":cats, @"limit":@"15", @"wait":@"20"}];
    if (reacts.length) p[@"reaction"]=reacts;
    NSInteger code=0;
    NSDictionary *resp=nvcGet(@"/jobs", p, auth, &code);
    if (!resp){ if (outStatus) *outStatus=@"ERROR"; return nil; }
    if ([resp[@"success"] isEqual:@YES] && [resp[@"data"] isKindOfClass:[NSDictionary class]]){
        NSDictionary *d=resp[@"data"];
        if (outBatch) *outBatch=[d[@"batchRequired"] isEqual:@YES];
        NSArray *raw=d[@"jobs"];
        if ([raw isKindOfClass:[NSArray class]] && raw.count>0){
            NSMutableArray *jobs=[NSMutableArray array];
            for (NSDictionary *j in raw){
                if (![j isKindOfClass:[NSDictionary class]]) continue;
                NSString *cat=farmStr(j[@"category"]); NSString *action=cat;
                if ([cat isEqualToString:@"reaction"]){ action=[farmStr(j[@"reaction"]) lowercaseString]; if (!action.length) action=@"like"; }
                else if ([cat isEqualToString:@"comment"]) action=@"commentfb";
                else if ([cat isEqualToString:@"join"]) action=@"join";
                else if ([cat isEqualToString:@"review"]) action=@"like";
                NSString *url=farmStr(j[@"jobUrl"]);
                NSString *obj=farmStr(j[@"postId"]);
                if (!obj.length) obj=firstGroup(url,@"story_fbid=([0-9]+)")?:firstGroup(url,@"fbid=([0-9]+)")?:firstGroup(url,@"/permalink/([0-9]+)")?:firstGroup(url,@"/posts/([0-9]+)")?:firstGroup(url,@"([0-9]{8,})")?:@"";
                [jobs addObject:@{
                    @"job_id":farmStr(j[@"job"]),
                    @"action":action, @"object_id":obj,
                    @"link":url, @"full_link":url,
                    @"job_info":farmStr(j[@"comment"]),
                    @"author_id":farmStr(j[@"targetUid"]),
                    @"_nvc_job":farmStr(j[@"job"]),
                    @"_nvc_cat":cat,
                    @"_nvc_react":farmStr(j[@"reaction"]),
                    @"_nvc_cpos":j[@"commentPos"]?:@0,
                    @"_source":@"NVC"
                }];
            }
            if (outStatus) *outStatus=@"OK"; return jobs;
        }
        NSString *stop=farmStr(d[@"stopReason"]);
        if ([stop isEqualToString:@"NO_CLAIMABLE_TASKS"]||[stop isEqualToString:@"USER_PENDING_LIMIT"]){ if (outStatus) *outStatus=@"NO_JOB"; return nil; }
        if ([stop isEqualToString:@"RELOAD_GAP"]){ if (outStatus) *outStatus=@"RATE_LIMITED"; return nil; }
        if ([stop isEqualToString:@"ACCOUNT_NOT_ELIGIBLE"]){ if (outStatus) *outStatus=@"RECHECK"; return nil; }
        if (outStatus) *outStatus=@"NO_JOB"; return nil;
    }
    if (outStatus) *outStatus=@"ERROR"; return nil;
}

// Build 1 item dict cho /jobs/complete (KHONG gui, chi tao).
static NSDictionary *nvcBuildItem(NSDictionary *job, NSString *uid){
    NSString *jobId=farmStr(job[@"_nvc_job"]); if (!jobId.length) jobId=farmStr(job[@"job_id"]);
    NSMutableDictionary *item=[@{@"uid":uid, @"job":jobId} mutableCopy];
    NSString *cat=farmStr(job[@"_nvc_cat"]);
    if ([cat isEqualToString:@"reaction"]){
        NSString *r=farmStr(job[@"_nvc_react"]);
        item[@"reaction"]=(r.length?[r uppercaseString]:@"LIKE");
    } else if ([cat isEqualToString:@"comment"]||[cat isEqualToString:@"review"]){
        item[@"commentPos"]=job[@"_nvc_cpos"]?:@0;
    }
    return item;
}
// Gui batch complete (1 call tat ca items). Retry 1 lan khi 503 COMPLETE_BUSY. Tra YES=thanh cong.
static BOOL nvcFlushBatch(NSArray *items, NSString *auth){
    if (!items.count) return YES;
    for (int attempt=0; attempt<2; attempt++){
        NSInteger rc=0;
        NSDictionary *r=nvcCall(@"POST",@"/jobs/complete",@{@"items":items},auth,&rc);
        if (rc==200) return YES;
        if (rc==503){ [NSThread sleepForTimeInterval:5]; continue; }
        NSLog(@"[NVC] flush batch HTTP %ld — %@",(long)rc,r);
        return NO;
    }
    return NO;
}
// NVC report 1 job: complete (ok) hoac skip (!ok). Tra YES neu server chap nhan.
static BOOL nvcReport(BOOL ok, NSDictionary *job, NSString *uid, NSString *auth){
    if (ok){
        NSInteger rc=0;
        NSDictionary *r=nvcCall(@"POST",@"/jobs/complete",@{@"items":@[nvcBuildItem(job,uid)]},auth,&rc);
        if (rc==200) return YES;
        if (rc==503){ [NSThread sleepForTimeInterval:5]; r=nvcCall(@"POST",@"/jobs/complete",@{@"items":@[nvcBuildItem(job,uid)]},auth,&rc); }
        NSLog(@"[NVC] report HTTP %ld — %@",(long)rc,r);
        return rc==200;
    } else {
        NSString *jobId=farmStr(job[@"_nvc_job"]); if (!jobId.length) jobId=farmStr(job[@"job_id"]);
        nvcCall(@"POST",@"/jobs/skip",@{@"uid":uid,@"job":jobId},auth,NULL);
        return YES;
    }
}

// co de FarmVC (nut Dung) ngat vong farm dang chay o background.
static volatile BOOL gFarmStop=NO, gFarmRunning=NO;
static UIBackgroundTaskIdentifier gBgTaskId=0;

// ============================================================================
// PHAN 3: HTTP server 127.0.0.1:9090 (JSON) + audio keepalive (port RIENG, tranh dung 46980 cua tweak cu)
// ============================================================================
static NSString *jsonStr(id obj){
    NSData *jd=[NSJSONSerialization dataWithJSONObject:obj options:0 error:nil];
    return jd?[[NSString alloc] initWithData:jd encoding:NSUTF8StringEncoding]:@"{}";
}
// Lay 1 query param (?key=val&...) tu path, da percent-decode. Rong neu khong co.
static NSString *queryParam(NSString *path, NSString *key){
    NSRange q=[path rangeOfString:[key stringByAppendingString:@"="]];
    if (q.location==NSNotFound) return @"";
    NSString *v=[path substringFromIndex:q.location+key.length+1];
    NSRange amp=[v rangeOfString:@"&"]; if (amp.location!=NSNotFound) v=[v substringToIndex:amp.location];
    return [v stringByRemovingPercentEncoding]?:v;
}
// Up AVT DUNG CHUNG (UI doUploadAvt / doAvtPage + HTTP /avt): tai anh -> /me/photos?published=false
// -> photo_id -> /me/picture photo=<id> caption=<cap>. url rong/khong http -> anh LAN mac dinh;
// caption rong -> random. Dung actToken() hien hanh (page avatar: set gActToken=page token TRUOC khi goi).
// Tra NSDictionary {ok, step, bytes, photo_id, caption, up_code, set_code, resp...}.
static NSDictionary *avtUploadResult(NSString *url, NSString *caption){
    NSString *src=[url hasPrefix:@"http"]?url:DEFAULT_AVT_URL;
    NSString *cap=caption.length?caption:randomCaption();
    NSInteger dc=0; NSData *img=downloadImage(src,&dc);
    if (img.length<500) return @{@"ok":@NO,@"step":@"download",@"dl_code":@(dc),@"bytes":@(img.length),@"url":src,@"caption":cap};
    NSInteger c1=0; NSString *r1=fbUploadPhotoData(img,NO,&c1);
    NSString *pid=firstGroup(r1,@"\"id\"\\s*:\\s*\"([0-9]+)\"");
    if (!pid.length) return @{@"ok":@NO,@"step":@"photos",@"up_code":@(c1),@"bytes":@(img.length),@"caption":cap,@"resp":(r1?:@"")};
    NSInteger c2=0; NSString *r2=fbCall(@"POST",@"me/picture",@{@"photo":pid,@"caption":cap},&c2);
    return @{@"ok":@(c2==200),@"step":@"done",@"bytes":@(img.length),@"photo_id":pid,@"caption":cap,@"up_code":@(c1),@"set_code":@(c2),@"resp":(r2?:@"")};
}
static NSString *avtUploadJSON(NSString *url, NSString *caption){ return jsonStr(avtUploadResult(url,caption)); }
// Format ket qua avtUploadResult thanh text hien UI (dung chung acc + page).
static NSString *avtResultText(NSString *title, NSDictionary *r){
    NSString *step=r[@"step"];
    if ([step isEqualToString:@"download"])
        return [NSString stringWithFormat:@"%@\n❌ Tải ảnh FAIL [HTTP %@] (%@ bytes)\n%@\n(kiểm URL / mạng LAN có tới không)", title, r[@"dl_code"], r[@"bytes"], r[@"url"]];
    if ([step isEqualToString:@"photos"])
        return [NSString stringWithFormat:@"%@\n(tải %@ bytes OK)\n❌ /me/photos FAIL [HTTP %@]\n%@", title, r[@"bytes"], r[@"up_code"], r[@"resp"]];
    return [NSString stringWithFormat:@"%@ (tải %@ bytes)\nphoto_id=%@ [HTTP %@]\nset /me/picture [HTTP %@]\ncaption: %@\n%@\n\n=> %@",
        title, r[@"bytes"], r[@"photo_id"], r[@"up_code"], r[@"set_code"], r[@"caption"], r[@"resp"], [r[@"ok"] boolValue]?@"✅ Đã set avatar":@"❌ Set thất bại"];
}
// /avt?url=<img>&caption=<cap> (ca 2 optional) -> up avatar, tra JSON ket qua.
static NSString *buildAvt(NSString *path){ return avtUploadJSON(queryParam(path,@"url"), queryParam(path,@"caption")); }
static NSString *buildJSON(void){
    loadCookieToken(NO);        // throttle 15s, KHONG reset gActToken (page token giu nguyen khi farm poll)
    NSString *all=(gCookie.length||gToken.length)?[NSString stringWithFormat:@"%@|%@",gCookie,gToken]:@"";
    NSDictionary *o=@{ @"cookie":gCookie?:@"", @"token":gToken?:@"", @"all_cookie_token":all };
    return jsonStr(o);
}
// Messenger: cookie doc tu file (binarycookies giong FB), token EAAAAA lay tu keychain theo c_user
// cua Messenger (keychainToken loc prefix EAAAAA -> chi token first-party, bo token Messenger EAAG scope hep).
static NSString *buildMessengerJSON(void){
    NSString *c=famContainer(@"com.facebook.Messenger");
    NSString *cookie=c?readCookies([c stringByAppendingPathComponent:@"Library/Cookies/Cookies.binarycookies"]):@"";
    NSString *tok=trimZDZD(keychainToken(cuserFromCookie(cookie))?:@"");
    NSString *all=(cookie.length||tok.length)?[NSString stringWithFormat:@"%@|%@",cookie,tok]:@"";
    NSDictionary *o=@{ @"uid":cuserFromCookie(cookie)?:@"", @"cookie":cookie?:@"", @"token":tok?:@"", @"all_cookie_token":all };
    return jsonStr(o);
}
// Chan doan: xem FarmKit doc duoc nhung keychain item nao (Messenger token co reachable khong).
static NSString *buildKCDump(void){
    NSString *mc=famContainer(@"com.facebook.Messenger");
    NSString *cookie=mc?readCookies([mc stringByAppendingPathComponent:@"Library/Cookies/Cookies.binarycookies"]):@"";
    NSString *tok=nil; NSString *dump=keychainDumpAndToken(cuserFromCookie(cookie),&tok);
    NSDictionary *o=@{ @"msgr_uid":cuserFromCookie(cookie)?:@"", @"msgr_token":tok?:@"", @"dump":dump?:@"" };
    return jsonStr(o);
}
// /resolve?x=<link> -> resolve link (share/pfbid/profile/post...) ve id. Page NPE share link -> PROFILE uid cong khai
// (vd /share/... -> 61597350982835). Logged-out (httpGetBody khong cookie). canonicalId chuan hoa bai group {owner}_{post}.
static NSString *buildResolve(NSString *path){
    NSString *x=queryParam(path,@"x");
    NSString *rid = x.length ? canonicalId(resolveObject(x)) : @"";
    return jsonStr(@{ @"input":x?:@"", @"id":rid?:@"" });
}
// Lay danh sach page acc dang quan tri (GET me/accounts, ep acc token, luu/khoi phuc gActToken).
// Tra NSArray cac dict page (id,name,access_token[,category]). Dung chung: /pages + pagesRotateResult.
static NSArray *fetchMyPages(NSString *fields){
    NSString *savedAct=gActToken; gActToken=gToken;
    NSInteger ac=0; NSString *ar=fbCall(@"GET",[NSString stringWithFormat:@"me/accounts?fields=%@",fields.length?fields:@"id,name,access_token"],nil,&ac);
    gActToken=savedAct;
    NSMutableArray *ps=[NSMutableArray array];
    NSData *jd=[ar dataUsingEncoding:NSUTF8StringEncoding];
    id o=jd?[NSJSONSerialization JSONObjectWithData:jd options:0 error:nil]:nil;
    id data=[o isKindOfClass:[NSDictionary class]]?o[@"data"]:nil;
    if ([data isKindOfClass:[NSArray class]]) for (id p in data){ if ([p isKindOfClass:[NSDictionary class]]) [ps addObject:p]; }
    return ps;
}
// /pages: liet ke page acc dang quan tri. Tra {ok,total,pages:[{id,name,category,access_token}]}.
static NSString *buildPages(void){
    NSArray *ps=fetchMyPages(@"id,name,access_token,category");
    return jsonStr(@{ @"ok":@(ps.count>0), @"total":@(ps.count), @"pages":ps });
}
// Like/Follow XOAY VONG DUNG CHUNG (UI rotateAll: + HTTP /likeall /followall):
// moi page acc dang quan tu POST {obj}{edge} (edge=/likes hoac /subscribers). pages=nil -> tu GET
// me/accounts (acc token). Resolve+canonicalId object 1 LAN (page[0] token). Luu/khoi phuc gActToken.
// Tra {ok,edge,object,resolved,total,ok_count,pages:[{name,id,code,ok,resp}]}.
static NSDictionary *pagesRotateResult(NSArray *pages, NSString *rawObj, NSString *edge){
    NSString *savedAct=gActToken;
    NSString *raw=[(rawObj?:@"") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!raw.length) return @{@"ok":@NO,@"error":@"empty_object",@"edge":edge};
    if (!pages.count){                                  // chua co -> GET me/accounts (chi giu page co access_token)
        NSMutableArray *ps=[NSMutableArray array];
        for (NSDictionary *p in fetchMyPages(@"id,name,access_token")) if (p[@"access_token"]) [ps addObject:p];
        pages=ps;
    }
    if (!pages.count){ gActToken=savedAct; return @{@"ok":@NO,@"error":@"no_pages",@"edge":edge}; }
    gActToken=pages[0][@"access_token"];                 // resolveObject logged-out; canonicalId GET bang page token
    NSString *oid=canonicalId(resolveObject(raw));
    NSString *path=[oid stringByAppendingString:edge];
    NSMutableArray *rows=[NSMutableArray array]; NSInteger okc=0;
    for (NSDictionary *p in pages){
        gActToken=p[@"access_token"];
        NSInteger code=0; NSString *res=fbCall(@"POST",path,nil,&code);
        BOOL ok=(code==200 && res && [res rangeOfString:@"true"].location!=NSNotFound);
        if (ok) okc++;
        [rows addObject:@{@"name":(p[@"name"]?:@"?"),@"id":(p[@"id"]?:@""),@"code":@(code),@"ok":@(ok),
                          @"resp":(res.length>120?[res substringToIndex:120]:(res?:@""))}];
        [NSThread sleepForTimeInterval:0.4];
    }
    gActToken=savedAct;
    return @{@"ok":@(okc>0),@"edge":edge,@"object":raw,@"resolved":oid,
             @"total":@(pages.count),@"ok_count":@(okc),@"pages":rows};
}
static NSString *pagesRotateJSON(NSString *rawObj, NSString *edge){ return jsonStr(pagesRotateResult(nil,rawObj,edge)); }
static NSString *buildLikeAll(NSString *path){ return pagesRotateJSON(queryParam(path,@"obj"), @"/likes"); }
static NSString *buildFollowAll(NSString *path){ return pagesRotateJSON(queryParam(path,@"obj"), @"/subscribers"); }
// Acc CA NHAN (gToken) thao tac object-scope: ep gActToken=gToken (khong phu thuoc page UI dang chon),
// resolve+canonicalId obj roi {method} {oid}{edge}; luu/khoi phuc gActToken. Tra {ok,object,resolved,edge,code,resp}.
static NSDictionary *accEdgeResult(NSString *rawObj, NSString *method, NSString *edge){
    NSString *savedAct=gActToken;
    NSString *raw=[(rawObj?:@"") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!raw.length) return @{@"ok":@NO,@"error":@"empty_object",@"edge":edge};
    gActToken=gToken;
    NSString *oid=canonicalId(resolveObject(raw));
    NSInteger code=0; NSString *res=fbCall(method,[oid stringByAppendingString:edge],nil,&code);
    gActToken=savedAct;
    BOOL ok=(code==200 && res && [res rangeOfString:@"true"].location!=NSNotFound);
    return @{@"ok":@(ok),@"object":raw,@"resolved":oid,@"edge":edge,@"code":@(code),@"resp":(res?:@"")};
}
// /follow?obj=<id/link>: trang CA NHAN (acc dang login) follow target -> POST {obj}/subscribers.
static NSString *buildFollow(NSString *path){ return jsonStr(accEdgeResult(queryParam(path,@"obj"), @"POST", @"/subscribers")); }
// Format ket qua pagesRotateResult thanh text hien UI.
static NSString *pagesRotateText(NSString *title, NSDictionary *r){
    if ([r[@"error"] isEqualToString:@"empty_object"]) return [title stringByAppendingString:@"\n❌ Chưa nhập Object (ô trên)"];
    if ([r[@"error"] isEqualToString:@"no_pages"])     return [title stringByAppendingString:@"\n❌ Acc không quản trị page nào"];
    NSMutableString *s=[NSMutableString stringWithFormat:@"%@\nObject: %@  →  %@\n\n", title, r[@"object"], r[@"resolved"]];
    for (NSDictionary *p in r[@"pages"]) [s appendFormat:@"%@ %@  [HTTP %@]\n", [p[@"ok"] boolValue]?@"✅":@"❌", p[@"name"], p[@"code"]];
    [s appendFormat:@"\n=> ✅ %@/%@ page", r[@"ok_count"], r[@"total"]];
    return s;
}
// Check AVT DUNG CHUNG (UI doCheckAvt/doCheckAvtPage + HTTP /checkavt): GET {who}?fields=picture
// -> anh that nam album t39.30808 => co avatar. who da san sang (id / "me" / page id).
// Tra {ok, object, has_avatar, picture_url, code, resp}.
static NSDictionary *avtCheckResult(NSString *who){
    NSString *w=who.length?who:@"me";
    NSInteger code=0; NSString *res=fbCall(@"GET",[NSString stringWithFormat:@"%@?fields=picture",w],nil,&code);
    BOOL has=(res && [res rangeOfString:@"t39.30808"].location!=NSNotFound);
    NSString *pic=firstGroup(res,@"\"url\"\\s*:\\s*\"([^\"]+)\"");
    if (pic.length) pic=[pic stringByReplacingOccurrencesOfString:@"\\/" withString:@"/"];
    return @{@"ok":@(code==200),@"object":w,@"has_avatar":@(has),@"picture_url":(pic?:@""),@"code":@(code),@"resp":(res?:@"")};
}
static NSString *avtCheckJSON(NSString *who){ return jsonStr(avtCheckResult(who)); }
// /checkavt?obj=<id/link> (rong -> me). Resolve+canonicalId de link profile headless cung chay.
static NSString *buildCheckAvt(NSString *path){
    NSString *o=queryParam(path,@"obj"); if (!o.length) o=queryParam(path,@"id");
    return avtCheckJSON(o.length?canonicalId(resolveObject(o)):@"me");
}
// Format Check AVT -> text hien UI (dung chung acc + page).
static NSString *avtCheckText(NSString *title, NSDictionary *r){
    return [NSString stringWithFormat:@"%@\n[HTTP %@]\n%@\n\n=> %@", title, r[@"code"], r[@"resp"],
        [r[@"has_avatar"] boolValue]?@"✅ ĐÃ CÓ avatar (album t39.30808)":@"❌ CHƯA có avatar (silhouette) hoặc không đọc được"];
}
// ===== FULL API: thao tac FB DON qua HTTP (token acc mac dinh; dung chung resolve+canonicalId) =====
// /comment?obj=<id/link>&msg=<text>
static NSString *buildComment(NSString *path){
    NSString *raw=queryParam(path,@"obj"); if (!raw.length) raw=queryParam(path,@"id");
    NSString *msg=queryParam(path,@"msg"); if (!msg.length) msg=queryParam(path,@"message");
    if (!raw.length) return jsonStr(@{@"ok":@NO,@"error":@"empty_object"});
    NSString *saved=gActToken; gActToken=gToken;
    NSString *oid=canonicalId(resolveObject(raw));
    NSInteger code=0; NSString *res=fbCall(@"POST",[oid stringByAppendingString:@"/comments"],@{@"message":(msg?:@"")},&code);
    gActToken=saved;
    return jsonStr(@{@"ok":@(code==200),@"object":raw,@"resolved":(oid?:@""),@"message":(msg?:@""),@"code":@(code),@"resp":(res?:@"")});
}
// /like?obj=<id/link>  (acc ca nhan like, dung accEdgeResult)
static NSString *buildLike(NSString *path){
    NSString *o=queryParam(path,@"obj"); if (!o.length) o=queryParam(path,@"id");
    return jsonStr(accEdgeResult(o,@"POST",@"/likes"));
}
// /react?obj=<id/link>&type=LIKE|LOVE|CARE|HAHA|WOW|SAD|ANGRY
static NSString *buildReact(NSString *path){
    NSString *raw=queryParam(path,@"obj"); if (!raw.length) raw=queryParam(path,@"id");
    NSString *type=[queryParam(path,@"type") uppercaseString]; if (!type.length) type=@"LIKE";
    if (!raw.length) return jsonStr(@{@"ok":@NO,@"error":@"empty_object"});
    NSString *saved=gActToken; gActToken=gToken;
    NSString *oid=canonicalId(resolveObject(raw));
    NSInteger code=0; NSString *res=fbCall(@"POST",[oid stringByAppendingString:@"/reactions"],@{@"type":type},&code);
    gActToken=saved;
    BOOL ok=(code==200 && res && [res rangeOfString:@"true"].location!=NSNotFound);
    return jsonStr(@{@"ok":@(ok),@"object":raw,@"resolved":(oid?:@""),@"type":type,@"code":@(code),@"resp":(res?:@"")});
}
// /share?link=<link>&msg=<text>  (dang len tuong acc + tu check co link preview theo ladder URL)
static NSString *buildShare(NSString *path){
    NSString *link=queryParam(path,@"link"); if (!link.length) link=queryParam(path,@"obj");
    NSString *msg=queryParam(path,@"msg"); if (!msg.length) msg=queryParam(path,@"message");
    if (!link.length) return jsonStr(@{@"ok":@NO,@"error":@"empty_link"});
    NSString *saved=gActToken; gActToken=gToken;
    NSString *r=shareAndCheck(link, msg.length?msg:randomCaption());
    gActToken=saved;
    return jsonStr(@{@"ok":@([r hasPrefix:@"✅"]),@"link":link,@"result":(r?:@"")});
}
// /custom?method=GET|POST|DELETE&path=<graph_path>&<k=v...>  passthrough TOAN BO Graph.
// Token acc mac dinh; tok=page -> giu token page UI dang chon. Moi param khac -> query(GET)/body(POST).
static NSString *buildCustom(NSString *path){
    NSString *method=[queryParam(path,@"method") uppercaseString]; if (!method.length) method=@"GET";
    NSString *ep=queryParam(path,@"path"); if (!ep.length) ep=queryParam(path,@"ep");
    if (!ep.length) return jsonStr(@{@"ok":@NO,@"error":@"missing_path"});
    NSMutableDictionary *pr=[NSMutableDictionary dictionary];
    NSRange q=[path rangeOfString:@"?"];
    if (q.location!=NSNotFound) for (NSString *kv in [[path substringFromIndex:q.location+1] componentsSeparatedByString:@"&"]){
        NSRange e=[kv rangeOfString:@"="]; if (e.location==NSNotFound) continue;
        NSString *k=[kv substringToIndex:e.location];
        if ([k isEqualToString:@"method"]||[k isEqualToString:@"path"]||[k isEqualToString:@"ep"]||[k isEqualToString:@"tok"]) continue;
        pr[k]=[[kv substringFromIndex:e.location+1] stringByRemovingPercentEncoding]?:@"";
    }
    NSString *saved=gActToken;
    if (![queryParam(path,@"tok") isEqualToString:@"page"]) gActToken=gToken;
    NSInteger code=0; NSString *res=fbCall(method,ep,pr.count?pr:nil,&code);
    gActToken=saved;
    return jsonStr(@{@"ok":@(code>=200&&code<300),@"method":method,@"path":ep,@"code":@(code),@"resp":(res?:@"")});
}
static void sendResp(int fd, NSData *body){
    NSString *head=[NSString stringWithFormat:
        @"HTTP/1.1 200 OK\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: %lu\r\nConnection: close\r\n\r\n",
        (unsigned long)body.length];
    NSData *h=[head dataUsingEncoding:NSUTF8StringEncoding];
    send(fd,h.bytes,h.length,0);
    if (body.length) send(fd,body.bytes,body.length,0);
}
static void serverLoop(void){
    const int kPort=9090;    // PORT RIENG cho FBFarmKit (tranh dung 46980 cua tweak FBTokenExport cu tren jb)
    for (;;){
        int fd=socket(AF_INET,SOCK_STREAM,0);
        if (fd<0){ sleep(3); continue; }
        int yes=1; setsockopt(fd,SOL_SOCKET,SO_REUSEADDR,&yes,sizeof(yes));
        struct sockaddr_in addr; memset(&addr,0,sizeof(addr));
        addr.sin_family=AF_INET; addr.sin_port=htons((uint16_t)kPort); addr.sin_addr.s_addr=htonl(INADDR_LOOPBACK);
        if (bind(fd,(struct sockaddr*)&addr,sizeof(addr))<0){ close(fd); sleep(3); continue; }
        if (listen(fd,4)<0){ close(fd); sleep(3); continue; }
        for (;;){
            int c=accept(fd,NULL,NULL);
            if (c<0){ if (errno==EINTR) continue; break; }
            int on=1; setsockopt(c,SOL_SOCKET,SO_NOSIGPIPE,&on,sizeof(on));
            @autoreleasepool{
                char buf[2048]; ssize_t n=recv(c,buf,sizeof(buf)-1,0); if(n<0)n=0; buf[n]=0;
                NSString *req=[NSString stringWithUTF8String:buf]?:@"", *path=@"/";
                NSRange a=[req rangeOfString:@" "];
                if (a.location!=NSNotFound){ NSString *r=[req substringFromIndex:a.location+1]; NSRange b=[r rangeOfString:@" "]; if(b.location!=NSNotFound) path=[r substringToIndex:b.location]; }
                NSString *js = [path hasPrefix:@"/checkavt"]?buildCheckAvt(path) : [path hasPrefix:@"/avt"]?buildAvt(path) : [path hasPrefix:@"/likeall"]?buildLikeAll(path) : [path hasPrefix:@"/like"]?buildLike(path) : [path hasPrefix:@"/followall"]?buildFollowAll(path) : [path hasPrefix:@"/follow"]?buildFollow(path) : [path hasPrefix:@"/comment"]?buildComment(path) : [path hasPrefix:@"/react"]?buildReact(path) : [path hasPrefix:@"/share"]?buildShare(path) : [path hasPrefix:@"/custom"]?buildCustom(path) : [path hasPrefix:@"/pages"]?buildPages() : [path hasPrefix:@"/resolve"]?buildResolve(path) : [path hasPrefix:@"/messenger"]?buildMessengerJSON() : [path hasPrefix:@"/kcdump"]?buildKCDump() : buildJSON();
                sendResp(c,[js dataUsingEncoding:NSUTF8StringEncoding]);
            }
            close(c);
        }
        close(fd); sleep(2);
    }
}
static AVAudioPlayer *gKeepAlive;
static NSData *makeSilentWav(void){
    int sr=8000, ch=1, bits=16, dataLen=sr*ch*(bits/8);
    NSMutableData *d=[NSMutableData data];
    void (^a32)(uint32_t)=^(uint32_t v){ [d appendBytes:&v length:4]; };
    void (^a16)(uint16_t)=^(uint16_t v){ [d appendBytes:&v length:2]; };
    [d appendBytes:"RIFF" length:4]; a32(36+dataLen); [d appendBytes:"WAVE" length:4];
    [d appendBytes:"fmt " length:4]; a32(16); a16(1); a16(ch); a32(sr); a32(sr*ch*(bits/8)); a16(ch*(bits/8)); a16(bits);
    [d appendBytes:"data" length:4]; a32(dataLen);
    char *z=calloc(dataLen,1); [d appendBytes:z length:dataLen]; free(z);
    return d;
}
// Phat lai audio im lang sau khi bi ngat (cuoc goi/Siri) -> app khong bi treo o nen.
static void keepAliveResume(void){
    @try{
        [[AVAudioSession sharedInstance] setActive:YES error:nil];
        if (gKeepAlive && !gKeepAlive.isPlaying){ [gKeepAlive prepareToPlay]; [gKeepAlive play]; }
    }@catch(__unused NSException *ex){}
}
static void startKeepAlive(void){
    @try{
        NSError *e=nil;
        [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback withOptions:AVAudioSessionCategoryOptionMixWithOthers error:&e];
        [[AVAudioSession sharedInstance] setActive:YES error:&e];
        gKeepAlive=[[AVAudioPlayer alloc] initWithData:makeSilentWav() error:&e];
        gKeepAlive.numberOfLoops=-1; gKeepAlive.volume=0.0;
        [gKeepAlive prepareToPlay]; [gKeepAlive play];
        [[NSNotificationCenter defaultCenter] addObserverForName:AVAudioSessionInterruptionNotification object:nil queue:nil usingBlock:^(NSNotification *n){
            if ([n.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue]==AVAudioSessionInterruptionTypeEnded) keepAliveResume();
        }];
    }@catch(__unused NSException *ex){}
}

// ============================================================================
// PHAN 4: UI TEST TAY
// ============================================================================
@interface PageVC : UIViewController <UITextFieldDelegate>
@property(strong) UITextField *objF, *msgF;
@property(strong) UITextView *out;
@property(strong) UILabel *status;
@property(strong) CAGradientLayer *bgGrad;
@property(strong) NSArray *pages;        // array of NSDictionary {id,name,access_token,category}
@property(copy)   NSString *selId, *selName, *selTok;
@end
@interface VC : UIViewController <UITextFieldDelegate>
@property(strong) UITextField *objField;      // object id / uid
@property(strong) UITextField *textField;     // message / link / param
@property(strong) UITextView  *out;           // ket qua
@property(strong) UILabel     *status;        // token status
@property(strong) CAGradientLayer *bgGrad;
@end
@interface FarmVC : UIViewController <UITextFieldDelegate>
@property(strong) UITextField *tokF, *nvcTokF, *uidF, *countF, *delayF;   // TDTT token, NVC token, uid farm, so luot, delay
@property(strong) UITextView *out;
@property(strong) UILabel *status;
@property(strong) CAGradientLayer *bgGrad;
@property(strong) NSArray *pages;                                // {id,name,access_token,category}
@property(copy)   NSString *selId, *selName, *selTok;            // page dang chon
@property(assign) NSInteger logN;                                // dem dong log -> tu clear moi 50 dong
@property(strong) UIButton *unitBtn;                             // toggle don vi delay
@property(assign) BOOL delayMin;                                 // NO=giay (mac dinh), YES=phut
@property(strong) UIButton *rotBtn;                              // toggle xoay vong page
@property(assign) BOOL rotatePages;                              // YES=xoay vong sau moi luot
@property(assign) BOOL rotIncludeSelf;                           // khi xoay: YES=Acc chinh + tat ca page; NO=CHI tat ca page
@property(strong) NSArray *typeDefs;                             // @[@[nhan, field],...] loai tuong tac
@property(strong) NSMutableSet *farmTypes;                       // field dang chon -> get-jobs chi lay cac loai nay
@property(strong) NSMutableArray *typeBtns;                      // nut chip de doi mau khi toggle
@property(strong) UIButton *cmtBtn;                              // nut chon quoc gia CMT
@property(copy)   NSString *cmtCountry;                          // vn|all|thailand|us -> suffix field commentfb
@property(strong) UIButton *reactCmtBtn;                         // toggle tha like/cam xuc vao COMMENT
@property(assign) BOOL reactOnCmt;                               // YES=chen _cmt vao field reaction/like (tha vao binh luan)
@property(copy)   NSString *curFarmPage;                         // ten page dang farm (hien khi xoay page)
@property(strong) UIButton *srvBtn;                              // toggle server: TDTT / NVC / Ca hai
@property(assign) NSInteger farmServer;                           // 0=TDTT only, 1=NVC only, 2=Ca hai (xen ke)
@property(strong) UILabel *statLbl;                              // thanh thong ke OK/Fail realtime
@property(assign) NSInteger farmOK, farmFail;                    // dem thanh cong / that bai
@end
// Man quan ly tu khoa casino: table chuan (moi tu 1 dong) + o Them + vuot-xoa + tu luu.
@interface CasinoKWVC : UIViewController <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>
@end
// ---- Bang mau dung chung (premium minimal): it mau, 1 accent duy nhat moi man ----
static UIColor *pInk(void){ return [UIColor colorWithRed:0.11 green:0.12 blue:0.15 alpha:1]; }
static UIColor *pAccent(void){ return [UIColor colorWithRed:0.16 green:0.42 blue:0.92 alpha:1]; }   // TDTT blue
static UIColor *pNvc(void){ return [UIColor colorWithRed:0.06 green:0.60 blue:0.53 alpha:1]; }      // NVC teal
static UIColor *pDual(void){ return [UIColor colorWithRed:0.48 green:0.28 blue:0.80 alpha:1]; }     // dual purple
static UIColor *pSlate(void){ return [UIColor colorWithRed:0.42 green:0.44 blue:0.48 alpha:1]; }
static UIColor *pRed(void){ return [UIColor colorWithRed:0.82 green:0.26 blue:0.26 alpha:1]; }
static UIColor *pOrange(void){ return [UIColor colorWithRed:0.90 green:0.50 blue:0.13 alpha:1]; }   // follow/config
static UIColor *pMuted(void){ return [UIColor colorWithWhite:0.44 alpha:1]; }
static UIColor *pHair(void){ return [UIColor colorWithWhite:0.88 alpha:1]; }
static UIColor *pChipTint(void){ return [UIColor colorWithRed:0.16 green:0.42 blue:0.92 alpha:0.10]; }
@implementation VC
- (void)viewDidLayoutSubviews{ [super viewDidLayoutSubviews]; self.bgGrad.frame=self.view.bounds; }
- (void)viewWillAppear:(BOOL)animated{ [super viewWillAppear:animated]; [self showStatus]; }

- (UIButton *)btn:(NSString *)title sel:(SEL)sel color:(UIColor *)color{
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:0];
    [b setTitleColor:[UIColor whiteColor] forState:0];
    b.backgroundColor=color; b.titleLabel.font=[UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    b.layer.cornerRadius=12; b.titleLabel.adjustsFontSizeToFitWidth=YES; b.titleLabel.minimumScaleFactor=0.55;
    b.titleLabel.textAlignment=NSTextAlignmentCenter;
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    [b.heightAnchor constraintEqualToConstant:42].active=YES;
    return b;
}
- (UIStackView *)row:(NSArray *)views{
    UIStackView *s=[[UIStackView alloc] initWithArrangedSubviews:views];
    s.axis=UILayoutConstraintAxisHorizontal; s.distribution=UIStackViewDistributionFillEqually; s.spacing=6;
    return s;
}
- (UIStackView *)col:(NSArray *)views{   // cot doc trong 1 the
    UIStackView *s=[[UIStackView alloc] initWithArrangedSubviews:views];
    s.axis=UILayoutConstraintAxisVertical; s.spacing=8; return s;
}
- (UIView *)card:(NSString *)title body:(UIView *)body{ return [self card:title body:body tint:nil]; }
- (UIView *)card:(NSString *)title body:(UIView *)body tint:(UIColor *)tint{
    UIView *c=[UIView new]; c.backgroundColor=[UIColor whiteColor]; c.layer.cornerRadius=14;
    c.layer.borderWidth=1.0; c.layer.borderColor=pHair().CGColor;
    NSMutableArray *subs=[NSMutableArray array];
    if (title.length){
        UILabel *h=[UILabel new]; h.text=title; h.textColor=tint?:pMuted();
        h.font=[UIFont systemFontOfSize:12 weight:UIFontWeightBold];
        if (tint){ UIView *bar=[UIView new]; bar.backgroundColor=tint; bar.layer.cornerRadius=1.5;
            bar.translatesAutoresizingMaskIntoConstraints=NO;
            [NSLayoutConstraint activateConstraints:@[[bar.widthAnchor constraintEqualToConstant:3],[bar.heightAnchor constraintEqualToConstant:14]]];
            UIStackView *hRow=[[UIStackView alloc] initWithArrangedSubviews:@[bar,h]]; hRow.axis=UILayoutConstraintAxisHorizontal; hRow.spacing=6; hRow.alignment=UIStackViewAlignmentCenter;
            [subs addObject:hRow]; }
        else [subs addObject:h];
    }
    [subs addObject:body];
    UIStackView *s=[[UIStackView alloc] initWithArrangedSubviews:subs];
    s.axis=UILayoutConstraintAxisVertical; s.spacing=10; s.translatesAutoresizingMaskIntoConstraints=NO;
    [c addSubview:s];
    [NSLayoutConstraint activateConstraints:@[
        [s.topAnchor constraintEqualToAnchor:c.topAnchor constant:12],
        [s.bottomAnchor constraintEqualToAnchor:c.bottomAnchor constant:-12],
        [s.leadingAnchor constraintEqualToAnchor:c.leadingAnchor constant:12],
        [s.trailingAnchor constraintEqualToAnchor:c.trailingAnchor constant:-12] ]];
    return c;
}
- (UITextField *)field:(NSString *)ph{
    UITextField *f=[UITextField new]; f.placeholder=ph; f.borderStyle=UITextBorderStyleRoundedRect;
    f.autocorrectionType=UITextAutocorrectionTypeNo; f.autocapitalizationType=UITextAutocapitalizationTypeNone;
    f.font=[UIFont systemFontOfSize:15]; f.delegate=self; f.clearButtonMode=UITextFieldViewModeWhileEditing;
    f.backgroundColor=[UIColor colorWithWhite:0.95 alpha:1];
    [f.heightAnchor constraintEqualToConstant:40].active=YES;
    return f;
}

- (void)viewDidLoad{
    [super viewDidLoad];
    self.view.backgroundColor=[UIColor colorWithWhite:0.965 alpha:1];
    // nen gradient trang xam rat nhe
    CAGradientLayer *gl=[CAGradientLayer layer];
    gl.colors=@[(id)[UIColor colorWithRed:0.98 green:0.98 blue:0.99 alpha:1].CGColor,
                (id)[UIColor colorWithRed:0.95 green:0.95 blue:0.96 alpha:1].CGColor];
    gl.startPoint=CGPointMake(0,0); gl.endPoint=CGPointMake(0,1);
    [self.view.layer insertSublayer:gl atIndex:0]; self.bgGrad=gl;

    UIColor *fbblue=pAccent();
    UIColor *green=pInk();
    UIColor *purple=pSlate();
    UIColor *orange=pInk();
    UIColor *gray=pSlate();
    UIColor *teal=pInk();

    // ----- Header: logo + tiêu đề + Cài đặt / Thông tin -----
    UILabel *logo=[UILabel new]; logo.text=@"F"; logo.font=[UIFont systemFontOfSize:22 weight:UIFontWeightHeavy];
    logo.backgroundColor=fbblue; logo.textColor=[UIColor whiteColor]; logo.textAlignment=NSTextAlignmentCenter;
    logo.layer.cornerRadius=11; logo.clipsToBounds=YES;
    [logo.widthAnchor constraintEqualToConstant:40].active=YES; [logo.heightAnchor constraintEqualToConstant:40].active=YES;
    UILabel *title=[UILabel new]; title.text=@"Facebook Tool  v2.0"; title.textColor=pInk();
    title.font=[UIFont systemFontOfSize:20 weight:UIFontWeightBold];
    UIButton *bset=[self chip:@"Cài đặt" sel:@selector(doSettings)];
    UIButton *binfo=[self chip:@"Thông tin" sel:@selector(doInfo)];
    UIStackView *head=[[UIStackView alloc] initWithArrangedSubviews:@[logo,title,[UIView new],bset,binfo]];
    head.axis=UILayoutConstraintAxisHorizontal; head.alignment=UIStackViewAlignmentCenter; head.spacing=8;

    // ----- nhan trang thai (bo trong the TAI KHOAN ben duoi) -----
    self.status=[UILabel new]; self.status.numberOfLines=0;
    self.status.font=[UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightMedium];

    self.objField=[self field:@"LINK / Object / UID  (dán link copy từ phone vào đây)"];
    self.textField=[self field:@"Nội dung: comment / bài đăng / caption AVT"];

    UIStackView *tokRow=[self row:@[
        [self btn:@"Copy cookie | token" sel:@selector(doCopy) color:fbblue],
        [self btn:@"Làm mới" sel:@selector(doRefresh) color:gray],
    ]];

    // ----- Chọn cảm xúc -----
    UIStackView *rhead=[self headRow:@"Chọn cảm xúc" right:[self chip:@"Cảm xúc nhanh ⌄" sel:@selector(doQuickReact)]];
    UIStackView *reacts=[self row:@[
        [self reactBtn:@"👍" label:@"LIKE"  sel:@selector(rLike)],
        [self reactBtn:@"❤️" label:@"LOVE"  sel:@selector(rLove)],
        [self reactBtn:@"😆" label:@"HAHA"  sel:@selector(rHaha)],
        [self reactBtn:@"😮" label:@"WOW"   sel:@selector(rWow)],
        [self reactBtn:@"😢" label:@"SAD"   sel:@selector(rSad)],
        [self reactBtn:@"😡" label:@"ANGRY" sel:@selector(rAngry)],
    ]];

    // ----- Chức năng (bọc trong thẻ CHỨC NĂNG) -----
    UIStackView *acts1=[self row:@[
        [self btn:@"Comment" sel:@selector(doComment) color:green],
        [self btn:@"Like"    sel:@selector(doLike)    color:green],
        [self btn:@"Unlike"  sel:@selector(doUnlike)  color:gray],
    ]];
    UIStackView *acts2=[self row:@[
        [self btn:@"Follow" sel:@selector(doFollow) color:green],
        [self btn:@"Share"  sel:@selector(doShare)  color:green],
        [self btn:@"GET /me" sel:@selector(doMe)    color:purple],
    ]];
    UIStackView *acts3=[self row:@[
        [self btn:@"Join nhóm" sel:@selector(doJoinGroup) color:green],
        [self btn:@"Check AVT" sel:@selector(doCheckAvt) color:purple],
        [self btn:@"Upload AVT" sel:@selector(doUploadAvt) color:green],
    ]];
    UIStackView *acts4=[self row:@[
        [self btn:@"Trang: Page / Farm ⌄" sel:@selector(doOpenPage) color:teal],
        [self btn:@"API mẫu" sel:@selector(doSamples) color:orange],
        [self btn:@"</> GET custom" sel:@selector(doCustomGet) color:gray],
    ]];
    // thanh công cụ log
    UILabel *logtt=[self hdr:@"Log · Kết quả"];
    UIButton *bcopy=[self chip:@"Copy" sel:@selector(doCopyLog)];
    UIButton *bclear=[self chip:@"Clear" sel:@selector(doClearLog)];
    UIButton *bfull=[self chip:@"Fullscreen" sel:@selector(doFullscreen)];
    UIStackView *logbar=[[UIStackView alloc] initWithArrangedSubviews:@[logtt,[UIView new],bcopy,bclear,bfull]];
    logbar.axis=UILayoutConstraintAxisHorizontal; logbar.spacing=6; logbar.alignment=UIStackViewAlignmentCenter;

    self.out=[UITextView new]; self.out.editable=NO; self.out.selectable=YES; self.out.scrollEnabled=NO;
    self.out.font=[UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightRegular];
    self.out.backgroundColor=[UIColor colorWithWhite:0.08 alpha:1]; self.out.textColor=[UIColor colorWithWhite:0.92 alpha:1];
    self.out.layer.cornerRadius=14; self.out.textContainerInset=UIEdgeInsetsMake(10,8,10,8);
    [self.out.heightAnchor constraintGreaterThanOrEqualToConstant:130].active=YES;

    // Tất cả nội dung nằm trong 1 stack dọc, bọc UIScrollView => màn nhỏ (SE/6S) cuộn được,
    // thanh Token/Cookie luôn hiện (không bị Auto Layout ép khuất khi tràn màn).
    UIStackView *v=[[UIStackView alloc] initWithArrangedSubviews:@[
        head,
        [self card:@"TÀI KHOẢN" body:[self col:@[self.status, tokRow]] tint:pAccent()],
        [self card:@"MỤC TIÊU / NỘI DUNG" body:[self col:@[self.objField, self.textField]] tint:pOrange()],
        [self card:@"" body:[self col:@[rhead, reacts]]],
        [self card:@"CHỨC NĂNG" body:[self col:@[acts1, acts2, acts3, acts4]] tint:pSlate()],
        logbar, self.out ]];
    v.axis=UILayoutConstraintAxisVertical; v.spacing=10;
    v.translatesAutoresizingMaskIntoConstraints=NO;
    UIScrollView *sc=[UIScrollView new]; sc.translatesAutoresizingMaskIntoConstraints=NO;
    sc.backgroundColor=[UIColor clearColor]; sc.showsVerticalScrollIndicator=YES;
    sc.keyboardDismissMode=UIScrollViewKeyboardDismissModeInteractive; sc.alwaysBounceVertical=YES;
    [sc addSubview:v]; [self.view addSubview:sc];
    UILayoutGuide *g=self.view.safeAreaLayoutGuide, *cg=sc.contentLayoutGuide, *fg=sc.frameLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [sc.topAnchor constraintEqualToAnchor:g.topAnchor constant:6],
        [sc.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [sc.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [sc.bottomAnchor constraintEqualToAnchor:g.bottomAnchor],
        [v.topAnchor constraintEqualToAnchor:cg.topAnchor constant:4],
        [v.bottomAnchor constraintEqualToAnchor:cg.bottomAnchor constant:-10],
        [v.leadingAnchor constraintEqualToAnchor:cg.leadingAnchor constant:10],
        [v.trailingAnchor constraintEqualToAnchor:cg.trailingAnchor constant:-10],
        [v.widthAnchor constraintEqualToAnchor:fg.widthAnchor constant:-20],
    ]];
    UITapGestureRecognizer *kb=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismissKb)];
    kb.cancelsTouchesInView=NO; [self.view addGestureRecognizer:kb];   // tap ra ngoai = tat ban phim
    [self doRefresh];
}
- (void)dismissKb{ [self.view endEditing:YES]; }
// nut chip nho (toolbar log)
- (UIButton *)chip:(NSString *)t sel:(SEL)s{
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:t forState:0]; [b setTitleColor:pAccent() forState:0];
    b.titleLabel.font=[UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    b.backgroundColor=pChipTint(); b.layer.cornerRadius=9;
    b.contentEdgeInsets=UIEdgeInsetsMake(5,12,5,12);
    [b addTarget:self action:s forControlEvents:UIControlEventTouchUpInside];
    return b;
}
- (void)doCopyLog{ if (self.out.text.length){ [UIPasteboard generalPasteboard].string=self.out.text; [self toast:@"✅ Đã copy log"]; } }
- (void)doClearLog{ self.out.text=@""; }
// tiêu đề section
- (UILabel *)hdr:(NSString *)t{ UILabel *l=[UILabel new]; l.text=t;
    l.font=[UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    l.textColor=pMuted(); return l; }
// hàng tiêu đề: label trái + view phải
- (UIStackView *)headRow:(NSString *)t right:(UIView *)r{
    UIStackView *s=[[UIStackView alloc] initWithArrangedSubviews:@[[self hdr:t],[UIView new],r]];
    s.axis=UILayoutConstraintAxisHorizontal; s.alignment=UIStackViewAlignmentCenter; s.spacing=6; return s; }
// nút reaction: emoji trên, nhãn dưới (thẻ sáng)
- (UIButton *)reactBtn:(NSString *)emoji label:(NSString *)lbl sel:(SEL)s{
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:[NSString stringWithFormat:@"%@\n%@",emoji,lbl] forState:0];
    [b setTitleColor:pInk() forState:0];
    b.titleLabel.numberOfLines=2; b.titleLabel.textAlignment=NSTextAlignmentCenter;
    b.titleLabel.font=[UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    b.backgroundColor=[[UIColor whiteColor] colorWithAlphaComponent:0.92]; b.layer.cornerRadius=10;
    b.layer.borderWidth=0.5; b.layer.borderColor=pHair().CGColor;
    [b addTarget:self action:s forControlEvents:UIControlEventTouchUpInside];
    [b.heightAnchor constraintEqualToConstant:52].active=YES; return b;
}
// ℹ️ Thông tin app
- (void)doInfo{
    UIAlertController *ac=[UIAlertController alertControllerWithTitle:@"Facebook Tool v2.0"
        message:@"Công cụ gọi API Facebook bằng token first-party (EAAAAA).\n\n• Token/cookie đọc trực tiếp từ app FB\n• Server token cho farm: 127.0.0.1:9090\n• Trang Page: thao tác bằng token của Page\n\nBundle: com.hoaqn.fbfarmkit"
        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}
// ⚙️ Cài đặt / trạng thái
- (void)doSettings{
    NSString *t=actToken();
    UIAlertController *ac=[UIAlertController alertControllerWithTitle:@"Cài đặt / Trạng thái"
        message:[NSString stringWithFormat:@"Token đang dùng: %@\nĐộ dài: %lu (%@)\nCookie: %lu ký tự\nServer: 127.0.0.1:9090",gActLabel,(unsigned long)t.length,gSrc,(unsigned long)gCookie.length]
        preferredStyle:UIAlertControllerStyleActionSheet];
    [ac addAction:[UIAlertAction actionWithTitle:@"Làm mới token" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){ [self doRefresh]; }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Copy cookie|token" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){ [self doCopy]; }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView=self.view;
    ac.popoverPresentationController.sourceRect=CGRectMake(self.view.bounds.size.width-40,60,1,1);
    [self presentViewController:ac animated:YES completion:nil];
}
// ⛶ xem log toàn màn hình
- (void)doFullscreen{
    UIViewController *vc=[UIViewController new]; vc.view.backgroundColor=[UIColor colorWithWhite:0.08 alpha:1];
    UITextView *tv=[UITextView new]; tv.editable=NO; tv.text=self.out.text.length?self.out.text:@"(log trống)";
    tv.backgroundColor=[UIColor clearColor]; tv.textColor=[UIColor colorWithWhite:0.92 alpha:1];
    tv.font=[UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular];
    tv.translatesAutoresizingMaskIntoConstraints=NO; [vc.view addSubview:tv];
    UIButton *dn=[UIButton buttonWithType:UIButtonTypeSystem]; [dn setTitle:@"✕ Đóng" forState:0];
    [dn setTitleColor:[UIColor whiteColor] forState:0]; dn.titleLabel.font=[UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    dn.translatesAutoresizingMaskIntoConstraints=NO; [vc.view addSubview:dn];
    [dn addTarget:self action:@selector(dismissModal) forControlEvents:UIControlEventTouchUpInside];
    UILayoutGuide *g=vc.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [dn.topAnchor constraintEqualToAnchor:g.topAnchor constant:8],
        [dn.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-14],
        [tv.topAnchor constraintEqualToAnchor:dn.bottomAnchor constant:6],
        [tv.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:10],
        [tv.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-10],
        [tv.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-10] ]];
    vc.modalPresentationStyle=UIModalPresentationFullScreen;
    [self presentViewController:vc animated:YES completion:nil];
}
- (void)dismissModal{ [self dismissViewControllerAnimated:YES completion:nil]; }
// Cảm xúc nhanh: chọn 1 reaction từ menu rồi thả vào Object
- (void)doQuickReact{
    NSString *o=[self needObj]; if (!o) return;
    UIAlertController *ac=[UIAlertController alertControllerWithTitle:@"Cảm xúc nhanh"
        message:[NSString stringWithFormat:@"Thả cảm xúc vào: %@",o] preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSString *r in @[@"LIKE",@"LOVE",@"HAHA",@"WOW",@"SAD",@"ANGRY"])
        [ac addAction:[UIAlertAction actionWithTitle:r style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){ [self react:r]; }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView=self.view;
    ac.popoverPresentationController.sourceRect=CGRectMake(self.view.bounds.size.width-60,180,1,1);
    [self presentViewController:ac animated:YES completion:nil];
}
// 1 nút -> menu chọn Trang Page hoặc Trang Farm Job
- (void)doOpenPage{
    [self.view endEditing:YES];
    UIAlertController *ac=[UIAlertController alertControllerWithTitle:@"Mở trang" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [ac addAction:[UIAlertAction actionWithTitle:@"Quản lý Page" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){ [self doPages]; }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Farm Job (Trao Đổi Tương Tác)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){ [self doFarm]; }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView=self.view;
    ac.popoverPresentationController.sourceRect=CGRectMake(self.view.bounds.size.width/2, self.view.bounds.size.height-80, 1, 1);
    [self presentViewController:ac animated:YES completion:nil];
}
// mở UI riêng cho PAGE
- (void)doPages{
    PageVC *vc=[PageVC new];
    vc.modalPresentationStyle=UIModalPresentationFullScreen;
    [self presentViewController:vc animated:YES completion:nil];
}
// mở UI riêng FARM JOB (TĐTT)
- (void)doFarm{
    FarmVC *vc=[FarmVC new];
    vc.modalPresentationStyle=UIModalPresentationFullScreen;
    [self presentViewController:vc animated:YES completion:nil];
}
// mini toast giua duoi man
- (void)toast:(NSString *)msg{
    UILabel *l=[UILabel new]; l.text=msg; l.textColor=[UIColor whiteColor];
    l.backgroundColor=[[UIColor blackColor] colorWithAlphaComponent:0.85];
    l.textAlignment=NSTextAlignmentCenter; l.font=[UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    l.numberOfLines=0; l.layer.cornerRadius=10; l.clipsToBounds=YES;
    l.translatesAutoresizingMaskIntoConstraints=NO; [self.view addSubview:l];
    [NSLayoutConstraint activateConstraints:@[
        [l.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [l.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-24],
        [l.widthAnchor constraintLessThanOrEqualToAnchor:self.view.widthAnchor multiplier:0.86],
        [l.heightAnchor constraintGreaterThanOrEqualToConstant:40],
    ]];
    l.alpha=0;
    [UIView animateWithDuration:0.2 animations:^{ l.alpha=1; } completion:^(BOOL f){
        [UIView animateWithDuration:0.3 delay:1.4 options:0 animations:^{ l.alpha=0; } completion:^(BOOL f2){ [l removeFromSuperview]; }];
    }];
}
- (BOOL)textFieldShouldReturn:(UITextField *)tf{ [tf resignFirstResponder]; return YES; }

- (void)showStatus{
    NSString *t=actToken();
    NSString *th=t.length>18?[t substringToIndex:18]:t;
    NSString *ok=t.length?@"🟢 Online":@"🔴 Chưa có token";
    self.status.text=[NSString stringWithFormat:@"%@  •  Token %lu (%@)\n%@…\nCookie %lu  •  Server 127.0.0.1:9090  •  Dùng: %@",
        ok,(unsigned long)t.length, gSrc, th, (unsigned long)gCookie.length, gActLabel];
}
// Goi API tren background -> in ket qua len out (main thread).
- (void)run:(NSString *)label method:(NSString *)m path:(NSString *)p params:(NSDictionary *)pr{
    [self.view endEditing:YES];
    self.out.text=[NSString stringWithFormat:@"… %@\n%@ %@\n%@", label, m, p, pr?:@""];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSInteger code=0; NSString *res=fbCall(m,p,pr,&code);
        if (res.length>4000) res=[res substringToIndex:4000];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.out.text=[NSString stringWithFormat:@"%@\n%@ %@\nparams: %@\n\n[HTTP %ld]\n%@", label, m, p, pr?:@"{}", (long)code, res];
        });
    });
}
// Goi API object-scope: TU chuan hoa Object (link bai copy tu phone -> ID) tren background roi {id}{edge}.
- (void)objAct:(NSString *)label method:(NSString *)m edge:(NSString *)edge params:(NSDictionary *)pr{
    NSString *raw=[self needObj]; if (!raw) return;
    [self.view endEditing:YES];
    BOOL url=[raw hasPrefix:@"http"]||([raw rangeOfString:@"facebook.com"].location!=NSNotFound)||([raw rangeOfString:@"fb.watch"].location!=NSNotFound);
    self.out.text=[NSString stringWithFormat:@"… %@\nObject: %@%@", label, raw, url?@"\n(đang chuẩn hoá link…)":@""];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSString *o=canonicalId(resolveObject(raw));
        NSString *path=edge.length?[NSString stringWithFormat:@"%@%@",o,edge]:o;
        NSInteger code=0; NSString *res=fbCall(m,path,pr,&code);
        if (res.length>4000) res=[res substringToIndex:4000];
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *rsv=[o isEqualToString:raw]?@"":[NSString stringWithFormat:@"  →  %@",o];
            self.out.text=[NSString stringWithFormat:@"%@\nObject: %@%@\n%@ %@\nparams: %@\n\n[HTTP %ld]\n%@",
                label, raw, rsv, m, path, pr?:@"{}", (long)code, res];
        });
    });
}
- (NSString *)obj{ return [self.objField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] ?: @""; }
- (NSString *)txt{ return self.textField.text ?: @""; }

- (void)doRefresh{ refreshToken(); [self showStatus]; self.out.text=@"Sẵn sàng. Nhập Object ID + Text rồi bấm nút,\nhoặc bấm 'API mẫu' để xem ví dụ (tự điền sẵn ô)."; }
- (void)doCopy{
    NSString *tk=actToken();
    NSString *p=(gCookie.length||tk.length)?[NSString stringWithFormat:@"%@|%@",gCookie,tk]:@"";
    if (p.length){ [UIPasteboard generalPasteboard].string=p; [self toast:[@"✅ Đã copy cookie|token — "stringByAppendingString:gActLabel]]; }
    else { refreshToken(); [self showStatus]; [self toast:@"❌ Chưa có token (FB đã đăng nhập chưa?)"]; }
}
// Danh sach API mau: {ten, obj-prefill, text-prefill, mo ta + nut can bam}
- (void)doSamples{
    [self.view endEditing:YES];
    UIAlertController *ac=[UIAlertController alertControllerWithTitle:@"API mẫu"
        message:@"Chọn 1 ví dụ → tự điền sẵn ô Object/Text, rồi bấm nút tương ứng để chạy" preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *samples=@[
        @[@"GET /me (id,name,email)",   @"me?fields=id,name,email",                      @"", @"GET  me?fields=id,name,email   → bấm 'GET custom'"],
        @[@"GET quyền token",           @"me/permissions",                              @"", @"GET  me/permissions   → bấm 'GET custom'"],
        @[@"GET pages của acc",         @"me/accounts?fields=id,name,access_token",     @"", @"GET  me/accounts   → bấm 'GET custom'"],
        @[@"GET reaction 1 bài",        @"POST_ID?fields=reactions.summary(true).limit(0)", @"", @"đổi POST_ID → bấm 'GET custom' (xem viewer_reaction)"],
        @[@"GET comments 1 bài",        @"POST_ID/comments?fields=id,message,from",     @"", @"đổi POST_ID → bấm 'GET custom'"],
        @[@"Comment (ID hoặc link phone)", @"https://www.facebook.com/share/p/XXXX/", @"Nội dung comment", @"Object = ID bài HOẶC link copy từ phone (share/p, story.php, reel, fb.watch…). App TỰ chuẩn hoá link → id rồi POST {id}/comments. Bấm 'Comment'"],
        @[@"Reply comment",             @"COMMENT_ID",              @"Nội dung reply",   @"POST  {COMMENT_ID}/comments   → Object = comment id, bấm 'Comment'"],
        @[@"React LOVE (ID/link)",       @"POST_ID",                 @"",                 @"POST  {obj}/reactions type=LOVE   → Object = id/link bài, bấm nút 'LOVE'"],
        @[@"Like 1 bài (ID/link)",       @"POST_ID",                 @"",                 @"POST  {obj}/likes   → Object = id/link bài, bấm 'Like'"],
        @[@"Follow user",               @"UID",                     @"",                 @"POST  {uid}/subscribers   → bấm 'Follow'"],
        @[@"Vào nhóm (join)",           @"https://www.facebook.com/share/g/XXXX/", @"",   @"Object = ID số HOẶC link (web/phone/share/vanity) → bấm 'Join nhóm' (tự resolve ra id; group cần duyệt = gửi yêu cầu, trả true)"],
        @[@"Share link lên tường",      @"https://www.facebook.com/reel/123", @"",       @"Dán LINK vào ô TRÊN → bấm 'Share' (POST me/feed link=). Ô dưới (tuỳ chọn) = caption bài share."],
        @[@"Check AVT (có ảnh chưa)",   @"",                        @"",                 @"GET  me?fields=picture → bấm 'Check AVT' (có 't39.30808' = đã có avatar)"],
        @[@"Upload AVT (bỏ trống = LAN)", @"",   @"",                 @"Bấm 'Upload AVT' luôn: ô TRÊN trống → tự lấy ảnh LAN mặc định; ô DƯỚI trống → caption random. Tự chọn: ô trên = URL ảnh (public/LAN 192.168.*), ô dưới = caption."],
    ];
    for (NSArray *s in samples){
        NSString *name=s[0], *ob=s[1], *tx=s[2], *desc=s[3];
        [ac addAction:[UIAlertAction actionWithTitle:name style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){
            self.objField.text=ob; self.textField.text=tx;
            self.out.text=[NSString stringWithFormat:@"📖 MẪU: %@\n\n%@\n\nObject = %@\nText   = %@\n\n(Đã điền sẵn → bấm nút tương ứng để chạy)",
                name, desc, ob.length?ob:@"(trống)", tx.length?tx:@"(trống)"];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView=self.view;
    ac.popoverPresentationController.sourceRect=CGRectMake(self.view.bounds.size.width/2, self.view.bounds.size.height-60, 1, 1);
    [self presentViewController:ac animated:YES completion:nil];
}
// Object RONG ma goi API object-scope -> path thanh "/likes" -> FB 400 "Object 'likes' does not exist".
// Chan truoc + bao ro thay vi de FB tra 400 kho hieu.
- (NSString *)needObj{
    NSString *o=[self obj];
    if (!o.length){ [self toast:@"❌ Nhập Object ID / UID vào ô trên trước"]; return nil; }
    return o;
}
- (void)doMe{ [self run:@"GET /me" method:@"GET" path:@"me?fields=id,name,email" params:nil]; }
- (void)doComment{ if (![self needObj]) return;
    if (![self txt].length){ [self toast:@"❌ Nhập nội dung comment vào ô dưới"]; return; }
    [self objAct:@"Comment" method:@"POST" edge:@"/comments" params:@{@"message":[self txt]}]; }
- (void)doLike{ [self objAct:@"Like" method:@"POST" edge:@"/likes" params:nil]; }
- (void)doUnlike{ [self objAct:@"Unlike" method:@"DELETE" edge:@"/likes" params:nil]; }
- (void)doFollow{ [self objAct:@"Follow" method:@"POST" edge:@"/subscribers" params:nil]; }
- (void)doShare{ NSString *lnk=[self obj]; NSString *msg=[self txt];
    if (![lnk hasPrefix:@"http"]){ [self toast:@"❌ Dán LINK cần share vào ô TRÊN"]; return; }
    [self.view endEditing:YES];
    gActToken=gToken; gActLabel=@"Acc chính";                // profile share LUON token ACC (tranh dinh page token cu)
    self.out.text=[NSString stringWithFormat:@"… Share (trang cá nhân)\nPOST me/feed link=%@", lnk];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSString *rs=shareAndCheck(lnk,msg);
        dispatch_async(dispatch_get_main_queue(), ^{ self.out.text=[NSString stringWithFormat:@"Share (trang cá nhân)\n%@",rs]; });
    }); }
- (void)doCustomGet{ [self objAct:@"GET custom" method:@"GET" edge:@"" params:nil]; }
// Check AVT: GET /{id or me}?fields=picture -> anh that nam album t39.30808-1 -> co avatar.
- (void)doCheckAvt{
    [self.view endEditing:YES];
    NSString *who=[self obj].length?[self obj]:@"me";
    self.out.text=[NSString stringWithFormat:@"… Check AVT: GET %@?fields=picture", who];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSString *txt=avtCheckText([NSString stringWithFormat:@"Check AVT (%@)",who], avtCheckResult(who));
        dispatch_async(dispatch_get_main_queue(), ^{ self.out.text=txt; });
    });
}
// Upload AVT (acc): ô TRÊN = URL ảnh (công khai / server LAN 192.168.*), ô DƯỚI = caption.
//   Dùng chung avtUploadResult() với HTTP /avt (XXTouch gọi được y hệt, có caption).
- (void)doUploadAvt{
    [self.view endEditing:YES];
    NSString *src=[self obj], *cap=[self txt];
    self.out.text=[NSString stringWithFormat:@"… Upload AVT\nsrc: %@\ncaption: %@", src.length?src:@"(ảnh LAN mặc định)", cap.length?cap:@"(random)"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSDictionary *r=avtUploadResult(src,cap);
        dispatch_async(dispatch_get_main_queue(), ^{ self.out.text=avtResultText(@"Upload AVT", r); });
    });
}
// Vao nhom: POST {GROUP_ID}/members member=<uid cua chinh acc>. group mo = vao luon; group can duyet = gui yeu cau (true).
// Object nhan ID so HOAC link (web/phone/share/vanity) -> tu resolve ra id so (resolveGroupId) tren background.
- (void)doJoinGroup{
    [self.view endEditing:YES];
    NSString *uid=cuserFromCookie(gCookie);
    if (!uid.length){ refreshToken(); uid=cuserFromCookie(gCookie); }
    if (!uid.length){ [self toast:@"❌ Chưa có uid (cookie c_user). FB đã đăng nhập chưa?"]; return; }
    NSString *in=[self obj];
    if (!in.length){ [self toast:@"❌ Nhập GROUP ID / link nhóm vào ô Object"]; return; }
    self.out.text=[NSString stringWithFormat:@"… Join nhóm\nresolve: %@", in];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSString *gid=resolveGroupId(in);
        if (!gid.length){
            dispatch_async(dispatch_get_main_queue(), ^{ self.out.text=[NSString stringWithFormat:@"Join nhóm\n❌ Không resolve được GROUP ID từ:\n%@", in]; });
            return;
        }
        NSString *path=[NSString stringWithFormat:@"%@/members",gid];
        NSInteger code=0; NSString *res=fbCall(@"POST",path,@{@"member":uid},&code);
        if (res.length>4000) res=[res substringToIndex:4000];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.out.text=[NSString stringWithFormat:@"Join nhóm (gid=%@, member=%@)\nPOST %@\n\n[HTTP %ld]\n%@", gid, uid, path, (long)code, res];
        });
    });
}
- (void)react:(NSString *)type{ [self objAct:[@"React " stringByAppendingString:type] method:@"POST" edge:@"/reactions" params:@{@"type":type}]; }
- (void)rLike{ [self react:@"LIKE"]; }
- (void)rLove{ [self react:@"LOVE"]; }
- (void)rHaha{ [self react:@"HAHA"]; }
- (void)rWow{ [self react:@"WOW"]; }
- (void)rSad{ [self react:@"SAD"]; }
- (void)rAngry{ [self react:@"ANGRY"]; }
@end

// ============================================================================
// PHAN 4b: UI RIENG CHO PAGE (tai danh sach page -> chon -> thao tac bang PAGE TOKEN)
// ============================================================================
@implementation PageVC
- (void)viewDidLayoutSubviews{ [super viewDidLayoutSubviews]; self.bgGrad.frame=self.view.bounds; }
- (UIButton *)b:(NSString *)t sel:(SEL)s color:(UIColor *)c{
    UIButton *x=[UIButton buttonWithType:UIButtonTypeSystem]; [x setTitle:t forState:0];
    [x setTitleColor:[UIColor whiteColor] forState:0]; x.backgroundColor=c; x.layer.cornerRadius=12;
    x.titleLabel.font=[UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    x.titleLabel.adjustsFontSizeToFitWidth=YES; x.titleLabel.minimumScaleFactor=0.55;
    [x addTarget:self action:s forControlEvents:UIControlEventTouchUpInside];
    [x.heightAnchor constraintEqualToConstant:42].active=YES; return x;
}
- (UIStackView *)row:(NSArray *)v{ UIStackView *s=[[UIStackView alloc] initWithArrangedSubviews:v];
    s.axis=UILayoutConstraintAxisHorizontal; s.distribution=UIStackViewDistributionFillEqually; s.spacing=6; return s; }
- (UITextField *)f:(NSString *)ph{ UITextField *x=[UITextField new]; x.placeholder=ph; x.borderStyle=UITextBorderStyleRoundedRect;
    x.autocorrectionType=UITextAutocorrectionTypeNo; x.autocapitalizationType=UITextAutocapitalizationTypeNone;
    x.font=[UIFont systemFontOfSize:15]; x.delegate=self; x.backgroundColor=[UIColor colorWithWhite:0.95 alpha:1];
    x.clearButtonMode=UITextFieldViewModeWhileEditing; [x.heightAnchor constraintEqualToConstant:40].active=YES; return x; }
- (UIStackView *)col:(NSArray *)v{ UIStackView *s=[[UIStackView alloc] initWithArrangedSubviews:v];
    s.axis=UILayoutConstraintAxisVertical; s.spacing=8; return s; }
- (UIView *)card:(NSString *)title body:(UIView *)body{ return [self card:title body:body tint:nil]; }
- (UIView *)card:(NSString *)title body:(UIView *)body tint:(UIColor *)tint{
    UIView *c=[UIView new]; c.backgroundColor=[UIColor whiteColor]; c.layer.cornerRadius=14;
    c.layer.borderWidth=1.0; c.layer.borderColor=pHair().CGColor;
    NSMutableArray *subs=[NSMutableArray array];
    if (title.length){
        UILabel *h=[UILabel new]; h.text=title; h.textColor=tint?:pMuted();
        h.font=[UIFont systemFontOfSize:12 weight:UIFontWeightBold];
        if (tint){ UIView *bar=[UIView new]; bar.backgroundColor=tint; bar.layer.cornerRadius=1.5;
            bar.translatesAutoresizingMaskIntoConstraints=NO;
            [NSLayoutConstraint activateConstraints:@[[bar.widthAnchor constraintEqualToConstant:3],[bar.heightAnchor constraintEqualToConstant:14]]];
            UIStackView *hRow=[[UIStackView alloc] initWithArrangedSubviews:@[bar,h]]; hRow.axis=UILayoutConstraintAxisHorizontal; hRow.spacing=6; hRow.alignment=UIStackViewAlignmentCenter;
            [subs addObject:hRow]; }
        else [subs addObject:h];
    }
    [subs addObject:body];
    UIStackView *s=[[UIStackView alloc] initWithArrangedSubviews:subs];
    s.axis=UILayoutConstraintAxisVertical; s.spacing=10; s.translatesAutoresizingMaskIntoConstraints=NO;
    [c addSubview:s];
    [NSLayoutConstraint activateConstraints:@[
        [s.topAnchor constraintEqualToAnchor:c.topAnchor constant:12],
        [s.bottomAnchor constraintEqualToAnchor:c.bottomAnchor constant:-12],
        [s.leadingAnchor constraintEqualToAnchor:c.leadingAnchor constant:12],
        [s.trailingAnchor constraintEqualToAnchor:c.trailingAnchor constant:-12] ]];
    return c;
}
- (BOOL)textFieldShouldReturn:(UITextField *)tf{ [tf resignFirstResponder]; return YES; }

- (void)viewDidLoad{
    [super viewDidLoad];
    self.view.backgroundColor=[UIColor colorWithWhite:0.965 alpha:1];
    CAGradientLayer *gl=[CAGradientLayer layer];
    gl.colors=@[(id)[UIColor colorWithRed:0.98 green:0.98 blue:0.99 alpha:1].CGColor,
                (id)[UIColor colorWithRed:0.95 green:0.95 blue:0.96 alpha:1].CGColor];
    gl.startPoint=CGPointMake(0,0); gl.endPoint=CGPointMake(0,1);
    [self.view.layer insertSublayer:gl atIndex:0]; self.bgGrad=gl;
    UIColor *teal=pInk();
    UIColor *green=pInk();
    UIColor *purple=pSlate();
    UIColor *gray=pSlate();

    UILabel *title=[UILabel new]; title.text=@"Quản lý Page"; title.textColor=teal;
    title.font=[UIFont systemFontOfSize:20 weight:UIFontWeightBold];
    UIButton *close=[UIButton buttonWithType:UIButtonTypeSystem]; [close setTitle:@"✕ Đóng" forState:0];
    [close setTitleColor:gray forState:0]; close.titleLabel.font=[UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [close addTarget:self action:@selector(doClose) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *head=[[UIStackView alloc] initWithArrangedSubviews:@[title,[UIView new],close]];
    head.axis=UILayoutConstraintAxisHorizontal; head.alignment=UIStackViewAlignmentCenter;

    self.status=[UILabel new]; self.status.numberOfLines=0;
    self.status.font=[UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightMedium];

    self.objF=[self f:@"LINK / Object bài  (Comment / Like · Up AVT = URL ảnh)"];
    self.msgF=[self f:@"Nội dung: bài đăng / comment / caption AVT"];

    UIStackView *r1=[self row:@[ [self b:@"Tải danh sách Page" sel:@selector(doLoad) color:pAccent()],
                                 [self b:@"Chọn Page" sel:@selector(doPick) color:purple] ]];
    UIStackView *r2=[self row:@[ [self b:@"Copy token Page" sel:@selector(doCopyTok) color:teal],
                                 [self b:@"Info Page" sel:@selector(doInfoPage) color:purple] ]];
    UIStackView *r3=[self row:@[ [self b:@"Đăng bài" sel:@selector(doPost) color:green],
                                 [self b:@"Comment" sel:@selector(doCmt) color:green],
                                 [self b:@"Like" sel:@selector(doLk) color:green] ]];
    UIColor *orange=pInk();
    UIStackView *rAll=[self row:@[ [self b:@"Xoay vòng TẤT CẢ Page (Like / Follow)" sel:@selector(doRotateMenu) color:orange] ]];
    UIStackView *r5=[self row:@[ [self b:@"Follow" sel:@selector(doFollowP) color:green],
                                 [self b:@"Share bài" sel:@selector(doShareP) color:green] ]];
    UIStackView *r4=[self row:@[ [self b:@"Check AVT" sel:@selector(doCheckAvtPage) color:purple],
                                 [self b:@"Up AVT Page" sel:@selector(doAvtPage) color:green],
                                 [self b:@"</> GET custom" sel:@selector(doCustom) color:gray] ]];

    self.out=[UITextView new]; self.out.editable=NO; self.out.selectable=YES; self.out.scrollEnabled=NO;
    self.out.font=[UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightRegular];
    self.out.backgroundColor=[UIColor colorWithWhite:0.08 alpha:1]; self.out.textColor=[UIColor colorWithWhite:0.92 alpha:1];
    self.out.layer.cornerRadius=14; self.out.textContainerInset=UIEdgeInsetsMake(10,8,10,8);
    [self.out.heightAnchor constraintGreaterThanOrEqualToConstant:150].active=YES;

    // Bọc UIScrollView => màn nhỏ (SE/6S) cuộn được, thanh trạng thái Page luôn hiện.
    UIStackView *v=[[UIStackView alloc] initWithArrangedSubviews:@[
        head,
        [self card:@"CHỌN PAGE" body:[self col:@[self.status, r1, r2]] tint:pAccent()],
        [self card:@"MỤC TIÊU / NỘI DUNG" body:[self col:@[self.objF, self.msgF]] tint:pOrange()],
        [self card:@"TƯƠNG TÁC" body:[self col:@[r3, r5, rAll, r4]] tint:[UIColor colorWithRed:0.20 green:0.56 blue:0.24 alpha:1]],
        self.out]];
    v.axis=UILayoutConstraintAxisVertical; v.spacing=10;
    v.translatesAutoresizingMaskIntoConstraints=NO;
    UIScrollView *sc=[UIScrollView new]; sc.translatesAutoresizingMaskIntoConstraints=NO;
    sc.backgroundColor=[UIColor clearColor]; sc.keyboardDismissMode=UIScrollViewKeyboardDismissModeInteractive; sc.alwaysBounceVertical=YES;
    [sc addSubview:v]; [self.view addSubview:sc];
    UILayoutGuide *g=self.view.safeAreaLayoutGuide, *cg=sc.contentLayoutGuide, *fg=sc.frameLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [sc.topAnchor constraintEqualToAnchor:g.topAnchor constant:8],
        [sc.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [sc.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [sc.bottomAnchor constraintEqualToAnchor:g.bottomAnchor],
        [v.topAnchor constraintEqualToAnchor:cg.topAnchor constant:2],
        [v.bottomAnchor constraintEqualToAnchor:cg.bottomAnchor constant:-10],
        [v.leadingAnchor constraintEqualToAnchor:cg.leadingAnchor constant:10],
        [v.trailingAnchor constraintEqualToAnchor:cg.trailingAnchor constant:-10],
        [v.widthAnchor constraintEqualToAnchor:fg.widthAnchor constant:-20] ]];
    [self showStatus];
    self.out.text=@"Bấm 'Tải danh sách Page' để lấy các page acc đang quản trị.\nSau đó mọi thao tác sẽ dùng PAGE TOKEN (đăng với tư cách page).";
    UITapGestureRecognizer *kb=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismissKb)];
    kb.cancelsTouchesInView=NO; [self.view addGestureRecognizer:kb];   // tap ra ngoai = tat ban phim
}
- (void)toast:(NSString *)m{
    UILabel *l=[UILabel new]; l.text=m; l.textColor=[UIColor whiteColor]; l.numberOfLines=0;
    l.backgroundColor=[[UIColor blackColor] colorWithAlphaComponent:0.85]; l.textAlignment=NSTextAlignmentCenter;
    l.font=[UIFont systemFontOfSize:14 weight:UIFontWeightSemibold]; l.layer.cornerRadius=10; l.clipsToBounds=YES;
    l.translatesAutoresizingMaskIntoConstraints=NO; [self.view addSubview:l];
    [NSLayoutConstraint activateConstraints:@[
        [l.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [l.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-24],
        [l.widthAnchor constraintLessThanOrEqualToAnchor:self.view.widthAnchor multiplier:0.86],
        [l.heightAnchor constraintGreaterThanOrEqualToConstant:40] ]];
    l.alpha=0; [UIView animateWithDuration:0.2 animations:^{ l.alpha=1; } completion:^(BOOL f){
        [UIView animateWithDuration:0.3 delay:1.5 options:0 animations:^{ l.alpha=0; } completion:^(BOOL f2){ [l removeFromSuperview]; }]; }];
}
- (void)showStatus{
    if (self.selTok.length){
        NSString *th=self.selTok.length>16?[self.selTok substringToIndex:16]:self.selTok;
        self.status.text=[NSString stringWithFormat:@"🟢 Page: %@\nid=%@\npage_token=%lu  %@…", self.selName, self.selId, (unsigned long)self.selTok.length, th];
    } else {
        self.status.text=[NSString stringWithFormat:@"⚪️ Chưa chọn page.  (acc token=%lu)\nBấm 'Tải danh sách Page'.", (unsigned long)gToken.length];
    }
}
- (void)doClose{ gActToken=gToken; gActLabel=@"Acc chính"; [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)dismissKb{ [self.view endEditing:YES]; }

// Lấy danh sách page bằng ACC token
- (void)doLoad{
    [self.view endEditing:YES];
    self.out.text=@"… GET /me/accounts (bằng acc token)";
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        gActToken=gToken;   // dung acc token de liet ke page
        NSInteger code=0; NSString *res=fbCall(@"GET",@"me/accounts?fields=id,name,access_token,category",nil,&code);
        NSMutableArray *ps=[NSMutableArray array];
        NSData *jd=[res dataUsingEncoding:NSUTF8StringEncoding];
        id o=jd?[NSJSONSerialization JSONObjectWithData:jd options:0 error:nil]:nil;
        id data=[o isKindOfClass:[NSDictionary class]]?o[@"data"]:nil;
        if ([data isKindOfClass:[NSArray class]]) for (id p in data){ if ([p isKindOfClass:[NSDictionary class]] && p[@"access_token"]) [ps addObject:p]; }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.pages=ps;
            if (ps.count==0){ self.out.text=[NSString stringWithFormat:@"[HTTP %ld]\n%@\n\n❌ Acc không quản trị page nào.",(long)code,res]; return; }
            [self selectIdx:0];
            self.out.text=[NSString stringWithFormat:@"✅ Tìm thấy %lu page. Đã chọn: %@\n(bấm '📑 Chọn Page' nếu muốn đổi page)",(unsigned long)ps.count,self.selName];
        });
    });
}
- (void)selectIdx:(NSInteger)i{
    if (i<0 || i>=(NSInteger)self.pages.count) return;
    NSDictionary *p=self.pages[i];
    self.selId=p[@"id"]; self.selName=p[@"name"]?:@"?"; self.selTok=p[@"access_token"];
    gActToken=self.selTok; gActLabel=[@"Page: " stringByAppendingString:self.selName];
    [self showStatus];
}
- (void)doPick{
    if (self.pages.count==0){ [self toast:@"❌ Bấm 'Tải danh sách Page' trước"]; return; }
    UIAlertController *ac=[UIAlertController alertControllerWithTitle:@"Chọn Page" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSInteger i=0;i<(NSInteger)self.pages.count;i++){
        NSDictionary *p=self.pages[i]; NSInteger idx=i;
        [ac addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@  (%@)",p[@"name"],p[@"category"]?:@"?"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){ [self selectIdx:idx]; [self toast:[@"✅ " stringByAppendingString:self.selName]]; }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView=self.view;
    ac.popoverPresentationController.sourceRect=CGRectMake(self.view.bounds.size.width/2,self.view.bounds.size.height/2,1,1);
    [self presentViewController:ac animated:YES completion:nil];
}
- (void)doCopyTok{ if (!self.selTok.length){ [self toast:@"❌ Chưa chọn page"]; return; }
    [UIPasteboard generalPasteboard].string=[NSString stringWithFormat:@"%@|%@",gCookie,self.selTok];
    [self toast:@"✅ Đã copy cookie|page_token"]; }
- (NSString *)obj{ return [self.objF.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]?:@""; }
- (NSString *)msg{ return self.msgF.text?:@""; }
// Goi API voi PAGE TOKEN (ep gActToken=selTok)
- (void)runP:(NSString *)label method:(NSString *)m path:(NSString *)p params:(NSDictionary *)pr{
    if (!self.selTok.length){ [self toast:@"❌ Tải + chọn Page trước"]; return; }
    [self.view endEditing:YES];
    NSString *tok=self.selTok, *nm=self.selName;
    self.out.text=[NSString stringWithFormat:@"… %@ (như Page %@)\n%@ %@", label, nm, m, p];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        gActToken=tok;   // ep page token cho fbCall
        NSInteger code=0; NSString *res=fbCall(m,p,pr,&code);
        if (res.length>4000) res=[res substringToIndex:4000];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.out.text=[NSString stringWithFormat:@"%@  (PAGE: %@)\n%@ %@\n\n[HTTP %ld]\n%@", label, nm, m, p, (long)code, res]; });
    });
}
// Giong runP nhung TU chuan hoa Object (link bai copy tu phone) -> id truoc, roi {id}{edge} (page token).
- (void)runPEdge:(NSString *)label method:(NSString *)m edge:(NSString *)edge params:(NSDictionary *)pr{
    if (!self.selTok.length){ [self toast:@"❌ Tải + chọn Page trước"]; return; }
    NSString *raw=[self obj];
    if (!raw.length){ [self toast:@"❌ Nhập Object (ID / link bài) vào ô trên"]; return; }
    [self.view endEditing:YES];
    NSString *tok=self.selTok, *nm=self.selName;
    BOOL url=[raw hasPrefix:@"http"]||([raw rangeOfString:@"facebook.com"].location!=NSNotFound)||([raw rangeOfString:@"fb.watch"].location!=NSNotFound);
    self.out.text=[NSString stringWithFormat:@"… %@ (Page %@)\nObject: %@%@", label, nm, raw, url?@"\n(đang chuẩn hoá link…)":@""];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        gActToken=tok;   // ep page token TRUOC (resolveObject fetch cookie; canonicalId GET bang page token)
        NSString *o=canonicalId(resolveObject(raw));
        NSString *path=edge.length?[NSString stringWithFormat:@"%@%@",o,edge]:o;
        NSInteger code=0; NSString *res=fbCall(m,path,pr,&code);
        if (res.length>4000) res=[res substringToIndex:4000];
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *rsv=[o isEqualToString:raw]?@"":[NSString stringWithFormat:@"  →  %@",o];
            self.out.text=[NSString stringWithFormat:@"%@  (PAGE: %@)\nObject: %@%@\n%@ %@\n\n[HTTP %ld]\n%@", label, nm, raw, rsv, m, path, (long)code, res]; });
    });
}
- (void)doInfoPage{ if (!self.selId.length){ [self toast:@"❌ Chưa chọn page"]; return; }
    [self runP:@"Info Page" method:@"GET" path:[NSString stringWithFormat:@"v19.0/%@?fields=id,name,category,fan_count,followers_count,link,about",self.selId] params:nil]; }
- (void)doPost{ if (![self msg].length){ [self toast:@"❌ Nhập nội dung bài ở ô dưới"]; return; }
    [self runP:@"Đăng bài" method:@"POST" path:@"me/feed" params:@{@"message":[self msg]}]; }
- (void)doCmt{ if (![self obj].length){ [self toast:@"❌ Nhập Object (ID/link bài) vào ô trên"]; return; }
    if (![self msg].length){ [self toast:@"❌ Nhập nội dung comment"]; return; }
    [self runPEdge:@"Comment" method:@"POST" edge:@"/comments" params:@{@"message":[self msg]}]; }
- (void)doLk{ [self runPEdge:@"Like" method:@"POST" edge:@"/likes" params:nil]; }
- (void)doCustom{ [self runPEdge:@"GET custom" method:@"GET" edge:@"" params:nil]; }
// Like/Follow XOAY VONG (UI): 1 nut -> action sheet chon Like/Follow; dung chung loi
// pagesRotateResult() voi HTTP /likeall /followall.
- (void)doRotateMenu{
    if (self.pages.count==0){ [self toast:@"❌ Bấm 'Tải danh sách Page' trước"]; return; }
    if (![self obj].length){ [self toast:@"❌ Nhập Object (ID / link bài) vào ô trên"]; return; }
    UIAlertController *ac=[UIAlertController alertControllerWithTitle:@"Xoay vòng tất cả Page"
        message:[NSString stringWithFormat:@"%lu page sẽ thao tác với Object ở ô trên",(unsigned long)self.pages.count]
        preferredStyle:UIAlertControllerStyleActionSheet];
    [ac addAction:[UIAlertAction actionWithTitle:@"Like tất cả page" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){ [self rotateAll:@"/likes" title:@"👍🔁 Like xoay vòng"]; }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Follow tất cả page" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){ [self rotateAll:@"/subscribers" title:@"➕🔁 Follow xoay vòng"]; }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView=self.view;
    ac.popoverPresentationController.sourceRect=CGRectMake(self.view.bounds.size.width/2,self.view.bounds.size.height/2,1,1);
    [self presentViewController:ac animated:YES completion:nil];
}
- (void)rotateAll:(NSString *)edge title:(NSString *)title{
    if (self.pages.count==0){ [self toast:@"❌ Bấm 'Tải danh sách Page' trước"]; return; }
    if (![self obj].length){ [self toast:@"❌ Nhập Object (ID / link bài) vào ô trên"]; return; }
    [self.view endEditing:YES];
    NSArray *pgs=self.pages; NSString *raw=[self obj];
    NSString *keep=self.selTok.length?self.selTok:gToken;   // tra token page dang chon sau khi xong
    self.out.text=[NSString stringWithFormat:@"… %@ %lu page\nObject: %@\n(đang chạy…)", title,(unsigned long)pgs.count,raw];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSDictionary *r=pagesRotateResult(pgs,raw,edge);
        NSString *txt=pagesRotateText(title,r);
        dispatch_async(dispatch_get_main_queue(), ^{ gActToken=keep; self.out.text=txt; });
    });
}
// Follow: Page theo doi 1 uid/target (POST {obj}/subscribers, page token). Object = id/link.
- (void)doFollowP{ [self runPEdge:@"Follow" method:@"POST" edge:@"/subscribers" params:nil]; }
// Share bai: dang 1 link len feed CUA PAGE (me/feed link=, page token). Link o o TREN (raw), caption o DUOI.
- (void)doShareP{ if (!self.selTok.length){ [self toast:@"❌ Tải + chọn Page trước"]; return; }
    NSString *lnk=[self obj]; NSString *msg=[self msg]; NSString *tok=self.selTok, *nm=self.selName?:@"?";
    if (![lnk hasPrefix:@"http"]){ [self toast:@"❌ Dán LINK cần share vào ô TRÊN"]; return; }
    [self.view endEditing:YES];
    self.out.text=[NSString stringWithFormat:@"… Share bài (Page: %@)\nPOST me/feed link=%@", nm, lnk];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        gActToken=tok;   // ep page token
        NSString *rs=shareAndCheck(lnk,msg);
        dispatch_async(dispatch_get_main_queue(), ^{ self.out.text=[NSString stringWithFormat:@"Share bài (Page: %@)\n%@",nm,rs]; });
    }); }
// Check AVT cua Page (dung page token): GET {page_id}?fields=picture
- (void)doCheckAvtPage{
    if (!self.selId.length){ [self toast:@"❌ Chưa chọn page"]; return; }
    NSString *tok=self.selTok, *nm=self.selName, *pid=self.selId;
    [self.view endEditing:YES];
    self.out.text=[NSString stringWithFormat:@"… Check AVT Page %@\nGET %@?fields=picture", nm, pid];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        gActToken=tok;
        NSString *txt=avtCheckText([NSString stringWithFormat:@"Check AVT Page %@",nm], avtCheckResult(pid));
        dispatch_async(dispatch_get_main_queue(), ^{ self.out.text=txt; });
    });
}
// Up AVT cho Page (page token): set gActToken=page token rồi dùng chung avtUploadResult() (me/photos=page).
- (void)doAvtPage{
    if (!self.selTok.length){ [self toast:@"❌ Tải + chọn Page trước"]; return; }
    NSString *src=[self obj], *cap=[self msg], *tok=self.selTok, *nm=self.selName;
    [self.view endEditing:YES];
    self.out.text=[NSString stringWithFormat:@"… Up AVT Page %@\nsrc: %@\ncaption: %@", nm, src.length?src:@"(ảnh LAN mặc định)", cap.length?cap:@"(random)"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        gActToken=tok;   // page token cho cả luồng
        NSDictionary *r=avtUploadResult(src,cap);
        dispatch_async(dispatch_get_main_queue(), ^{ self.out.text=avtResultText([NSString stringWithFormat:@"Up AVT Page %@",nm], r); });
    });
}
@end

// ============================================================================
// PHAN 5: FarmVC - Trang FARM JOB (Trao Doi Tuong Tac). Chon Page/Acc -> Cau hinh UID -> Chay Job -> Dung.
//   Farm bang PAGE TOKEN (gActToken=selTok) HOAC ACC CHINH (gToken, uid=profile). Acc chinh cmt/like bai nguoi khac OK; page thi 403.
// ============================================================================
@implementation FarmVC
- (void)viewDidLayoutSubviews{ [super viewDidLayoutSubviews]; self.bgGrad.frame=self.view.bounds; }
- (UIButton *)b:(NSString *)t sel:(SEL)s color:(UIColor *)c{
    UIButton *x=[UIButton buttonWithType:UIButtonTypeSystem]; [x setTitle:t forState:0];
    [x setTitleColor:[UIColor whiteColor] forState:0]; x.backgroundColor=c;
    x.titleLabel.font=[UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]; x.layer.cornerRadius=12;
    x.titleLabel.adjustsFontSizeToFitWidth=YES; x.titleLabel.minimumScaleFactor=0.55; x.titleLabel.textAlignment=NSTextAlignmentCenter;
    [x addTarget:self action:s forControlEvents:UIControlEventTouchUpInside];
    [x.heightAnchor constraintEqualToConstant:44].active=YES; return x;
}
- (UITextField *)f:(NSString *)ph{ UITextField *x=[UITextField new]; x.placeholder=ph; x.borderStyle=UITextBorderStyleRoundedRect;
    x.autocorrectionType=UITextAutocorrectionTypeNo; x.autocapitalizationType=UITextAutocapitalizationTypeNone;
    x.font=[UIFont systemFontOfSize:15]; x.delegate=self; x.backgroundColor=[UIColor colorWithWhite:0.95 alpha:1];
    x.clearButtonMode=UITextFieldViewModeWhileEditing; [x.heightAnchor constraintEqualToConstant:40].active=YES; return x; }
- (UIStackView *)row:(NSArray *)a{ UIStackView *s=[[UIStackView alloc] initWithArrangedSubviews:a];
    s.axis=UILayoutConstraintAxisHorizontal; s.distribution=UIStackViewDistributionFillEqually; s.spacing=6; return s; }
- (UIView *)card:(NSString *)title body:(UIView *)body{ return [self card:title body:body tint:nil]; }
- (UIView *)card:(NSString *)title body:(UIView *)body tint:(UIColor *)tint{
    UIView *c=[UIView new]; c.backgroundColor=[UIColor whiteColor]; c.layer.cornerRadius=14;
    c.layer.borderWidth=1.0; c.layer.borderColor=pHair().CGColor;
    UILabel *h=[UILabel new]; h.text=title; h.textColor=tint?:pMuted();
    h.font=[UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    UIView *bar=nil;
    if (tint){ bar=[UIView new]; bar.backgroundColor=tint; bar.layer.cornerRadius=1.5;
        bar.translatesAutoresizingMaskIntoConstraints=NO;
        [NSLayoutConstraint activateConstraints:@[[bar.widthAnchor constraintEqualToConstant:3],[bar.heightAnchor constraintEqualToConstant:14]]]; }
    UIStackView *hRow;
    if (bar){ hRow=[[UIStackView alloc] initWithArrangedSubviews:@[bar,h]]; hRow.axis=UILayoutConstraintAxisHorizontal; hRow.spacing=6; hRow.alignment=UIStackViewAlignmentCenter; }
    UIStackView *s=[[UIStackView alloc] initWithArrangedSubviews:@[bar?hRow:h,body]];
    s.axis=UILayoutConstraintAxisVertical; s.spacing=10; s.translatesAutoresizingMaskIntoConstraints=NO;
    [c addSubview:s];
    [NSLayoutConstraint activateConstraints:@[
        [s.topAnchor constraintEqualToAnchor:c.topAnchor constant:12],
        [s.bottomAnchor constraintEqualToAnchor:c.bottomAnchor constant:-12],
        [s.leadingAnchor constraintEqualToAnchor:c.leadingAnchor constant:12],
        [s.trailingAnchor constraintEqualToAnchor:c.trailingAnchor constant:-12] ]];
    return c;
}
- (BOOL)textFieldShouldReturn:(UITextField *)tf{ [tf resignFirstResponder]; return YES; }
- (NSString *)trim:(NSString *)s{ return [(s?:@"") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]; }
- (void)dismissKb{ [self.view endEditing:YES]; }
- (void)toggleUnit{ self.delayMin=!self.delayMin; [self.unitBtn setTitle:(self.delayMin?@"Phút ⇄":@"Giây ⇄") forState:0]; [self toast:self.delayMin?@"Delay tính theo PHÚT":@"Delay tính theo GIÂY"]; }
- (void)applyRotUI{   // nhan + mau nut Xoay theo trang thai (tat / Acc+Page / chi Page)
    NSString *t=!self.rotatePages?@"Đồng loạt: TẮT":(self.rotIncludeSelf?@"Đồng loạt: Acc+Page":@"Đồng loạt: Chỉ Page");
    [self.rotBtn setTitle:t forState:0];
    self.rotBtn.backgroundColor=self.rotatePages?pAccent():pSlate();
}
- (void)toggleRotate{
    if (!self.rotatePages){ self.rotatePages=YES; self.rotIncludeSelf=NO; }
    else if (!self.rotIncludeSelf){ self.rotIncludeSelf=YES; }
    else { self.rotatePages=NO; self.rotIncludeSelf=NO; }
    [self applyRotUI];
    [self toast:!self.rotatePages?@"Tắt đồng loạt — chỉ farm đối tượng đang chọn":(self.rotIncludeSelf?@"Đồng loạt Acc + TẤT CẢ page":@"Đồng loạt CHỈ tất cả Page")];
    [self showStatus];
}
- (void)setRotateAll:(BOOL)withSelf{                    // tu picker: bat xoay (co/khong gom acc chinh)
    self.rotatePages=YES; self.rotIncludeSelf=withSelf;
    [self applyRotUI]; [self showStatus];
    [self toast:withSelf?@"✅ Đồng loạt Acc + TẤT CẢ page":@"✅ Đồng loạt CHỈ tất cả Page"];
}
- (void)nvcTokChanged{ setNvcToken([self trim:self.nvcTokF.text]); }
- (NSString *)srvLabel{
    switch(self.farmServer){ case 1: return @"Server: NVC"; case 2: return @"Server: Cả hai"; default: return @"Server: TĐTT"; }
}
- (UIColor *)srvColor{
    switch(self.farmServer){ case 1: return pNvc(); case 2: return pDual(); default: return pAccent(); }
}
- (void)toggleServer{
    self.farmServer=(self.farmServer+1)%3;
    [self.srvBtn setTitle:[self srvLabel] forState:0];
    self.srvBtn.backgroundColor=[self srvColor];
    NSArray *names=@[@"Chỉ TĐTT (Trao Đổi Tương Tác)",@"Chỉ NVC (Nhiệm Vụ Chéo)",@"Cả hai (xen kẽ TĐTT ↔ NVC)"];
    [self toast:names[self.farmServer]];
    [self showStatus];
}
- (void)toggleReactCmt{
    self.reactOnCmt=!self.reactOnCmt;
    [self.reactCmtBtn setTitle:(self.reactOnCmt?@"Reaction/Like: vào COMMENT":@"Reaction/Like: vào BÀI") forState:0];
    self.reactCmtBtn.backgroundColor=self.reactOnCmt?pAccent():pSlate();
    [self toast:self.reactOnCmt?@"Like/cảm xúc thả vào BÌNH LUẬN (field _cmt)":@"Like/cảm xúc thả vào BÀI VIẾT"];
}
- (UIColor *)chipColorOn:(NSString *)field{
    if ([field isEqualToString:@"commentfb"]) return [UIColor colorWithRed:0.20 green:0.56 blue:0.24 alpha:1];
    if ([field isEqualToString:@"follow_all"]) return pOrange();
    return pAccent();
}
- (void)toggleType:(UIButton *)b{
    if (b.tag<0 || b.tag>=(NSInteger)self.typeDefs.count) return;
    NSString *f=self.typeDefs[b.tag][1]; BOOL on=[self.farmTypes containsObject:f];
    if (on) [self.farmTypes removeObject:f]; else [self.farmTypes addObject:f];
    b.backgroundColor=on?pSlate():[self chipColorOn:f];
    if (!on && [f isEqualToString:@"commentfb"]) [self toast:[NSString stringWithFormat:@"⚠️ CMT (page thường 403) · nước: %@",[self cmtName:self.cmtCountry]]];
}
// vn = de tron (commentfb), con lai them suffix _all/_thailand/_us
- (NSString *)cmtName:(NSString *)c{
    if ([c isEqualToString:@"vn"]) return @"🇻🇳 VN";
    if ([c isEqualToString:@"thailand"]) return @"🇹🇭 Thái";
    if ([c isEqualToString:@"us"]) return @"🇺🇸 Mỹ";
    return @"Tất cả";
}
- (NSString *)cmtFieldFor:(NSString *)c{ return [c isEqualToString:@"vn"]?@"commentfb":[@"commentfb_" stringByAppendingString:(c?:@"all")]; }
- (void)doCmtCountry{
    [self.view endEditing:YES];
    UIAlertController *ac=[UIAlertController alertControllerWithTitle:@"CMT theo quốc gia page" message:@"Chọn nước/ngôn ngữ của comment để farm (khớp page)" preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSArray *o in @[@[@"🇻🇳 Việt Nam",@"vn"],@[@"Tất cả",@"all"],@[@"🇹🇭 Thái Lan",@"thailand"],@[@"🇺🇸 Mỹ",@"us"]]){
        [ac addAction:[UIAlertAction actionWithTitle:o[0] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){
            self.cmtCountry=o[1];
            [self.cmtBtn setTitle:[NSString stringWithFormat:@"CMT nước: %@",[self cmtName:o[1]]] forState:0];
            if (![self.farmTypes containsObject:@"commentfb"]) [self toast:@"ℹ️ Bấm chip CMT để bật farm comment"];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView=self.cmtBtn; ac.popoverPresentationController.sourceRect=self.cmtBtn.bounds;
    [self presentViewController:ac animated:YES completion:nil];
}
- (NSString *)currentFields{
    NSMutableArray *a=[NSMutableArray array];
    static NSSet *REACT; static dispatch_once_t o; dispatch_once(&o,^{ REACT=[NSSet setWithArray:@[@"like",@"love",@"haha",@"wow",@"sad",@"angry"]]; });
    for (NSArray *d in self.typeDefs){
        NSString *f=d[1]; if (![self.farmTypes containsObject:f]) continue;
        if ([f isEqualToString:@"commentfb"]) f=[self cmtFieldFor:self.cmtCountry];   // CMT -> field theo quoc gia
        else if (self.reactOnCmt){                                                    // reaction/like -> tha vao COMMENT: <e>_cmt_all
            NSString *base=[f hasSuffix:@"_all"]?[f substringToIndex:f.length-4]:f;
            if ([REACT containsObject:base]) f=[base stringByAppendingString:@"_cmt_all"];
        }
        [a addObject:f];
    }
    return a.count?[a componentsJoinedByString:@","]:TDTT_FIELDS;   // khong chon gi -> dung bo mac dinh
}

- (void)viewDidLoad{
    [super viewDidLoad];
    self.view.backgroundColor=[UIColor colorWithWhite:0.965 alpha:1];
    CAGradientLayer *gl=[CAGradientLayer layer];
    gl.colors=@[(id)[UIColor colorWithRed:0.98 green:0.98 blue:0.99 alpha:1].CGColor,
                (id)[UIColor colorWithRed:0.95 green:0.95 blue:0.96 alpha:1].CGColor];
    gl.startPoint=CGPointMake(0,0); gl.endPoint=CGPointMake(0,1);
    [self.view.layer insertSublayer:gl atIndex:0]; self.bgGrad=gl;
    UIColor *fbblue=pAccent();
    UIColor *purple=pSlate();
    UIColor *red=pRed();
    UIColor *gray=pSlate();

    UILabel *title=[UILabel new]; title.text=@"Farm Job"; title.textColor=pInk();
    title.font=[UIFont systemFontOfSize:20 weight:UIFontWeightBold];
    UIButton *close=[UIButton buttonWithType:UIButtonTypeSystem]; [close setTitle:@"✕ Đóng" forState:0];
    [close setTitleColor:gray forState:0]; close.titleLabel.font=[UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [close addTarget:self action:@selector(doClose) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *head=[[UIStackView alloc] initWithArrangedSubviews:@[title,[UIView new],close]];
    head.axis=UILayoutConstraintAxisHorizontal; head.alignment=UIStackViewAlignmentCenter;

    self.status=[UILabel new]; self.status.numberOfLines=0;
    self.status.font=[UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightMedium];
    UIView *card=[UIView new]; card.backgroundColor=[UIColor whiteColor]; card.layer.cornerRadius=14;
    card.layer.borderWidth=1.0; card.layer.borderColor=pHair().CGColor;
    self.status.translatesAutoresizingMaskIntoConstraints=NO; [card addSubview:self.status];
    [NSLayoutConstraint activateConstraints:@[
        [self.status.topAnchor constraintEqualToAnchor:card.topAnchor constant:9],
        [self.status.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-9],
        [self.status.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12],
        [self.status.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12] ]];

    self.tokF=[self f:@"TĐTT token  (Bearer xxx|yyy)"]; self.tokF.text=tdttToken();
    [self.tokF addTarget:self action:@selector(tokChanged) forControlEvents:UIControlEventEditingChanged];
    self.nvcTokF=[self f:@"NVC token  (nvc_sk_...)"]; self.nvcTokF.text=nvcToken();
    [self.nvcTokF addTarget:self action:@selector(nvcTokChanged) forControlEvents:UIControlEventEditingChanged];
    self.farmServer=0;
    self.srvBtn=[self b:[self srvLabel] sel:@selector(toggleServer) color:fbblue];
    self.uidF=[self f:@"UID / link (trống = dùng Acc chính hoặc Page đang chọn)"];
    self.countF=[self f:@"Số lần (0=∞)"]; self.countF.keyboardType=UIKeyboardTypeNumberPad;
    self.delayF=[self f:@"Delay"]; self.delayF.keyboardType=UIKeyboardTypeDecimalPad;
    self.unitBtn=[self b:@"Giây ⇄" sel:@selector(toggleUnit) color:gray];
    [self.unitBtn.widthAnchor constraintEqualToConstant:86].active=YES;
    UIStackView *drow=[[UIStackView alloc] initWithArrangedSubviews:@[self.countF, self.delayF, self.unitBtn]];
    drow.axis=UILayoutConstraintAxisHorizontal; drow.spacing=6; drow.alignment=UIStackViewAlignmentCenter;
    [self.delayF.widthAnchor constraintEqualToAnchor:self.countF.widthAnchor].active=YES;   // 2 o rong bang nhau, nut don vi co dinh

    self.rotBtn=[self b:@"Xoay: TẮT" sel:@selector(toggleRotate) color:gray];
    UIStackView *r0=[self row:@[ [self b:@"Chọn Page/Acc" sel:@selector(doPickPage) color:purple], self.rotBtn ]];
    UIButton *cfgBtn=[self b:@"⚙️ Cấu hình UID" sel:@selector(doConfig) color:pOrange()];
    UIButton *cfgAllBtn=[self b:@"🔄 Setup TẤT CẢ Page" sel:@selector(doConfigAll) color:pDual()];
    UIStackView *cfgRow=[self row:@[cfgBtn, cfgAllBtn]];
    // CTA chinh + Dung: nut lon noi bat, mau xanh/do tach biet
    UIButton *runBtn=[UIButton buttonWithType:UIButtonTypeSystem]; [runBtn setTitle:@"▶  Chạy Job" forState:0];
    [runBtn setTitleColor:[UIColor whiteColor] forState:0]; runBtn.backgroundColor=fbblue;
    runBtn.titleLabel.font=[UIFont systemFontOfSize:17 weight:UIFontWeightBold]; runBtn.layer.cornerRadius=14;
    [runBtn addTarget:self action:@selector(doRun) forControlEvents:UIControlEventTouchUpInside];
    [runBtn.heightAnchor constraintEqualToConstant:52].active=YES;
    UIButton *stopBtn=[UIButton buttonWithType:UIButtonTypeSystem]; [stopBtn setTitle:@"■ Dừng" forState:0];
    [stopBtn setTitleColor:[UIColor whiteColor] forState:0]; stopBtn.backgroundColor=red;
    stopBtn.titleLabel.font=[UIFont systemFontOfSize:16 weight:UIFontWeightSemibold]; stopBtn.layer.cornerRadius=14;
    [stopBtn addTarget:self action:@selector(doStop) forControlEvents:UIControlEventTouchUpInside];
    [stopBtn.heightAnchor constraintEqualToConstant:52].active=YES;
    [stopBtn.widthAnchor constraintEqualToConstant:118].active=YES;
    UIStackView *actRow=[[UIStackView alloc] initWithArrangedSubviews:@[runBtn,stopBtn]];
    actRow.axis=UILayoutConstraintAxisHorizontal; actRow.spacing=8; actRow.alignment=UIStackViewAlignmentFill;

    // Chon loai tuong tac farm: chip bam chon -> chi get + xoay cac loai duoc tich.
    // Chi giu action CHAY DUOC tren LINK KHACH (bai nguoi khac). Da BO "Care" (REST #200 tren object
    //   nguoi khac — chi set duoc tren bai CUA MINH). Emoji de nhan dien nhanh, chuyen nghiep hon.
    self.typeDefs=@[ @[@"💬 CMT",@"commentfb"], @[@"👍 Like",@"like_all"], @[@"❤️ Love",@"love_all"],
                     @[@"😆 Haha",@"haha_all"], @[@"😮 Wow",@"wow_all"], @[@"😢 Sad",@"sad_all"],
                     @[@"😡 Angry",@"angry_all"], @[@"➕ Follow",@"follow_all"] ];
    self.farmTypes=[NSMutableSet setWithArray:@[@"commentfb",@"like_all"]];  // mac dinh: chi CMT (VN) + Like, con lai OFF
    self.typeBtns=[NSMutableArray array];
    NSMutableArray *typeRows=[NSMutableArray array]; NSMutableArray *cur=[NSMutableArray array];
    for (NSInteger i=0;i<(NSInteger)self.typeDefs.count;i++){
        NSArray *d=self.typeDefs[i]; BOOL on=[self.farmTypes containsObject:d[1]];
        UIButton *tb=[UIButton buttonWithType:UIButtonTypeSystem]; [tb setTitle:d[0] forState:0];
        [tb setTitleColor:[UIColor whiteColor] forState:0]; tb.backgroundColor=on?[self chipColorOn:d[1]]:pSlate();
        tb.titleLabel.font=[UIFont systemFontOfSize:12 weight:UIFontWeightSemibold]; tb.layer.cornerRadius=9;
        tb.titleLabel.adjustsFontSizeToFitWidth=YES; tb.titleLabel.minimumScaleFactor=0.6; tb.tag=i;
        [tb addTarget:self action:@selector(toggleType:) forControlEvents:UIControlEventTouchUpInside];
        [tb.heightAnchor constraintEqualToConstant:34].active=YES;
        [self.typeBtns addObject:tb]; [cur addObject:tb];
        if (cur.count==3){ [typeRows addObject:[self row:cur]]; cur=[NSMutableArray array]; }
    }
    if (cur.count) [typeRows addObject:[self row:cur]];
    self.cmtCountry=@"vn";   // mac dinh CMT Viet Nam; bam nut doi theo quoc gia page
    self.cmtBtn=[UIButton buttonWithType:UIButtonTypeSystem];
    [self.cmtBtn setTitle:[NSString stringWithFormat:@"CMT nước: %@",[self cmtName:self.cmtCountry]] forState:0];
    [self.cmtBtn setTitleColor:[UIColor whiteColor] forState:0]; self.cmtBtn.backgroundColor=gray;
    self.cmtBtn.titleLabel.font=[UIFont systemFontOfSize:12 weight:UIFontWeightSemibold]; self.cmtBtn.layer.cornerRadius=9;
    self.cmtBtn.titleLabel.adjustsFontSizeToFitWidth=YES; self.cmtBtn.titleLabel.minimumScaleFactor=0.6;
    [self.cmtBtn addTarget:self action:@selector(doCmtCountry) forControlEvents:UIControlEventTouchUpInside];
    [self.cmtBtn.heightAnchor constraintEqualToConstant:34].active=YES;
    [self.cmtBtn.widthAnchor constraintEqualToConstant:150].active=YES;
    self.reactOnCmt=NO;                                     // mac dinh tha reaction/like vao BAI
    self.reactCmtBtn=[self b:@"Reaction/Like: vào BÀI" sel:@selector(toggleReactCmt) color:gray];
    UIButton *casinoBtn=[self b:@"Sửa từ khoá casino (chặn cmt cờ bạc)" sel:@selector(doEditCasino) color:gray];
    UILabel *tHdr=[UILabel new]; tHdr.text=@"Loại tương tác:";
    tHdr.font=[UIFont systemFontOfSize:13 weight:UIFontWeightSemibold]; tHdr.textColor=pMuted();
    UIStackView *tHead=[[UIStackView alloc] initWithArrangedSubviews:@[tHdr,[UIView new],self.cmtBtn]];
    tHead.axis=UILayoutConstraintAxisHorizontal; tHead.alignment=UIStackViewAlignmentCenter; tHead.spacing=6;

    self.statLbl=[UILabel new]; self.statLbl.numberOfLines=1; self.statLbl.textAlignment=NSTextAlignmentCenter;
    self.statLbl.backgroundColor=[UIColor colorWithWhite:0.12 alpha:1]; self.statLbl.layer.cornerRadius=10; self.statLbl.clipsToBounds=YES;
    [self.statLbl.heightAnchor constraintEqualToConstant:34].active=YES; self.statLbl.hidden=YES;

    self.out=[UITextView new]; self.out.editable=NO; self.out.selectable=YES;
    self.out.font=[UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    self.out.backgroundColor=[UIColor colorWithWhite:0.08 alpha:1]; self.out.textColor=[UIColor colorWithWhite:0.92 alpha:1];
    self.out.layer.cornerRadius=14; self.out.textContainerInset=UIEdgeInsetsMake(10,8,10,8);
    [self.out.heightAnchor constraintGreaterThanOrEqualToConstant:230].active=YES;

    // Gom tung khoi vao the co tieu de -> giao dien phang -> gon, de doc, chuyen nghiep.
    UIStackView *tgtBody=[[UIStackView alloc] initWithArrangedSubviews:@[self.uidF,r0,cfgRow]];
    tgtBody.axis=UILayoutConstraintAxisVertical; tgtBody.spacing=8;
    NSMutableArray *actItems=[@[tHead] mutableCopy];
    [actItems addObjectsFromArray:typeRows];
    [actItems addObject:self.reactCmtBtn]; [actItems addObject:casinoBtn];
    UIStackView *actBody=[[UIStackView alloc] initWithArrangedSubviews:actItems];
    actBody.axis=UILayoutConstraintAxisVertical; actBody.spacing=8;
    UIStackView *tokBody=[[UIStackView alloc] initWithArrangedSubviews:@[self.tokF, self.nvcTokF, self.srvBtn]];
    tokBody.axis=UILayoutConstraintAxisVertical; tokBody.spacing=8;
    NSArray *vItems=@[ head, card,
        [self card:@"KẾT NỐI" body:tokBody tint:pAccent()],
        [self card:@"MỤC TIÊU" body:tgtBody tint:pOrange()],
        [self card:@"LOẠI TƯƠNG TÁC" body:actBody tint:[UIColor colorWithRed:0.20 green:0.56 blue:0.24 alpha:1]],
        [self card:@"TẦN SUẤT  (số lần · delay)" body:drow tint:pSlate()],
        actRow, self.statLbl, self.out ];
    UIStackView *v=[[UIStackView alloc] initWithArrangedSubviews:vItems];
    v.axis=UILayoutConstraintAxisVertical; v.spacing=10; v.translatesAutoresizingMaskIntoConstraints=NO;
    UIScrollView *sc=[UIScrollView new]; sc.translatesAutoresizingMaskIntoConstraints=NO;
    sc.backgroundColor=[UIColor clearColor]; sc.keyboardDismissMode=UIScrollViewKeyboardDismissModeInteractive; sc.alwaysBounceVertical=YES;
    [sc addSubview:v]; [self.view addSubview:sc];
    UILayoutGuide *g=self.view.safeAreaLayoutGuide, *cg=sc.contentLayoutGuide, *fg=sc.frameLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [sc.topAnchor constraintEqualToAnchor:g.topAnchor constant:8],
        [sc.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [sc.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [sc.bottomAnchor constraintEqualToAnchor:g.bottomAnchor],
        [v.topAnchor constraintEqualToAnchor:cg.topAnchor constant:2],
        [v.bottomAnchor constraintEqualToAnchor:cg.bottomAnchor constant:-10],
        [v.leadingAnchor constraintEqualToAnchor:cg.leadingAnchor constant:10],
        [v.trailingAnchor constraintEqualToAnchor:cg.trailingAnchor constant:-10],
        [v.widthAnchor constraintEqualToAnchor:fg.widthAnchor constant:-20] ]];
    [self showStatus];
    self.out.text=@"1) Dán token TĐTT và/hoặc NVC — TỰ LƯU ngay khi gõ.\n2) Chọn Server: TĐTT / NVC / Cả hai.\n3) 'Cấu hình UID' — tự đăng ký acc + page.\n4) 'Chọn Page/Acc' → Chạy Job.";
    UITapGestureRecognizer *kb=[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismissKb)];
    kb.cancelsTouchesInView=NO; [self.view addGestureRecognizer:kb];   // tap ra ngoai = tat ban phim
}
- (void)toast:(NSString *)m{
    UILabel *l=[UILabel new]; l.text=m; l.textColor=[UIColor whiteColor]; l.numberOfLines=0;
    l.backgroundColor=[[UIColor blackColor] colorWithAlphaComponent:0.85]; l.textAlignment=NSTextAlignmentCenter;
    l.font=[UIFont systemFontOfSize:14 weight:UIFontWeightSemibold]; l.layer.cornerRadius=10; l.clipsToBounds=YES;
    l.translatesAutoresizingMaskIntoConstraints=NO; [self.view addSubview:l];
    [NSLayoutConstraint activateConstraints:@[
        [l.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [l.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-24],
        [l.widthAnchor constraintLessThanOrEqualToAnchor:self.view.widthAnchor multiplier:0.86],
        [l.heightAnchor constraintGreaterThanOrEqualToConstant:40] ]];
    l.alpha=0; [UIView animateWithDuration:0.2 animations:^{ l.alpha=1; } completion:^(BOOL f){
        [UIView animateWithDuration:0.3 delay:1.5 options:0 animations:^{ l.alpha=0; } completion:^(BOOL f2){ [l removeFromSuperview]; }]; }];
}
- (void)showStatus{
    NSString *tk=tdttToken(), *nk=nvcToken();
    NSString *pg;
    if (gFarmRunning && self.curFarmPage.length) pg=[NSString stringWithFormat:@"🔄 %@",self.curFarmPage];
    else if (self.rotatePages) pg=[NSString stringWithFormat:@"🔄 đồng loạt %@%lu page",self.rotIncludeSelf?@"Acc + ":@"",(unsigned long)self.pages.count];
    else pg=self.selTok.length?[NSString stringWithFormat:@"🟢 %@ (id=%@)",self.selName,self.selId]:@"⚪️ chưa chọn";
    NSArray *srvN=@[@"TĐTT",@"NVC",@"Cả hai"];
    NSString *plain=[NSString stringWithFormat:@"TĐTT: %@  ·  NVC: %@  ·  %@\n%@  ·  %@",
        tk.length?@"✓":@"—", nk.length?@"✓":@"—", srvN[self.farmServer],
        gFarmRunning?@"▶️ ĐANG FARM":@"⏹ dừng", pg];
    NSMutableAttributedString *as=[[NSMutableAttributedString alloc] initWithString:plain
        attributes:@{NSFontAttributeName:[UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightMedium],
                     NSForegroundColorAttributeName:pInk()}];
    // TDTT token color
    NSRange tdR=[plain rangeOfString:tk.length?@"TĐTT: ✓":@"TĐTT: —"];
    if (tdR.location!=NSNotFound) [as addAttribute:NSForegroundColorAttributeName value:tk.length?pAccent():pSlate() range:tdR];
    // NVC token color
    NSRange nvR=[plain rangeOfString:nk.length?@"NVC: ✓":@"NVC: —"];
    if (nvR.location!=NSNotFound) [as addAttribute:NSForegroundColorAttributeName value:nk.length?pNvc():pSlate() range:nvR];
    // Server mode color
    NSRange svR=[plain rangeOfString:srvN[self.farmServer]];
    if (svR.location!=NSNotFound) [as addAttribute:NSForegroundColorAttributeName value:[self srvColor] range:svR];
    // Farm state
    if (gFarmRunning){ NSRange fr=[plain rangeOfString:@"▶️ ĐANG FARM"];
        if (fr.location!=NSNotFound) [as addAttribute:NSForegroundColorAttributeName value:[self srvColor] range:fr]; }
    self.status.attributedText=as;
}
- (void)updateStatLbl{
    NSInteger ok=self.farmOK, fail=self.farmFail, total=ok+fail;
    if (total==0){ self.statLbl.hidden=YES; return; }
    self.statLbl.hidden=NO;
    NSString *txt=[NSString stringWithFormat:@"  ✓ %ld thành công   ✗ %ld lỗi   Tổng: %ld  ",(long)ok,(long)fail,(long)total];
    NSMutableAttributedString *as=[[NSMutableAttributedString alloc] initWithString:txt
        attributes:@{NSFontAttributeName:[UIFont monospacedSystemFontOfSize:12.5 weight:UIFontWeightBold],
                     NSForegroundColorAttributeName:[UIColor colorWithWhite:0.55 alpha:1]}];
    NSRange okR=[txt rangeOfString:[NSString stringWithFormat:@"✓ %ld thành công",(long)ok]];
    if (okR.location!=NSNotFound) [as addAttribute:NSForegroundColorAttributeName value:[UIColor colorWithRed:0.20 green:0.78 blue:0.35 alpha:1] range:okR];
    NSRange failR=[txt rangeOfString:[NSString stringWithFormat:@"✗ %ld lỗi",(long)fail]];
    if (failR.location!=NSNotFound) [as addAttribute:NSForegroundColorAttributeName value:pRed() range:failR];
    self.statLbl.attributedText=as;
}
- (void)logln:(NSString *)s{
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *cur=self.out.text?:@"";
        if (++self.logN>=50){ cur=@""; self.logN=0; }   // tu clear moi 50 dong ghi -> do leak RAM/dung luong
        self.out.text=[NSString stringWithFormat:@"%@%@%@", cur, cur.length?@"\n":@"", s];
        [self.out scrollRangeToVisible:NSMakeRange(self.out.text.length,0)];
    });
}
- (void)sleepStop:(double)sec{ double e=0; while (e<sec && !gFarmStop){ [NSThread sleepForTimeInterval:1.0]; e+=1.0; } }
- (void)doClose{ gFarmStop=YES; gActToken=gToken; gActLabel=@"Acc chính"; [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)tokChanged{ setTdttToken([self trim:self.tokF.text]); }   // persist moi keystroke (NSUserDefaults)
// Mo man quan ly tu khoa casino (table chuan, trong nav controller).
- (void)doEditCasino{
    [self.view endEditing:YES];
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:[CasinoKWVC new]];
    nav.modalPresentationStyle=UIModalPresentationFormSheet;
    UINavigationBarAppearance *ap=[UINavigationBarAppearance new];   // nav bar premium: trang, title Ink, tint Accent
    [ap configureWithOpaqueBackground]; ap.backgroundColor=[UIColor whiteColor];
    ap.titleTextAttributes=@{NSForegroundColorAttributeName:pInk()};
    nav.navigationBar.standardAppearance=ap; nav.navigationBar.scrollEdgeAppearance=ap;
    nav.navigationBar.tintColor=pAccent();
    [self presentViewController:nav animated:YES completion:nil];
}

// ----- chon page (dung ACC token liet ke /me/accounts, giong PageVC) -----
- (void)doPickPage{
    [self.view endEditing:YES];
    if (self.pages.count){ [self presentPagePicker]; return; }
    self.out.text=@"… GET /me/accounts (acc token)";
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        gActToken=gToken;
        NSInteger code=0; NSString *res=fbCall(@"GET",@"me/accounts?fields=id,name,access_token,category",nil,&code);
        NSMutableArray *ps=[NSMutableArray array];
        id o=[NSJSONSerialization JSONObjectWithData:([res dataUsingEncoding:NSUTF8StringEncoding]?:[NSData data]) options:0 error:nil];
        id data=[o isKindOfClass:[NSDictionary class]]?o[@"data"]:nil;
        if ([data isKindOfClass:[NSArray class]]) for (id p in data){ if ([p isKindOfClass:[NSDictionary class]] && p[@"access_token"]) [ps addObject:p]; }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.pages=ps;
            if (ps.count==0){ self.out.text=[NSString stringWithFormat:@"[HTTP %ld]\n%@\n\n❌ Acc không quản trị page nào.",(long)code,res]; return; }
            [self presentPagePicker];
        });
    });
}
- (void)presentPagePicker{
    UIAlertController *ac=[UIAlertController alertControllerWithTitle:@"Chọn Page / Acc farm" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [ac addAction:[UIAlertAction actionWithTitle:@"Acc chính (profile)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){ [self setSelfTarget]; }]];
    [ac addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Tất cả Page — xoay (%lu, không gồm acc)",(unsigned long)self.pages.count] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){ [self setRotateAll:NO]; }]];
    [ac addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Acc chính + tất cả Page — xoay (%lu)",(unsigned long)self.pages.count] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){ [self setRotateAll:YES]; }]];
    for (NSInteger i=0;i<(NSInteger)self.pages.count;i++){
        NSDictionary *p=self.pages[i]; NSInteger idx=i;
        [ac addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@  (%@)",p[@"name"],p[@"category"]?:@"?"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){ [self setPageIdx:idx]; }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView=self.view;
    ac.popoverPresentationController.sourceRect=CGRectMake(self.view.bounds.size.width/2,self.view.bounds.size.height/2,1,1);
    [self presentViewController:ac animated:YES completion:nil];
}
- (void)setPageIdx:(NSInteger)i{
    if (i<0 || i>=(NSInteger)self.pages.count) return;
    NSDictionary *p=self.pages[i];
    self.selId=farmStr(p[@"id"]); self.selName=p[@"name"]?:@"?"; self.selTok=p[@"access_token"];
    gActToken=self.selTok; gActLabel=[@"Page: " stringByAppendingString:self.selName];
    self.rotatePages=NO; [self applyRotUI];                               // chon 1 page = tat xoay
    if (![self trim:self.uidF.text].length) self.uidF.text=self.selId;   // mac dinh uid = admin id; user co the thay bang profile uid/link
    [self showStatus];
    [self toast:[@"✅ " stringByAppendingString:self.selName]];
}
// Chon ACC CHINH (profile) lam doi tuong farm: token acc goc + uid profile. Acc comment/like bai nguoi khac OK (page thi 403).
- (void)setSelfTarget{
    if (!gToken.length) refreshToken();
    if (!gToken.length){ [self toast:@"❌ Chưa lấy được acc chính (FB chưa login?)"]; return; }
    [self toast:@"⏳ Đang lấy UID acc chính…"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{   // farmSelfUid co the goi network -> KHONG chay tren main (watchdog)
        NSString *u=farmSelfUid();
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!u.length){ [self toast:@"❌ Chưa lấy được acc chính (FB chưa login?)"]; return; }
            self.selId=u; self.selName=@"Acc chính"; self.selTok=gToken;
            gActToken=gToken; gActLabel=@"Acc chính";
            self.rotatePages=NO; [self applyRotUI];                      // chon acc chinh = tat xoay
            self.uidF.text=u;
            [self showStatus]; [self toast:@"✅ Farm bằng Acc chính (profile)"];
        });
    });
}
- (BOOL)saveTokOrWarn{
    setTdttToken([self trim:self.tokF.text]); setNvcToken([self trim:self.nvcTokF.text]); [self showStatus];
    if (self.farmServer==0 && !tdttToken().length){ [self toast:@"❌ Nhập TĐTT token trước"]; return NO; }
    if (self.farmServer==1 && !nvcToken().length){ [self toast:@"❌ Nhập NVC token trước"]; return NO; }
    if (self.farmServer==2 && !tdttToken().length && !nvcToken().length){ [self toast:@"❌ Nhập ít nhất 1 token (TĐTT hoặc NVC)"]; return NO; }
    return YES;
}

// ----- Cau hinh UID: TU lay tat ca page tren may (/me/accounts) roi config-uid tung cai (+ uid nhap tay neu co) -----
- (void)doConfig{
    [self.view endEditing:YES];
    if (![self saveTokOrWarn]) return;
    NSString *auth=tdttToken();
    NSString *manual=[self trim:self.uidF.text];
    self.out.text=@"… Lấy danh sách Page trên máy (/me/accounts) rồi cấu hình UID…"; self.logN=0;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        gActToken=gToken;                                       // liet ke page = acc token
        NSInteger c0=0; NSString *res=fbCall(@"GET",@"me/accounts?fields=id,name,access_token,category",nil,&c0);
        NSMutableArray *ps=[NSMutableArray array];
        id o=[NSJSONSerialization JSONObjectWithData:([res dataUsingEncoding:NSUTF8StringEncoding]?:[NSData data]) options:0 error:nil];
        id data=[o isKindOfClass:[NSDictionary class]]?o[@"data"]:nil;
        if ([data isKindOfClass:[NSArray class]]) for (id p in data){ if ([p isKindOfClass:[NSDictionary class]] && p[@"access_token"]) [ps addObject:p]; }
        dispatch_async(dispatch_get_main_queue(), ^{ self.pages=ps; [self showStatus]; });   // nap cho picker Chon Page luon
        // tap hop UID can config = TAT CA page tren may + uid nhap tay (resolve link) neu chua co
        NSMutableArray *tg=[NSMutableArray array];
        NSString *selfU=farmSelfUid();                          // + acc chinh (profile): farm bang chinh acc
        if (selfU.length) [tg addObject:@[selfU,@"Acc chính"]];
        for (NSDictionary *p in ps){ NSString *pid=farmStr(p[@"id"]); if (pid.length && ![pid isEqualToString:selfU]) [tg addObject:@[pid, p[@"name"]?:@"?"]]; }
        if (manual.length){
            NSString *uid=manual;
            if ([manual rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location!=NSNotFound){ NSString *r=resolveObject(manual); if (r.length) uid=r; }
            BOOL dup=NO; for (NSArray *t in tg) if ([t[0] isEqualToString:uid]) dup=YES;
            if (!dup) [tg addObject:@[uid,@"(nhập tay)"]];
        }
        if (tg.count==0){ [self logln:[NSString stringWithFormat:@"[HTTP %ld] ❌ Acc không quản trị page nào trên máy.\n%@",(long)c0,res]]; if (self.selTok.length) gActToken=self.selTok; return; }
        [self logln:[NSString stringWithFormat:@"⚙️ CẤU HÌNH UID — %lu đối tượng:",(unsigned long)tg.count]];
        NSInteger srv=self.farmServer;
        for (NSArray *t in tg){
            if (srv!=1 && auth.length){
                NSInteger c=0; NSDictionary *rp=tdttCall(@"POST",@"/api/v2/config-uid",@{@"uidId":t[0],@"platform":@"facebook"},auth,&c);
                [self logln:[NSString stringWithFormat:@"• TĐTT %@ (%@) → %@ %@", t[1], t[0], farmStr(rp[@"success"]), farmStr(rp[@"message"])]];
            }
            NSString *nAuth=nvcToken();
            if (srv!=0 && nAuth.length){
                NSInteger c2=0; NSDictionary *rp2=nvcCall(@"POST",@"/facebook-accounts",@{@"input":t[0],@"platform":@"facebook"},nAuth,&c2);
                [self logln:[NSString stringWithFormat:@"• NVC  %@ (%@) → %@ %@", t[1], t[0], farmStr(rp2[@"success"]), farmStr(rp2[@"message"])]];
            }
            [NSThread sleepForTimeInterval:0.6];
        }
        [self logln:@"✅ Xong cấu hình UID."];
        if (self.selTok.length) gActToken=self.selTok;          // tra lai page dang chon (neu co) cho farm
    });
}

// ----- Setup TAT CA: load pages + config UID tat ca + bat xoay vong Acc+Page. 1 nut setup nhanh. -----
- (void)doConfigAll{
    [self.view endEditing:YES];
    if (![self saveTokOrWarn]) return;
    self.out.text=@"🔄 Setup TẤT CẢ Page…\n  1) Lấy danh sách Page\n  2) Cấu hình UID page\n  3) Bật xoay vòng Page"; self.logN=0;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        gActToken=gToken;
        NSInteger c0=0; NSString *res=fbCall(@"GET",@"me/accounts?fields=id,name,access_token,category",nil,&c0);
        NSMutableArray *ps=[NSMutableArray array];
        id o=[NSJSONSerialization JSONObjectWithData:([res dataUsingEncoding:NSUTF8StringEncoding]?:[NSData data]) options:0 error:nil];
        id data=[o isKindOfClass:[NSDictionary class]]?o[@"data"]:nil;
        if ([data isKindOfClass:[NSArray class]]) for (id p in data){ if ([p isKindOfClass:[NSDictionary class]] && p[@"access_token"]) [ps addObject:p]; }
        dispatch_async(dispatch_get_main_queue(), ^{ self.pages=ps; [self showStatus]; });
        if (ps.count==0){ [self logln:[NSString stringWithFormat:@"❌ Không có Page nào.\n[HTTP %ld] %@",(long)c0,res]]; return; }
        [self logln:[NSString stringWithFormat:@"📋 %lu page",(unsigned long)ps.count]];
        NSMutableArray *tg=[NSMutableArray array];
        for (NSDictionary *p in ps){ NSString *pid=farmStr(p[@"id"]); if (pid.length) [tg addObject:@[pid, p[@"name"]?:@"?"]]; }
        NSString *auth=tdttToken(); NSString *nAuth=nvcToken(); NSInteger srv=self.farmServer;
        for (NSArray *t in tg){
            if (srv!=1 && auth.length){
                NSInteger c=0; NSDictionary *rp=tdttCall(@"POST",@"/api/v2/config-uid",@{@"uidId":t[0],@"platform":@"facebook"},auth,&c);
                [self logln:[NSString stringWithFormat:@"  TĐTT %@ → %@", t[1], farmStr(rp[@"message"])]];
            }
            if (srv!=0 && nAuth.length){
                NSInteger c2=0; NSDictionary *rp2=nvcCall(@"POST",@"/facebook-accounts",@{@"input":t[0],@"platform":@"facebook"},nAuth,&c2);
                [self logln:[NSString stringWithFormat:@"  NVC  %@ → %@", t[1], farmStr(rp2[@"message"])]];
            }
            [NSThread sleepForTimeInterval:0.5];
        }
        [self logln:[NSString stringWithFormat:@"✅ Cấu hình xong %lu đối tượng.",(unsigned long)tg.count]];
        // Bat xoay vong Acc + Page
        dispatch_async(dispatch_get_main_queue(), ^{
            [self setRotateAll:NO];
            [self logln:[NSString stringWithFormat:@"🔄 Đã bật xoay: CHỈ %lu page — sẵn sàng Chạy Job.",(unsigned long)ps.count]];
        });
    });
}

// ----- lam 1 job (FB REST page token) + report. nvcBatch!=nil: gom item vao batch thay vi gui ngay. -----
- (NSString *)runJob:(NSDictionary *)job uid:(NSString *)uid tok:(NSString *)tok auth:(NSString *)auth nvcBatch:(NSMutableArray *)nvcBatch{
    NSString *action=farmStr(job[@"action"]); NSString *base=farmBaseAction(action);
    static NSDictionary *RMAP; static dispatch_once_t ro; dispatch_once(&ro,^{ RMAP=@{@"love":@"LOVE",@"care":@"CARE",@"haha":@"HAHA",@"wow":@"WOW",@"sad":@"SAD",@"angry":@"ANGRY"}; });
    BOOL ok=NO, die=NO; NSString *note=@"", *res=@""; NSInteger code=0;
    if ([base isEqualToString:@"follow"]){
        NSString *tgt=farmFollowTarget(job);
        if (!tgt.length){ die=YES; note=@"không có target follow"; }
        else { res=fbCallTok(@"POST",[NSString stringWithFormat:@"%@/subscribers",tgt],@{@"format":@"json"},tok,&code); ok=farmRespOK(code,res); die=!ok&&farmRespDie(res); note=[NSString stringWithFormat:@"follow %@",tgt]; }
    } else {
        NSString *obj=farmJobObject(job);
        if (!obj.length){ die=YES; note=@"không có object_id"; }
        else if ([base isEqualToString:@"commentfb"]||[base isEqualToString:@"comment"]){
            NSString *txt=farmJobText(job);
            if (farmTextIsCasino(txt)){
                ok=NO; die=YES; note=[NSString stringWithFormat:@"⛔ bỏ qua (nghi casino/cờ bạc): %@", txt.length>40?[[txt substringToIndex:40] stringByAppendingString:@"…"]:txt];
            } else {
                res=fbCallTok(@"POST",[NSString stringWithFormat:@"%@/comments",obj],@{@"message":txt,@"format":@"json"},tok,&code); ok=farmRespOK(code,res); die=!ok&&farmRespDie(res); note=[NSString stringWithFormat:@"cmt %@",obj];
            }
        } else if ([base isEqualToString:@"like"]){
            res=fbCallTok(@"POST",[NSString stringWithFormat:@"%@/likes",obj],@{@"format":@"json"},tok,&code); ok=farmRespOK(code,res); die=!ok&&farmRespDie(res); note=[NSString stringWithFormat:@"like %@",obj];
        } else if (RMAP[base]){
            NSString *TY=RMAP[base];
            if ([TY isEqualToString:@"CARE"]){ note=[NSString stringWithFormat:@"care %@ (REST #200 - cần GUI)",obj]; }
            else { res=fbCallTok(@"POST",[NSString stringWithFormat:@"%@/reactions",obj],@{@"type":TY,@"format":@"json"},tok,&code); ok=farmRespOK(code,res); die=!ok&&farmRespDie(res); note=[NSString stringWithFormat:@"%@ %@",base,obj]; }
        } else if ([base isEqualToString:@"share"]){
            NSString *lnk=([job[@"full_link"] isKindOfClass:[NSString class]]&&[job[@"full_link"] length])?job[@"full_link"]:obj;
            res=fbCallTok(@"POST",@"me/feed",@{@"link":lnk,@"message":farmJobText(job)},tok,&code); ok=farmRespOK(code,res); die=!ok&&farmRespDie(res); note=@"share";
        } else if ([base isEqualToString:@"join"]){
            NSString *tgt=farmBareId(job);
            if (!tgt.length){ die=YES; note=@"không có group id"; }
            else { res=fbCallTok(@"POST",[NSString stringWithFormat:@"%@/members",tgt],@{@"format":@"json"},tok,&code); ok=farmRespOK(code,res)||code==200; die=!ok&&farmRespDie(res); note=[NSString stringWithFormat:@"join %@",tgt]; }
        } else { note=[NSString stringWithFormat:@"⚠️ action '%@' (raw: %@) không hỗ trợ",base,action]; }
    }
    [NSThread sleepForTimeInterval:3.0+((double)arc4random_uniform(2000))/1000.0];
    id jid=job[@"job_id"]; if (!jid || jid==[NSNull null]) jid=@"";
    NSString *src=[job[@"_source"] isKindOfClass:[NSString class]]?job[@"_source"]:@"";
    NSInteger rc=0;
    if ([src isEqualToString:@"NVC"]){
        if (ok && nvcBatch){
            [nvcBatch addObject:nvcBuildItem(job, uid)];
        } else {
            nvcReport(ok, job, uid, auth);
        }
    } else {
        tdttCall(@"POST",@"/api/v2/reports",@{ @"field":action, @"isSuccess":@(ok), @"isJobDie":@(ok?NO:die), @"jobId":jid, @"uidId":uid, @"note":note, @"platform":@"facebook" },auth,&rc);
    }
    NSString *why = ok?@"":farmErrReason(res);
    NSString *mark = ok?@"✓":[NSString stringWithFormat:@"✗%ld%@",(long)code, why.length?[@" — " stringByAppendingString:why]:@""];
    NSString *tag=[src isEqualToString:@"NVC"]?@"[NVC]":@"[TĐTT]";
    BOOL okCopy=ok;
    dispatch_async(dispatch_get_main_queue(), ^{ if (okCopy) self.farmOK++; else self.farmFail++; [self updateStatLbl]; });
    return [NSString stringWithFormat:@"%@ %@ %@", tag, note, mark];
}

// ----- Chay Job (vong farm o background) -----
- (void)doRun{
    [self.view endEditing:YES];
    if (![self saveTokOrWarn]) return;
    if (gFarmRunning){ [self toast:@"⚠️ Farm đang chạy"]; return; }
    BOOL rot=self.rotatePages, incSelf=self.rotIncludeSelf;
    if (rot){
        BOOL hasSelf=incSelf && gToken.length;                           // acc chinh se them vao vong xoay
        if (self.pages.count==0 && !hasSelf){ [self toast:@"❌ Bấm 'Chọn Page/Acc' / 'Cấu hình UID' để nạp danh sách trước"]; return; }
    } else {
        if (!self.selTok.length){ [self toast:@"❌ Chọn Page / Acc farm (hoặc bật Xoay)"]; return; }
        if (![self trim:self.uidF.text].length){ [self toast:@"❌ Nhập UID/link, hoặc chọn Acc chính"]; return; }
    }
    NSArray *selfPages=self.pages?[self.pages copy]:@[];   // snapshot page cho block nen; Acc chinh resolve trong block (tranh network tren main)
    NSString *raw=[self trim:self.uidF.text];
    NSInteger cnt=self.countF.text.integerValue;            // <=0 = chay den khi Dung
    double dval=self.delayF.text.doubleValue; if (dval<0) dval=0;
    NSString *uStr=self.delayMin?@"phút":@"giây";
    double delaySecs=self.delayMin?dval*60.0:dval;          // nhap giay (mac dinh) hoac phut (toggle)
    NSString *sTok=self.selTok, *sName=self.selName?:@"?", *auth=tdttToken();
    NSString *fields=[self currentFields];
    [[UNUserNotificationCenter currentNotificationCenter] requestAuthorizationWithOptions:(UNAuthorizationOptionAlert|UNAuthorizationOptionSound) completionHandler:^(BOOL g, NSError *e){}];
    self.out.text=[NSString stringWithFormat:@"🚜 FARM %@ · lượt %@ · delay %g %@ · %lu loại",
        rot?(incSelf?@"(đồng loạt Acc + page)":@"(đồng loạt tất cả page)"):[@": " stringByAppendingString:sName],
        cnt>0?@(cnt).stringValue:@"∞", dval, uStr, (unsigned long)self.farmTypes.count];
    self.logN=0; self.farmOK=0; self.farmFail=0; [self updateStatLbl];
    [self showStatus];
    NSInteger srv=self.farmServer;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
        NSArray *pages=nil;
        if (rot){
            NSMutableArray *rl=[NSMutableArray array];
            if (incSelf){ NSString *sU=farmSelfUid(); if (sU.length && gToken.length) [rl addObject:@{@"id":sU,@"name":@"Acc chính",@"access_token":gToken}]; }
            [rl addObjectsFromArray:selfPages];
            pages=[rl copy];
            if (pages.count==0){ dispatch_async(dispatch_get_main_queue(), ^{ [self toast:@"❌ Không nạp được Page để farm đồng loạt"]; }); return; }
        }
        NSString *sUid=raw;
        if (!rot && [raw rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location!=NSNotFound){ NSString *r=resolveObject(raw); if (r.length) sUid=r; }
        gFarmStop=NO; gFarmRunning=YES;
        dispatch_async(dispatch_get_main_queue(), ^{ [self showStatus]; });
        NSInteger total=cnt>0?cnt:-1; double delaySec=delaySecs;
        NSInteger rounds=0, done=0;
        BOOL dualFlip=NO;
        NSMutableSet *nvcSkip=[NSMutableSet set]; NSLock *skipLock=[NSLock new];
        self.curFarmPage=nil;
        while (!gFarmStop && (total<0 || rounds<total)){
            BOOL useNvc=(srv==1) || (srv==2 && dualFlip);
            if (srv==2) dualFlip=!dualFlip;
            NSString *srvTag=useNvc?@"NVC":@"TĐTT";

            if (rot){
                rounds++;
                [self logln:[NSString stringWithFormat:@"━━ [%@] Lượt #%ld · %lu page SONG SONG",srvTag,(long)rounds,(unsigned long)pages.count]];
                dispatch_group_t grp=dispatch_group_create();
                __block NSInteger pageDone=0; NSLock *pdLock=[NSLock new];
                for (NSUInteger pi=0; pi<pages.count; pi++){
                    NSDictionary *p=pages[pi];
                    NSString *pTok=p[@"access_token"], *pName=p[@"name"]?:@"?", *pUid=farmStr(p[@"id"]);
                    dispatch_group_async(grp, dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
                        if (gFarmStop) return;
                        NSString *tag=[NSString stringWithFormat:@"[%@·%@]",srvTag,pName];
                        NSArray *pJobs=nil; NSString *noMsg=nil;
                        BOOL nBatch=NO;
                        if (useNvc){
                            [skipLock lock]; BOOL skipped=[nvcSkip containsObject:pUid]; [skipLock unlock];
                            if (skipped){ [self logln:[NSString stringWithFormat:@"%@ ⏭ bỏ qua (không đủ ĐK)",tag]]; return; }
                            NSString *nAuth=nvcToken(); NSString *nSt=nil;
                            pJobs=nvcGetJobs(pUid, fields, nAuth, &nSt, &nBatch);
                            if (!pJobs){
                                if ([nSt isEqualToString:@"RATE_LIMITED"]){ [self logln:[NSString stringWithFormat:@"%@ ⚠️ rate limited",tag]]; }
                                else if ([nSt isEqualToString:@"RECHECK"]){ [skipLock lock]; [nvcSkip addObject:pUid]; [skipLock unlock]; [self logln:[NSString stringWithFormat:@"%@ ⛔ không đủ ĐK — loại khỏi NVC",tag]]; }
                                else noMsg=nSt?:@"?";
                            }
                        } else {
                            NSInteger gc=0;
                            NSDictionary *resp=tdttCall(@"POST",@"/api/v2/get-jobs",@{@"uidId":pUid,@"fields":fields,@"platform":@"facebook"},auth,&gc);
                            NSString *rc=farmStr(resp[@"code"]); if (!rc.length) rc=@"?";
                            id arrv=resp[@"data"];
                            pJobs=[arrv isKindOfClass:[NSArray class]]?arrv:([arrv isKindOfClass:[NSDictionary class]]&&[arrv[@"jobs"] isKindOfClass:[NSArray class]]?arrv[@"jobs"]:nil);
                            if (!pJobs.count){
                                NSString *gmsg=farmStr(resp[@"message"]);
                                if ([gmsg rangeOfString:@"cấu hình uid"].location!=NSNotFound){
                                    tdttCall(@"POST",@"/api/v2/config-uid",@{@"uidId":pUid,@"platform":@"facebook"},auth,NULL);
                                    [self logln:[NSString stringWithFormat:@"%@ ⚙️ cấu hình lại UID",tag]];
                                } else if ([gmsg rangeOfString:@"kiểm tra lại"].location!=NSNotFound){
                                    [self logln:[NSString stringWithFormat:@"%@ ⏳ kiểm tra lại",tag]];
                                } else { noMsg=rc; pJobs=nil; }
                            }
                        }
                        if (!pJobs.count){ [self logln:[NSString stringWithFormat:@"%@ hết job (%@)",tag,noMsg?:@"skip"]]; return; }
                        [self logln:[NSString stringWithFormat:@"%@ %lu job%@ — bắt đầu",tag,(unsigned long)pJobs.count,nBatch?@" (batch)":@""]];
                        NSString *rAuth=useNvc?nvcToken():auth;
                        NSMutableArray *batchArr=nBatch?[NSMutableArray array]:nil;
                        for (NSDictionary *j in pJobs){ if (gFarmStop) break; if (![j isKindOfClass:[NSDictionary class]]) continue;
                            [self logln:[self runJob:j uid:pUid tok:pTok auth:rAuth nvcBatch:batchArr]];
                            [pdLock lock]; pageDone++; [pdLock unlock];
                            [self sleepStop:2.5+((double)arc4random_uniform(3500))/1000.0]; }
                        if (batchArr.count){
                            BOOL fOk=nvcFlushBatch(batchArr, rAuth);
                            [self logln:[NSString stringWithFormat:@"%@ 📦 batch %lu item → %@",tag,(unsigned long)batchArr.count,fOk?@"✓ OK":@"✗ FAIL"]];
                        }
                        [self logln:[NSString stringWithFormat:@"%@ ✓ xong",tag]];
                    });
                }
                dispatch_group_wait(grp, DISPATCH_TIME_FOREVER);
                done+=pageDone;
                [self logln:[NSString stringWithFormat:@"━━ Lượt #%ld xong — %ld job thực hiện",(long)rounds,(long)pageDone]];
                self.curFarmPage=nil;
                dispatch_async(dispatch_get_main_queue(), ^{ [self showStatus]; });
            } else {
                NSString *tok=sTok, *name=sName, *uid=sUid;
                gActToken=tok;
                NSArray *jobs=nil; NSString *noJobMsg=nil; BOOL nBatch=NO;
                if (useNvc){
                    if ([nvcSkip containsObject:uid]){
                        if (srv==1){ [self logln:[NSString stringWithFormat:@"[NVC] ⛔ %@ không đủ ĐK — dừng farm",name]]; break; }
                        continue;
                    }
                    NSString *nAuth=nvcToken(); NSString *nStatus=nil;
                    jobs=nvcGetJobs(uid, fields, nAuth, &nStatus, &nBatch);
                    if (!jobs){
                        if ([nStatus isEqualToString:@"RATE_LIMITED"]){ noJobMsg=@"rate limited"; [self sleepStop:8]; }
                        else if ([nStatus isEqualToString:@"RECHECK"]){ [nvcSkip addObject:uid]; [self logln:[NSString stringWithFormat:@"[NVC] ⛔ %@ không đủ ĐK — loại khỏi NVC",name]]; if (srv==1) break; continue; }
                        else noJobMsg=nStatus?:@"?";
                    }
                } else {
                    NSInteger gc=0;
                    NSDictionary *resp=tdttCall(@"POST",@"/api/v2/get-jobs",@{@"uidId":uid,@"fields":fields,@"platform":@"facebook"},auth,&gc);
                    NSString *code=farmStr(resp[@"code"]); if (!code.length) code=@"?";
                    id arrv=resp[@"data"];
                    jobs=[arrv isKindOfClass:[NSArray class]]?arrv:([arrv isKindOfClass:[NSDictionary class]]&&[arrv[@"jobs"] isKindOfClass:[NSArray class]]?arrv[@"jobs"]:nil);
                    if (!jobs.count){
                        NSString *gmsg=farmStr(resp[@"message"]);
                        if ([gmsg rangeOfString:@"cấu hình uid"].location!=NSNotFound){
                            tdttCall(@"POST",@"/api/v2/config-uid",@{@"uidId":uid,@"platform":@"facebook"},auth,NULL);
                            [self logln:[NSString stringWithFormat:@"[TĐTT] ⚙️ cấu hình lại UID · %@",name]]; [self sleepStop:3]; continue;
                        }
                        if ([gmsg rangeOfString:@"kiểm tra lại"].location!=NSNotFound){ [self logln:[NSString stringWithFormat:@"[TĐTT] ⏳ %@ kiểm tra lại · nghỉ 90s",name]]; [self sleepStop:90]; continue; }
                        noJobMsg=code; jobs=nil;
                    }
                }
                if (!jobs.count){ [self logln:[NSString stringWithFormat:@"[%@] hết job · %@ (%@) · nghỉ 12s",srvTag,name,noJobMsg?:@"?"]]; [self sleepStop:12]; continue; }
                rounds++;
                [self logln:[NSString stringWithFormat:@"━ [%@] Lượt #%ld · %@ · %lu job%@",srvTag,(long)rounds,name,(unsigned long)jobs.count,(useNvc&&nBatch)?@" (batch)":@""]];
                NSString *reportAuth=useNvc?nvcToken():auth;
                NSMutableArray *batchArr=(useNvc&&nBatch)?[NSMutableArray array]:nil;
                for (NSDictionary *job in jobs){ if (gFarmStop) break; if (![job isKindOfClass:[NSDictionary class]]) continue;
                    [self logln:[self runJob:job uid:uid tok:tok auth:reportAuth nvcBatch:batchArr]]; done++;
                    [self sleepStop:2.5+((double)arc4random_uniform(3500))/1000.0]; }
                if (batchArr.count){
                    BOOL fOk=nvcFlushBatch(batchArr, reportAuth);
                    [self logln:[NSString stringWithFormat:@"[NVC] 📦 batch %lu item → %@",(unsigned long)batchArr.count,fOk?@"✓ OK":@"✗ FAIL"]];
                }
            }
            if (!gFarmStop && (total<0 || rounds<total) && delaySec>0){ [self logln:[NSString stringWithFormat:@"⏸ nghỉ %g %@",dval,uStr]]; [self sleepStop:delaySec]; }
        }
        gFarmRunning=NO;
        dispatch_async(dispatch_get_main_queue(), ^{ [self showStatus]; });
        NSInteger sOK=self.farmOK, sFail=self.farmFail;
        [self logln:[NSString stringWithFormat:@"✓ XONG %ld job/%ld lượt (✓%ld · ✗%ld)%@",(long)done,(long)rounds,(long)sOK,(long)sFail, gFarmStop?@" (Dừng)":@""]];
        if (total>0 && !gFarmStop)
            [self notifyDone:[NSString stringWithFormat:@"Hoàn tất %ld/%ld lượt — ✓%ld ✗%ld",(long)rounds,(long)total,(long)sOK,(long)sFail]];
    });
}
// Bao khi farm xong so luot da set: local notification (keu ca khi app o nen) + alert neu dang foreground.
- (void)notifyDone:(NSString *)msg{
    UNMutableNotificationContent *c=[UNMutableNotificationContent new];
    c.title=@"🚜 Farm Job"; c.body=msg; c.sound=[UNNotificationSound defaultSound];
    if (@available(iOS 15.0, *)) c.interruptionLevel=UNNotificationInterruptionLevelTimeSensitive;   // noi len nhu pin yeu, xuyen Focus, ca khi dang dung app khac
    UNNotificationRequest *rq=[UNNotificationRequest requestWithIdentifier:[NSString stringWithFormat:@"farmdone-%.0f",[NSDate date].timeIntervalSince1970] content:c trigger:nil];
    [[UNUserNotificationCenter currentNotificationCenter] addNotificationRequest:rq withCompletionHandler:nil];
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([UIApplication sharedApplication].applicationState==UIApplicationStateActive){
            UIAlertController *ac=[UIAlertController alertControllerWithTitle:@"Farm xong" message:msg preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:ac animated:YES completion:nil];
        }
    });
}
- (void)doStop{
    if (!gFarmRunning){ [self toast:@"Không có farm đang chạy"]; return; }
    gFarmStop=YES; [self toast:@"⏹ Đang dừng…"]; [self logln:@"⏹ Yêu cầu DỪNG — sẽ dừng sau job hiện tại."];
}
@end

// ===== Man quan ly tu khoa casino: UITableView chuan, o Them o tren, vuot sang trai de xoa, TU LUU ngay =====
@implementation CasinoKWVC {
    NSMutableArray<NSString *> *_items;
    UITableView *_table;
    UITextField *_add;
}
- (void)reloadItems{
    _items=[NSMutableArray array];
    for (NSString *ln in [casinoKWText() componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]){
        NSString *t=[ln stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (t.length) [_items addObject:t];
    }
}
- (void)persist{
    setCasinoKW([_items componentsJoinedByString:@"\n"]); (void)casinoNormKW();
    self.title=[NSString stringWithFormat:@"Từ khoá casino (%lu)",(unsigned long)_items.count];
}
- (void)viewDidLoad{
    [super viewDidLoad];
    self.view.backgroundColor=[UIColor systemGroupedBackgroundColor];
    [self reloadItems];
    self.title=[NSString stringWithFormat:@"Từ khoá casino (%lu)",(unsigned long)_items.count];
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"Mặc định" style:UIBarButtonItemStylePlain target:self action:@selector(resetDefault)];
    _add=[UITextField new]; _add.placeholder=@"Thêm từ khoá (vd: nổ hũ, 789bet)…"; _add.borderStyle=UITextBorderStyleRoundedRect;
    _add.delegate=self; _add.returnKeyType=UIReturnKeyDone; _add.clearButtonMode=UITextFieldViewModeWhileEditing;
    _add.autocapitalizationType=UITextAutocapitalizationTypeNone; _add.autocorrectionType=UITextAutocorrectionTypeNo;
    UIButton *addBtn=[UIButton buttonWithType:UIButtonTypeSystem]; [addBtn setTitle:@"＋ Thêm" forState:0];
    addBtn.titleLabel.font=[UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [addBtn addTarget:self action:@selector(addKW) forControlEvents:UIControlEventTouchUpInside];
    [addBtn setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *addRow=[[UIStackView alloc] initWithArrangedSubviews:@[_add,addBtn]];
    addRow.axis=UILayoutConstraintAxisHorizontal; addRow.spacing=8; addRow.alignment=UIStackViewAlignmentCenter;
    addRow.layoutMarginsRelativeArrangement=YES; addRow.directionalLayoutMargins=NSDirectionalEdgeInsetsMake(10,16,10,16);
    _table=[[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    _table.dataSource=self; _table.delegate=self; _table.keyboardDismissMode=UIScrollViewKeyboardDismissModeOnDrag;
    addRow.translatesAutoresizingMaskIntoConstraints=NO; _table.translatesAutoresizingMaskIntoConstraints=NO;
    [self.view addSubview:addRow]; [self.view addSubview:_table];
    UILayoutGuide *g=self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [addRow.topAnchor constraintEqualToAnchor:g.topAnchor],
        [addRow.leadingAnchor constraintEqualToAnchor:g.leadingAnchor], [addRow.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [_table.topAnchor constraintEqualToAnchor:addRow.bottomAnchor],
        [_table.leadingAnchor constraintEqualToAnchor:g.leadingAnchor], [_table.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [_table.bottomAnchor constraintEqualToAnchor:g.bottomAnchor] ]];
}
- (void)close{ [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)addKW{
    NSString *t=[_add.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!t.length) return;
    NSString *n=casinoNorm(t);
    if (n.length<2){ _add.text=@""; return; }
    for (NSString *x in _items) if ([casinoNorm(x) isEqualToString:n]){ _add.text=@""; return; }   // trung -> bo qua
    [_items insertObject:t atIndex:0]; _add.text=@"";
    [_table insertRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:0]] withRowAnimation:UITableViewRowAnimationAutomatic];
    [self persist];
}
- (BOOL)textFieldShouldReturn:(UITextField *)tf{ [self addKW]; return NO; }   // giu ban phim -> them lien tiep
- (void)resetDefault{
    UIAlertController *ac=[UIAlertController alertControllerWithTitle:@"Khôi phục mặc định?" message:@"Thay toàn bộ danh sách hiện tại bằng danh sách casino mặc định." preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Khôi phục" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a){
        setCasinoKW(@""); [self reloadItems]; [self persist]; [self->_table reloadData]; }]];
    [self presentViewController:ac animated:YES completion:nil];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s{ return _items.count; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s{
    return @"Comment chứa 1 trong các từ này (hoặc link t.me/) sẽ KHÔNG đăng, job báo die"; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s{
    return @"Vuốt sang trái để xoá · gõ có dấu hay không đều khớp · tự lưu ngay (không cần build lại)"; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip{
    UITableViewCell *c=[t dequeueReusableCellWithIdentifier:@"kw"];
    if (!c) c=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"kw"];
    c.textLabel.text=_items[ip.row]; c.textLabel.font=[UIFont systemFontOfSize:17];
    return c;
}
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip{
    if (st==UITableViewCellEditingStyleDelete){
        [_items removeObjectAtIndex:ip.row];
        [t deleteRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationAutomatic];
        [self persist];
    }
}
@end

static NSString *const kBGFarmTaskId=@"com.hoaqn.fbfarmkit.farmjob";
static void scheduleBGFarmTask(void){
    BGProcessingTaskRequest *req=[[BGProcessingTaskRequest alloc] initWithIdentifier:kBGFarmTaskId];
    req.requiresNetworkConnectivity=YES;
    req.earliestBeginDate=[NSDate dateWithTimeIntervalSinceNow:5*60];
    NSError *e=nil;
    [[BGTaskScheduler sharedScheduler] submitTaskRequest:req error:&e];
    if (e) NSLog(@"[BG] schedule fail: %@",e);
}
@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o{
    self.window=[[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.rootViewController=[VC new];
    [self.window makeKeyAndVisible];
    startKeepAlive();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{ serverLoop(); });
    [[BGTaskScheduler sharedScheduler] registerForTaskWithIdentifier:kBGFarmTaskId usingQueue:nil launchHandler:^(BGTask *task){
        [self handleBGFarmTask:(BGProcessingTask *)task];
    }];
    scheduleBGFarmTask();
    return YES;
}
- (void)handleBGFarmTask:(BGProcessingTask *)task{
    scheduleBGFarmTask();
    __weak BGProcessingTask *wt=task;
    task.expirationHandler=^{ [wt setTaskCompletedWithSuccess:NO]; };
    keepAliveResume();
    if (!gFarmRunning){
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{ serverLoop(); });
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(25*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        [wt setTaskCompletedWithSuccess:YES];
    });
}
- (void)applicationDidEnterBackground:(UIApplication *)a{
    keepAliveResume();
    if (gBgTaskId!=UIBackgroundTaskInvalid) [a endBackgroundTask:gBgTaskId];
    gBgTaskId=[a beginBackgroundTaskWithName:@"FarmKeepAlive" expirationHandler:^{
        [a endBackgroundTask:gBgTaskId]; gBgTaskId=UIBackgroundTaskInvalid;
    }];
    scheduleBGFarmTask();
}
- (void)applicationDidBecomeActive:(UIApplication *)a{
    keepAliveResume();
    if (gBgTaskId!=UIBackgroundTaskInvalid){ [a endBackgroundTask:gBgTaskId]; gBgTaskId=UIBackgroundTaskInvalid; }
}
- (void)applicationWillTerminate:(UIApplication *)a{
    scheduleBGFarmTask();
}
@end
int main(int argc,char*argv[]){
    @autoreleasepool{ return UIApplicationMain(argc,argv,nil,NSStringFromClass([AppDelegate class])); }
}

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
#import <AVFoundation/AVFoundation.h>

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

static NSString *fbContainer(void){
    NSString *base=@"/var/mobile/Containers/Data/Application";
    NSArray *subs=[[NSFileManager defaultManager] contentsOfDirectoryAtPath:base error:nil];
    for (NSString *s in subs){
        NSString *meta=[NSString stringWithFormat:@"%@/%@/.com.apple.mobile_container_manager.metadata.plist",base,s];
        NSDictionary *d=[NSDictionary dictionaryWithContentsOfFile:meta];
        if ([d[@"MCMMetadataIdentifier"] isEqualToString:@"com.facebook.Facebook"]) return [NSString stringWithFormat:@"%@/%@",base,s];
    }
    return nil;
}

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
    NSArray *services=@[@"com.facebook.graph",@"com.facebook.account.zmshimmed",@"com.facebook.accountstatus",@"com.facebook.tim"];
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
static void refreshToken(void){
    NSString *ck=nil,*tk=nil,*sr=nil; getCookieToken(&ck,&tk,&sr);
    gCookie=ck?:@""; gToken=tk?:@""; gSrc=sr?:@"";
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
// UA app FB that (HWMachine + iOS lay tu device). Khop device cang tot.
static NSString *fbUA(void){
    struct utsname u; uname(&u);
    NSString *hw=[NSString stringWithUTF8String:u.machine];
    NSString *os=[[UIDevice currentDevice].systemVersion stringByReplacingOccurrencesOfString:@"." withString:@"_"];
    return [NSString stringWithFormat:
        @"[FBAN/FBIOS;FBAV/588.1.0.66.71;FBBV/1119078847;FBDV/%@;FBMD/iPhone;FBSN/iOS;FBSV/%@;FBSS/3;FBID/phone;FBLC/vi_VN;FBOP/5;FBRV/0]",
        hw, os];
}
// Goi dong bo (tren background thread). method GET/POST/DELETE. params -> query (GET) hoac body (POST/DELETE).
// Tra body string; *statusOut = HTTP code (0 = loi mang/-1 err).
static NSString *fbCall(NSString *method, NSString *path, NSDictionary *params, NSInteger *statusOut){
    if (!gToken.length) refreshToken();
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
    [req setValue:[NSString stringWithFormat:@"OAuth %@", gToken] forHTTPHeaderField:@"Authorization"];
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
// Multipart upload bytes anh -> /me/photos?published=<...> ; tra body, *statusOut=code.
static NSString *fbUploadPhotoData(NSData *img, BOOL published, NSInteger *statusOut){
    if (!gToken.length) refreshToken();
    NSString *bd=[NSString stringWithFormat:@"----FBAVT%ld%u",(long)time(NULL),arc4random_uniform(999999)];
    NSMutableData *body=[NSMutableData data];
    void(^add)(NSString*)=^(NSString*s){ [body appendData:[s dataUsingEncoding:NSUTF8StringEncoding]]; };
    add([NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"source\"; filename=\"a.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n",bd]);
    [body appendData:img];
    add([NSString stringWithFormat:@"\r\n--%@--\r\n",bd]);
    NSString *url=[NSString stringWithFormat:@"https://b-graph.facebook.com/me/photos?published=%@",published?@"true":@"false"];
    NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    req.HTTPMethod=@"POST"; req.timeoutInterval=45;
    [req setValue:[NSString stringWithFormat:@"OAuth %@",gToken] forHTTPHeaderField:@"Authorization"];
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
// PHAN 3: HTTP server 127.0.0.1:9090 (JSON) + audio keepalive (port RIENG, tranh dung 46980 cua tweak cu)
// ============================================================================
static NSString *buildJSON(void){
    refreshToken();
    NSString *all=(gCookie.length||gToken.length)?[NSString stringWithFormat:@"%@|%@",gCookie,gToken]:@"";
    NSDictionary *o=@{ @"cookie":gCookie?:@"", @"token":gToken?:@"", @"all_cookie_token":all };
    NSData *jd=[NSJSONSerialization dataWithJSONObject:o options:0 error:nil];
    return jd?[[NSString alloc] initWithData:jd encoding:NSUTF8StringEncoding]:@"{}";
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
                char buf[2048]; (void)recv(c,buf,sizeof(buf),0);
                NSString *js=buildJSON();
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
static void startKeepAlive(void){
    @try{
        NSError *e=nil;
        [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback withOptions:AVAudioSessionCategoryOptionMixWithOthers error:&e];
        [[AVAudioSession sharedInstance] setActive:YES error:&e];
        gKeepAlive=[[AVAudioPlayer alloc] initWithData:makeSilentWav() error:&e];
        gKeepAlive.numberOfLoops=-1; gKeepAlive.volume=0.0;
        [gKeepAlive prepareToPlay]; [gKeepAlive play];
    }@catch(__unused NSException *ex){}
}

// ============================================================================
// PHAN 4: UI TEST TAY
// ============================================================================
@interface VC : UIViewController <UITextFieldDelegate>
@property(strong) UITextField *objField;      // object id / uid
@property(strong) UITextField *textField;     // message / link / param
@property(strong) UITextView  *out;           // ket qua
@property(strong) UILabel     *status;        // token status
@end
@implementation VC

- (UIButton *)btn:(NSString *)title sel:(SEL)sel color:(UIColor *)color{
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:0];
    [b setTitleColor:[UIColor whiteColor] forState:0];
    b.backgroundColor=color; b.titleLabel.font=[UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    b.layer.cornerRadius=10; b.titleLabel.adjustsFontSizeToFitWidth=YES; b.titleLabel.minimumScaleFactor=0.55;
    b.titleLabel.textAlignment=NSTextAlignmentCenter;
    b.layer.shadowColor=[UIColor blackColor].CGColor; b.layer.shadowOpacity=0.12; b.layer.shadowRadius=2; b.layer.shadowOffset=CGSizeMake(0,1);
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    [b.heightAnchor constraintEqualToConstant:42].active=YES;
    return b;
}
- (UIStackView *)row:(NSArray *)views{
    UIStackView *s=[[UIStackView alloc] initWithArrangedSubviews:views];
    s.axis=UILayoutConstraintAxisHorizontal; s.distribution=UIStackViewDistributionFillEqually; s.spacing=6;
    return s;
}
- (UITextField *)field:(NSString *)ph{
    UITextField *f=[UITextField new]; f.placeholder=ph; f.borderStyle=UITextBorderStyleRoundedRect;
    f.autocorrectionType=UITextAutocorrectionTypeNo; f.autocapitalizationType=UITextAutocapitalizationTypeNone;
    f.font=[UIFont systemFontOfSize:14]; f.delegate=self; f.clearButtonMode=UITextFieldViewModeWhileEditing;
    f.backgroundColor=[UIColor secondarySystemBackgroundColor];
    [f.heightAnchor constraintEqualToConstant:40].active=YES;
    return f;
}

- (void)viewDidLoad{
    [super viewDidLoad];
    self.view.backgroundColor=[UIColor systemBackgroundColor];
    UIColor *fbblue=[UIColor colorWithRed:0.09 green:0.47 blue:0.95 alpha:1];
    UIColor *blue=[UIColor colorWithRed:0.10 green:0.52 blue:1.0 alpha:1];
    UIColor *green=[UIColor colorWithRed:0.13 green:0.60 blue:0.33 alpha:1];
    UIColor *purple=[UIColor colorWithRed:0.50 green:0.23 blue:0.83 alpha:1];
    UIColor *orange=[UIColor colorWithRed:0.95 green:0.52 blue:0.10 alpha:1];
    UIColor *gray=[UIColor colorWithWhite:0.45 alpha:1];

    UILabel *title=[UILabel new]; title.text=@"⚡ Pury"; title.textColor=fbblue;
    title.font=[UIFont systemFontOfSize:20 weight:UIFontWeightBold];

    // ----- the status card -----
    self.status=[UILabel new]; self.status.numberOfLines=0;
    self.status.font=[UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightMedium];
    UIView *card=[UIView new]; card.backgroundColor=[UIColor secondarySystemBackgroundColor]; card.layer.cornerRadius=10;
    self.status.translatesAutoresizingMaskIntoConstraints=NO; [card addSubview:self.status];
    [NSLayoutConstraint activateConstraints:@[
        [self.status.topAnchor constraintEqualToAnchor:card.topAnchor constant:8],
        [self.status.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-8],
        [self.status.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:10],
        [self.status.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-10],
    ]];

    self.objField=[self field:@"Object ID / UID  (vd 123_456, uid follow, hoac path GET custom)"];
    self.textField=[self field:@"Message / Link / Param  (comment, share link...)"];

    UIStackView *tokRow=[self row:@[
        [self btn:@"📋 Copy cookie|token" sel:@selector(doCopy) color:fbblue],
        [self btn:@"🔄 Lam moi" sel:@selector(doRefresh) color:gray],
    ]];
    UIStackView *reacts=[self row:@[
        [self btn:@"LIKE" sel:@selector(rLike) color:blue],
        [self btn:@"LOVE" sel:@selector(rLove) color:blue],
        [self btn:@"HAHA" sel:@selector(rHaha) color:blue],
        [self btn:@"WOW"  sel:@selector(rWow)  color:blue],
        [self btn:@"SAD"  sel:@selector(rSad)  color:blue],
        [self btn:@"ANGRY" sel:@selector(rAngry) color:blue],
    ]];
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
        [self btn:@"Join nhom" sel:@selector(doJoinGroup) color:green],
        [self btn:@"Check AVT" sel:@selector(doCheckAvt) color:purple],
        [self btn:@"Upload AVT" sel:@selector(doUploadAvt) color:green],
    ]];
    UIStackView *acts4=[self row:@[
        [self btn:@"📖 API mau" sel:@selector(doSamples) color:orange],
        [self btn:@"GET custom" sel:@selector(doCustomGet) color:gray],
    ]];

    self.out=[UITextView new]; self.out.editable=NO; self.out.selectable=YES;
    self.out.font=[UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightRegular];
    self.out.backgroundColor=[UIColor colorWithWhite:0.08 alpha:1]; self.out.textColor=[UIColor colorWithWhite:0.92 alpha:1];
    self.out.layer.cornerRadius=10; self.out.textContainerInset=UIEdgeInsetsMake(10,8,10,8);

    UIStackView *v=[[UIStackView alloc] initWithArrangedSubviews:@[
        title, card, tokRow, self.objField, self.textField, reacts, acts1, acts2, acts3, acts4 ]];
    v.axis=UILayoutConstraintAxisVertical; v.spacing=8;
    v.translatesAutoresizingMaskIntoConstraints=NO; self.out.translatesAutoresizingMaskIntoConstraints=NO;
    [self.view addSubview:v]; [self.view addSubview:self.out];
    UILayoutGuide *g=self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [v.topAnchor constraintEqualToAnchor:g.topAnchor constant:8],
        [v.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:10],
        [v.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-10],
        [self.out.topAnchor constraintEqualToAnchor:v.bottomAnchor constant:8],
        [self.out.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:10],
        [self.out.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-10],
        [self.out.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-8],
        [self.out.heightAnchor constraintGreaterThanOrEqualToConstant:140],
    ]];
    [self doRefresh];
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
    NSString *th=gToken.length>18?[gToken substringToIndex:18]:gToken;
    NSString *ok=gToken.length?@"✅":@"❌";
    self.status.text=[NSString stringWithFormat:@"%@ token=%lu (%@)  %@…\ncookie=%lu  •  server 127.0.0.1:9090",
        ok,(unsigned long)gToken.length, gSrc, th, (unsigned long)gCookie.length];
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
- (NSString *)obj{ return [self.objField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] ?: @""; }
- (NSString *)txt{ return self.textField.text ?: @""; }

- (void)doRefresh{ refreshToken(); [self showStatus]; self.out.text=@"San sang. Nhap Object ID + Text roi bam nut,\nhoac bam '📖 API mau' de xem vi du (tu dien san o)."; }
- (void)doCopy{
    NSString *p=(gCookie.length||gToken.length)?[NSString stringWithFormat:@"%@|%@",gCookie,gToken]:@"";
    if (p.length){ [UIPasteboard generalPasteboard].string=p; [self toast:@"✅ Da copy cookie|token vao clipboard"]; }
    else { refreshToken(); [self showStatus]; [self toast:@"❌ Chua co token (FB da dang nhap chua?)"]; }
}
// Danh sach API mau: {ten, obj-prefill, text-prefill, mo ta + nut can bam}
- (void)doSamples{
    [self.view endEditing:YES];
    UIAlertController *ac=[UIAlertController alertControllerWithTitle:@"📖 API mau"
        message:@"Chon 1 vi du → tu dien san o Object/Text, roi bam nut tuong ung de chay" preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *samples=@[
        @[@"GET /me (id,name,email)",   @"me?fields=id,name,email",                      @"", @"GET  me?fields=id,name,email   → bam 'GET custom'"],
        @[@"GET quyen token",           @"me/permissions",                              @"", @"GET  me/permissions   → bam 'GET custom'"],
        @[@"GET pages cua acc",         @"me/accounts?fields=id,name,access_token",     @"", @"GET  me/accounts   → bam 'GET custom'"],
        @[@"GET reaction 1 bai",        @"POST_ID?fields=reactions.summary(true).limit(0)", @"", @"doi POST_ID → bam 'GET custom' (xem viewer_reaction)"],
        @[@"GET comments 1 bai",        @"POST_ID/comments?fields=id,message,from",     @"", @"doi POST_ID → bam 'GET custom'"],
        @[@"Comment vao bai",           @"POST_ID",                 @"Noi dung comment", @"POST  {obj}/comments   → bam 'Comment'"],
        @[@"Reply comment",             @"COMMENT_ID",              @"Noi dung reply",   @"POST  {COMMENT_ID}/comments   → Object = comment id, bam 'Comment'"],
        @[@"React LOVE",                @"POST_ID",                 @"",                 @"POST  {obj}/reactions type=LOVE   → bam nut 'LOVE'"],
        @[@"Like 1 bai",                @"POST_ID",                 @"",                 @"POST  {obj}/likes   → bam 'Like'"],
        @[@"Follow user",               @"UID",                     @"",                 @"POST  {uid}/subscribers   → bam 'Follow'"],
        @[@"Vao nhom (join)",           @"https://www.facebook.com/share/g/XXXX/", @"",   @"Object = ID so HOAC link (web/phone/share/vanity) → bam 'Join nhom' (tu resolve ra id; group can duyet = gui yeu cau, tra true)"],
        @[@"Share link len tuong",      @"",   @"https://www.facebook.com/reel/123",     @"POST  me/feed link=...   → bam 'Share'"],
        @[@"Check AVT (co anh chua)",   @"",                        @"",                 @"GET  me?fields=picture → bam 'Check AVT' (co 't39.30808' = da co avatar)"],
        @[@"Upload AVT (public/LAN)",   @"",   @"http://192.168.4.251:3001/pinterest/api/photos", @"Text = URL anh public HOAC server LAN → bam 'Upload AVT'. App tu tai anh roi multipart up (LAN 192.168.* OK). Object = caption"],
    ];
    for (NSArray *s in samples){
        NSString *name=s[0], *ob=s[1], *tx=s[2], *desc=s[3];
        [ac addAction:[UIAlertAction actionWithTitle:name style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){
            self.objField.text=ob; self.textField.text=tx;
            self.out.text=[NSString stringWithFormat:@"📖 MAU: %@\n\n%@\n\nObject = %@\nText   = %@\n\n(Da dien san → bam nut tuong ung de chay)",
                name, desc, ob.length?ob:@"(trong)", tx.length?tx:@"(trong)"];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"Dong" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView=self.view;
    ac.popoverPresentationController.sourceRect=CGRectMake(self.view.bounds.size.width/2, self.view.bounds.size.height-60, 1, 1);
    [self presentViewController:ac animated:YES completion:nil];
}
// Object RONG ma goi API object-scope -> path thanh "/likes" -> FB 400 "Object 'likes' does not exist".
// Chan truoc + bao ro thay vi de FB tra 400 kho hieu.
- (NSString *)needObj{
    NSString *o=[self obj];
    if (!o.length){ [self toast:@"❌ Nhap Object ID / UID vao o tren truoc"]; return nil; }
    return o;
}
- (void)doMe{ [self run:@"GET /me" method:@"GET" path:@"me?fields=id,name,email" params:nil]; }
- (void)doComment{ NSString *o=[self needObj]; if (!o) return;
    if (![self txt].length){ [self toast:@"❌ Nhap noi dung comment vao o duoi"]; return; }
    [self run:@"Comment" method:@"POST" path:[NSString stringWithFormat:@"%@/comments",o] params:@{@"message":[self txt]}]; }
- (void)doLike{ NSString *o=[self needObj]; if (!o) return; [self run:@"Like" method:@"POST" path:[NSString stringWithFormat:@"%@/likes",o] params:nil]; }
- (void)doUnlike{ NSString *o=[self needObj]; if (!o) return; [self run:@"Unlike" method:@"DELETE" path:[NSString stringWithFormat:@"%@/likes",o] params:nil]; }
- (void)doFollow{ NSString *o=[self needObj]; if (!o) return; [self run:@"Follow" method:@"POST" path:[NSString stringWithFormat:@"%@/subscribers",o] params:nil]; }
- (void)doShare{ if (![self txt].length){ [self toast:@"❌ Nhap Link vao o duoi truoc"]; return; }
    [self run:@"Share" method:@"POST" path:@"me/feed" params:@{@"link":[self txt]}]; }
- (void)doCustomGet{ NSString *o=[self needObj]; if (!o) return; [self run:@"GET custom" method:@"GET" path:o params:nil]; }
// Check AVT: GET /{id or me}?fields=picture -> anh that nam album t39.30808-1 -> co avatar.
- (void)doCheckAvt{
    [self.view endEditing:YES];
    NSString *who=[self obj].length?[self obj]:@"me";
    self.out.text=[NSString stringWithFormat:@"… Check AVT: GET %@?fields=picture", who];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSInteger code=0; NSString *res=fbCall(@"GET",[NSString stringWithFormat:@"%@?fields=picture",who],nil,&code);
        BOOL has=([res rangeOfString:@"t39.30808"].location!=NSNotFound);
        dispatch_async(dispatch_get_main_queue(), ^{
            self.out.text=[NSString stringWithFormat:@"Check AVT (%@)\n[HTTP %ld]\n%@\n\n=> %@", who, (long)code, res,
                has?@"✅ DA CO avatar (album t39.30808)":@"❌ CHUA co avatar (silhouette) hoac khong doc duoc"];
        });
    });
}
// Upload AVT: o Text = URL anh (CONG KHAI hoac SERVER LAN 192.168.*). App TU TAI anh (device-side,
//   voi toi LAN) -> multipart /me/photos?published=false -> photo_id -> /me/picture photo=<id> (caption=o Object).
- (void)doUploadAvt{
    [self.view endEditing:YES];
    NSString *src=[self txt];
    if (![src hasPrefix:@"http"]){ [self toast:@"❌ O Text: dan URL anh (public HOAC server LAN http://192.168...)"]; return; }
    NSString *cap=[self obj];
    self.out.text=[NSString stringWithFormat:@"… Upload AVT\nB1: app tai anh tu %@", src];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSInteger dc=0; NSData *img=downloadImage(src,&dc);
        if (img.length<500){ dispatch_async(dispatch_get_main_queue(), ^{ self.out.text=[NSString stringWithFormat:@"Upload AVT\n❌ Tai anh FAIL [HTTP %ld] (%lu bytes)\n%@\n(kiem URL/mang LAN co toi khong)",(long)dc,(unsigned long)img.length,src]; }); return; }
        NSInteger c1=0; NSString *r1=fbUploadPhotoData(img,NO,&c1);
        NSString *pid=firstGroup(r1,@"\"id\"\\s*:\\s*\"([0-9]+)\"");
        if (!pid.length){ dispatch_async(dispatch_get_main_queue(), ^{ self.out.text=[NSString stringWithFormat:@"Upload AVT\n(tai %lu bytes OK)\n❌ B2 upload /me/photos FAIL [HTTP %ld]\n%@",(unsigned long)img.length,(long)c1,r1]; }); return; }
        NSDictionary *pr=cap.length?@{@"photo":pid,@"caption":cap}:@{@"photo":pid};
        NSInteger c2=0; NSString *r2=fbCall(@"POST",@"me/picture",pr,&c2);
        dispatch_async(dispatch_get_main_queue(), ^{
            self.out.text=[NSString stringWithFormat:@"Upload AVT (tai %lu bytes)\nB2 photo_id=%@ [HTTP %ld]\nB3 set /me/picture [HTTP %ld]\n%@\n\n=> %@",
                (unsigned long)img.length,pid,(long)c1,(long)c2,r2, (c2==200?@"✅ Da set avatar":@"❌ Set that bai")];
        });
    });
}
// Vao nhom: POST {GROUP_ID}/members member=<uid cua chinh acc>. group mo = vao luon; group can duyet = gui yeu cau (true).
// Object nhan ID so HOAC link (web/phone/share/vanity) -> tu resolve ra id so (resolveGroupId) tren background.
- (void)doJoinGroup{
    [self.view endEditing:YES];
    NSString *uid=cuserFromCookie(gCookie);
    if (!uid.length){ refreshToken(); uid=cuserFromCookie(gCookie); }
    if (!uid.length){ [self toast:@"❌ Chua co uid (cookie c_user). FB da dang nhap chua?"]; return; }
    NSString *in=[self obj];
    if (!in.length){ [self toast:@"❌ Nhap GROUP ID / link nhom vao o Object"]; return; }
    self.out.text=[NSString stringWithFormat:@"… Join nhom\nresolve: %@", in];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSString *gid=resolveGroupId(in);
        if (!gid.length){
            dispatch_async(dispatch_get_main_queue(), ^{ self.out.text=[NSString stringWithFormat:@"Join nhom\n❌ Khong resolve duoc GROUP ID tu:\n%@", in]; });
            return;
        }
        NSString *path=[NSString stringWithFormat:@"%@/members",gid];
        NSInteger code=0; NSString *res=fbCall(@"POST",path,@{@"member":uid},&code);
        if (res.length>4000) res=[res substringToIndex:4000];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.out.text=[NSString stringWithFormat:@"Join nhom (gid=%@, member=%@)\nPOST %@\n\n[HTTP %ld]\n%@", gid, uid, path, (long)code, res];
        });
    });
}
- (void)react:(NSString *)type{ NSString *o=[self needObj]; if (!o) return; [self run:[@"React " stringByAppendingString:type] method:@"POST" path:[NSString stringWithFormat:@"%@/reactions",o] params:@{@"type":type}]; }
- (void)rLike{ [self react:@"LIKE"]; }
- (void)rLove{ [self react:@"LOVE"]; }
- (void)rHaha{ [self react:@"HAHA"]; }
- (void)rWow{ [self react:@"WOW"]; }
- (void)rSad{ [self react:@"SAD"]; }
- (void)rAngry{ [self react:@"ANGRY"]; }
@end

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
    return YES;
}
@end
int main(int argc,char*argv[]){
    @autoreleasepool{ return UIApplicationMain(argc,argv,nil,NSStringFromClass([AppDelegate class])); }
}

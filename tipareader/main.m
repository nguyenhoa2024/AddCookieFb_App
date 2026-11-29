// FBTokenReader - app TrollStore RIENG (nojb), doc cookie|token thang tu FB GOC.
// KHONG mod FB, KHONG keychain: doc 2 file trong container FB (can entitlement doc file rong):
//   Library/Cookies/Cookies.binarycookies   -> c_user;xs;fr;datr;sb
//   Library/Preferences/com.facebook.Facebook.plist -> token EAAAAA...
// Da nghien cuu tren may nojb 192.168.6.32: 2 file nay doc duoc + chua du data.
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <unistd.h>
#import <errno.h>
#import <string.h>
#import <spawn.h>
#import <sys/wait.h>
#import <sys/stat.h>
#import <AVFoundation/AVFoundation.h>
extern char **environ;
// persona SPI (TrollStore: spawn process as root qua persona uid 0; can entitlement com.apple.private.persona-mgmt)
extern int posix_spawnattr_set_persona_np(posix_spawnattr_t*, uid_t, uint32_t);
extern int posix_spawnattr_set_persona_uid_np(posix_spawnattr_t*, uid_t);
extern int posix_spawnattr_set_persona_gid_np(posix_spawnattr_t*, gid_t);
#define PERSONA_FLAGS_OVERRIDE 1

// ===== parse Apple binarycookies -> "c_user=..;xs=..;fr=..;datr=..;sb=.." =====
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

// Token EAAAAA. Lay NGAN NHAT >=150 roi CAT den ZDZD cuoi (bo byte bat lo nhu "3A"). Token FB ket thuc bang ZD.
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

// ===== TOKEN tu KEYCHAIN (tin cay nhat - acc vua login CHI co token o keychain, chua ghi file) =====
// Can entitlement gia keychain-access-groups = T84QZS65DQ.platformFamily (TrollStore ky duoc).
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

// Token tu FILE (fallback khi keychain khong co): plist / FFLogger.sql / -wal, roi scan container. Lay NGAN NHAT.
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

// Tra cookie + token (token: keychain truoc, file fallback, cat ZDZD). src = "keychain"/"file".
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

static NSString *buildPayload(NSString **info){
    NSString *fb=fbContainer();
    if (!fb){ if(info)*info=@"Khong thay container Facebook (FB chua cai?)"; return @""; }
    NSString *cookie=nil,*token=nil,*src=nil; getCookieToken(&cookie,&token,&src);
    if (info) *info=[NSString stringWithFormat:@"container %@\ncookie_len=%lu  token_len=%lu (%@)\nAPI: http://127.0.0.1:46981",
                     fb.lastPathComponent,(unsigned long)cookie.length,(unsigned long)token.length, src];
    if (!cookie.length && !token.length) return @"";
    return [NSString stringWithFormat:@"%@|%@", cookie, token];
}

// ===== HTTP API localhost 127.0.0.1:46981 cho XXTouch goi (app PHAI o foreground thi server moi song) =====
// Tra JSON: {"cookie":"...","token":"...","all_cookie_token":"cookie|token"}
static void sendResp(int fd, NSData *body){
    NSString *head=[NSString stringWithFormat:
        @"HTTP/1.1 200 OK\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: %lu\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n",
        (unsigned long)body.length];
    NSData *h=[head dataUsingEncoding:NSUTF8StringEncoding];
    send(fd,h.bytes,h.length,0);
    if (body.length) send(fd,body.bytes,body.length,0);
}
static void serverLoop(void){
    const int kPort=46981;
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
                NSString *cookie=nil,*token=nil; getCookieToken(&cookie,&token,NULL);
                NSString *all=(cookie.length||token.length)?[NSString stringWithFormat:@"%@|%@",cookie,token]:@"";
                NSDictionary *obj=@{ @"cookie":cookie?:@"", @"token":token?:@"", @"all_cookie_token":all };
                NSData *jd=[NSJSONSerialization dataWithJSONObject:obj options:0 error:nil] ?: [@"{}" dataUsingEncoding:NSUTF8StringEncoding];
                sendResp(c,jd);
            }
            close(c);
        }
        close(fd); sleep(2);
    }
}

// ===== LAUNCHDAEMON: chay tu boot, khong can mo app (zero-open), song qua reboot =====
#define DAEMON_LABEL  "com.hoaqn.fbtokenreaderd"
#define DAEMON_PLIST  "/Library/LaunchDaemons/com.hoaqn.fbtokenreaderd.plist"
static void dlog(NSString *s){ // log de soi tu XXTouch (jail 1ferver) - best effort, append
    @try{
        NSString *p=@"/var/mobile/Media/1ferver/lua/scripts/daemon_log.txt";
        NSString *old=[NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:nil] ?: @"";
        NSString *line=[NSString stringWithFormat:@"%@ | %@\n", [NSDate date], s];
        [[old stringByAppendingString:line] writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }@catch(__unused NSException*e){}
}
// spawn 1 binary nhu ROOT qua persona (TrollStore). Tra exit code, -1 neu loi.
static int spawnRoot(NSString *path, NSArray<NSString*> *args){
    NSMutableArray *a=[NSMutableArray arrayWithObject:path];
    if (args) [a addObjectsFromArray:args];
    char **argv=(char**)malloc((a.count+1)*sizeof(char*));
    for (NSUInteger i=0;i<a.count;i++) argv[i]=strdup([a[i] UTF8String]);
    argv[a.count]=NULL;
    posix_spawnattr_t attr; posix_spawnattr_init(&attr);
    posix_spawnattr_set_persona_np(&attr, 99, PERSONA_FLAGS_OVERRIDE);
    posix_spawnattr_set_persona_uid_np(&attr, 0);
    posix_spawnattr_set_persona_gid_np(&attr, 0);
    pid_t pid=0;
    int r=posix_spawn(&pid,[path fileSystemRepresentation],NULL,&attr,argv,environ);
    posix_spawnattr_destroy(&attr);
    for (NSUInteger i=0;i<a.count;i++) free(argv[i]); free(argv);
    if (r!=0) return -1;
    int st=0; waitpid(pid,&st,0);
    return WIFEXITED(st)?WEXITSTATUS(st):-1;
}
// Chay nhu ROOT (duoc spawnRoot goi voi --install): ghi plist + load launchd.
static void installDaemonAsRoot(void){
    NSString *bin=[[NSBundle mainBundle] executablePath];
    NSString *plist=[NSString stringWithFormat:
        @"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
         "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
         "<plist version=\"1.0\"><dict>"
         "<key>Label</key><string>%s</string>"
         "<key>ProgramArguments</key><array><string>%@</string><string>--daemon</string></array>"
         "<key>RunAtLoad</key><true/>"
         "<key>KeepAlive</key><true/>"
         "<key>UserName</key><string>mobile</string>"
         "<key>StandardOutPath</key><string>/dev/null</string>"
         "<key>StandardErrorPath</key><string>/dev/null</string>"
         "</dict></plist>", DAEMON_LABEL, bin];
    NSError *e=nil;
    BOOL w=[plist writeToFile:@DAEMON_PLIST atomically:YES encoding:NSUTF8StringEncoding error:&e];
    chown(DAEMON_PLIST, 0, 0); chmod(DAEMON_PLIST, 0644);
    BOOL exists=[[NSFileManager defaultManager] fileExistsAtPath:@DAEMON_PLIST];
    dlog([NSString stringWithFormat:@"install(root uid=%d): write=%d exists=%d bin=%@ err=%@",(int)getuid(),w,exists,bin,e?e.localizedDescription:@"-"]);
    // load ngay (best-effort; neu /bin/launchctl co). Neu khong, reboot se tu RunAtLoad.
    char *av[]={"/bin/launchctl","bootstrap","system",(char*)DAEMON_PLIST,NULL};
    pid_t pid; if (posix_spawn(&pid,"/bin/launchctl",NULL,NULL,av,environ)==0){ int st; waitpid(pid,&st,0);
        dlog([NSString stringWithFormat:@"launchctl bootstrap exit=%d",WIFEXITED(st)?WEXITSTATUS(st):-1]); }
    else dlog(@"launchctl spawn FAIL (khong co /bin/launchctl)");
}
// Goi tu app (mobile) luc mo: spawnRoot chinh minh voi --install de ghi plist as root.
static void ensureDaemon(void){
    NSString *bin=[[NSBundle mainBundle] executablePath];
    int rc=spawnRoot(bin, @[@"--install"]);
    dlog([NSString stringWithFormat:@"ensureDaemon: spawnRoot --install rc=%d",rc]);
}

// ===== GIU APP SONG NEN (audio im lang) de server 46981 van chay khi app khong foreground =====
// Mo app 1 lan -> chay nen mai (toi khi reboot/force-quit). Phat WAV im lang lap vo han, volume 0.
static AVAudioPlayer *gKeepAlive;
static NSData *makeSilentWav(void){
    int sr=8000, ch=1, bits=16, dataLen=sr*ch*(bits/8); // 1s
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

// ===== UI =====
@interface VC : UIViewController
@property(strong) UITextView *tv;
@property(strong) NSString *payload;
@end
@implementation VC
- (void)viewDidLoad{
    [super viewDidLoad];
    self.view.backgroundColor=[UIColor systemBackgroundColor];
    UIButton *reBtn=[UIButton buttonWithType:UIButtonTypeSystem]; [reBtn setTitle:@"Lam moi" forState:0]; [reBtn addTarget:self action:@selector(doRun) forControlEvents:UIControlEventTouchUpInside];
    UIButton *cpBtn=[UIButton buttonWithType:UIButtonTypeSystem]; [cpBtn setTitle:@"Copy cookie|token" forState:0]; [cpBtn addTarget:self action:@selector(doCopy) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *sv=[[UIStackView alloc] initWithArrangedSubviews:@[reBtn,cpBtn]];
    sv.axis=UILayoutConstraintAxisHorizontal; sv.distribution=UIStackViewDistributionFillEqually;
    UITextView *tv=[UITextView new]; tv.editable=NO; tv.font=[UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular]; self.tv=tv;
    sv.translatesAutoresizingMaskIntoConstraints=NO; tv.translatesAutoresizingMaskIntoConstraints=NO;
    [self.view addSubview:sv]; [self.view addSubview:tv];
    UILayoutGuide *g=self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [sv.topAnchor constraintEqualToAnchor:g.topAnchor constant:8],
        [sv.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:12],
        [sv.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-12],
        [sv.heightAnchor constraintEqualToConstant:44],
        [tv.topAnchor constraintEqualToAnchor:sv.bottomAnchor constant:8],
        [tv.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:8],
        [tv.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-8],
        [tv.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-8],
    ]];
    [self doRun];
}
- (void)doRun{
    NSString *info=nil; NSString *p=buildPayload(&info); self.payload=p;
    NSMutableString *s=[NSMutableString string];
    [s appendFormat:@"%@\n\n",info?:@""];
    if (p.length){ [UIPasteboard generalPasteboard].string=p; [s appendString:@"DA COPY vao clipboard:\n\n"]; [s appendString:p]; [s appendString:@"\n"]; }
    else [s appendString:@"Khong lay duoc. FB da dang nhap chua? App co quyen doc file khong?"];
    self.tv.text=s;
}
- (void)doCopy{ if(self.payload.length) [UIPasteboard generalPasteboard].string=self.payload; }
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o{
    self.window=[[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.rootViewController=[VC new];
    [self.window makeKeyAndVisible];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{ ensureDaemon(); }); // cai LaunchDaemon (zero-open)
    startKeepAlive();                                                                   // giu song nen (fallback khi chua co daemon)
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{ serverLoop(); }); // HTTP API 46981
    return YES;
}
@end

int main(int argc,char*argv[]){
    @autoreleasepool{
        if (argc>1 && strcmp(argv[1],"--daemon")==0){      // launchd chay: chi server, khong UI
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{ serverLoop(); });
            [[NSRunLoop currentRunLoop] run];
            return 0;
        }
        if (argc>1 && strcmp(argv[1],"--install")==0){     // duoc spawnRoot goi (chay as root): ghi plist + load
            installDaemonAsRoot();
            return 0;
        }
        return UIApplicationMain(argc,argv,nil,NSStringFromClass([AppDelegate class]));
    }
}

// FBTokenReader - app TrollStore RIENG (nojb), doc cookie|token thang tu FB GOC.
// KHONG mod FB, KHONG keychain: doc 2 file trong container FB (can entitlement doc file rong):
//   Library/Cookies/Cookies.binarycookies   -> c_user;xs;fr;datr;sb
//   Library/Preferences/com.facebook.Facebook.plist -> token EAAAAA...
// Da nghien cuu tren may nojb 192.168.6.32: 2 file nay doc duoc + chua du data.
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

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

// token EAAAAA... (app id 6628568379). Lay NGAN NHAT >=150 (loai token scoped ngan + bo byte bat lo "3A").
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
// Doc token tu NHIEU nguon: plist (cfprefsd co luc chua flush -> hut) roi FFLogger.sql (FB ghi truc tiep, on dinh hon).
static NSString *readToken(NSString *container){
    for (NSString *rel in @[@"Library/Preferences/com.facebook.Facebook.plist", @"Documents/FFLogger.sql"]){
        NSData *d=[NSData dataWithContentsOfFile:[container stringByAppendingPathComponent:rel]];
        if (!d) continue;
        NSString *s=[[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding];
        NSString *t=tokenFromStr(s);
        if (t) return t;
    }
    return @"";
}

static NSString *buildPayload(NSString **info){
    NSString *fb=fbContainer();
    if (!fb){ if(info)*info=@"Khong thay container Facebook (FB chua cai?)"; return @""; }
    NSString *cookie=readCookies([fb stringByAppendingPathComponent:@"Library/Cookies/Cookies.binarycookies"]);
    NSString *token=readToken(fb);
    if (info) *info=[NSString stringWithFormat:@"container %@\ncookie_len=%lu  token_len=%lu",
                     fb.lastPathComponent,(unsigned long)cookie.length,(unsigned long)token.length];
    if (!cookie.length && !token.length) return @"";
    return [NSString stringWithFormat:@"%@|%@", cookie, token];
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
    return YES;
}
@end

int main(int argc,char*argv[]){ @autoreleasepool{ return UIApplicationMain(argc,argv,nil,NSStringFromClass([AppDelegate class])); } }

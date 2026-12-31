// FBIntSniff - inject vao com.facebook.Facebook (TWEAK RIENG, tach khoi FBRegSniff/FBFarmKit).
// MUC DICH: bat BODY THAT cua cac mutation TUONG TAC (like/react/comment/follow/share/
// group-join). FBRegSniff hook NSJSONSerialization -> KHONG bat duoc body tuong tac vi
// FB serialize chung qua Tigon (form-encode doc_id+variables), KHONG qua NSJSON. Day la
// PROBE: hook nhieu chokepoint PUBLIC khac (pre-encryption, RASP-safe, read-only) de xem
// layer nao lo cleartext:
//   [1] -[NSString stringByAddingPercentEncodingWithAllowedCharacters:]  (variables JSON truoc URL-encode)
//   [2] -[NSMutableURLRequest setHTTPBody:]                              (body NSURLSession neu co)
//   [3] -[NSString dataUsingEncoding:]                                  (body string -> data cuoi cung)
// Moi hit ghi kem HOOK= de biet chokepoint nao bat duoc -> chon layer dung.
// Ket qua: <FB container>/Documents/fb_int_capture.log (doc qua SSH). CHI LOG, khong sua.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <stdio.h>
#include <string.h>
#include <ctype.h>

static NSString *gPath;
static long gBytes = 0;
static const long kCap = 8L*1024*1024;   // tran 8MB thi ngung ghi
static void runtimeDump(void);           // forward-ref: trigger tu hook post-load

// Chu ky manh cua body tuong tac (telemetry NSJSON KHONG co "variables"/"fb_api_req").
// Dung literal search (nhanh) tren chuoi goc; field name GraphQL von lowercase.
static BOOL looksLikeBody(NSString *s){
    if (s.length < 20 || s.length > 300000) return NO;
    static NSArray *sig;
    if (!sig) sig = @[@"variables", @"fb_api_req_friendly_name", @"reaction_type",
                      @"feedback_id", @"feedback_reaction", @"comment_text", @"message_text",
                      @"inline_comment", @"reshare", @"group_id", @"member_id",
                      @"subscribe", @"doc_id="];
    for (NSString *k in sig)
        if ([s rangeOfString:k options:NSLiteralSearch].location != NSNotFound) return YES;
    return NO;
}

static NSString *grab(NSString *s, NSString *key){   // lay ~90 ky tu sau key cho dong tieu de
    NSRange r = [s rangeOfString:key options:NSLiteralSearch];
    if (r.location == NSNotFound) return @"";
    NSUInteger st = r.location + r.length;
    NSUInteger en = MIN(s.length, st + 90);
    return [[s substringWithRange:NSMakeRange(st, en - st)]
             stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static void cap(NSString *src, NSString *s){
    @try{
        if (gBytes > kCap || !looksLikeBody(s)) return;
        NSString *fn = grab(s, @"friendly_name");
        NSString *dc = grab(s, @"doc_id");
        NSString *entry = [NSString stringWithFormat:
            @"\n===== %@ | HOOK=%@ | %lu bytes | fn=%@ | doc=%@ =====\n%@\n",
            [NSDate date], src, (unsigned long)s.length, fn, dc, s];
        NSData *ed = [entry dataUsingEncoding:NSUTF8StringEncoding];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:gPath];
        if (fh){ [fh seekToEndOfFile]; [fh writeData:ed]; [fh closeFile]; }
        else   { [ed writeToFile:gPath atomically:YES]; }
        gBytes += ed.length;
    }@catch(__unused NSException *e){}
}

static void capData(NSString *src, NSData *d){
    if (d.length < 20 || d.length > 300000) return;
    @try{
        NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
        if (s.length) cap(src, s);
    }@catch(__unused NSException *e){}
}

// Trigger dump 1 lan tu bat ky hook nao fire post-load (class FB da day du).
// DUNG co BOOL set-truoc (KHONG dispatch_once): runtimeDump noi bo goi dataUsingEncoding:
// -> re-enter hook -> dispatch_once cung token = DEADLOCK. Set done=YES truoc khi dump
// de call lap vao bail ngay.
static void maybeDump(void){
    static BOOL done = NO;
    if (done) return;
    done = YES;
    @try{ runtimeDump(); }@catch(__unused NSException *e){}
}

%hook NSString
- (NSString *)stringByAddingPercentEncodingWithAllowedCharacters:(NSCharacterSet *)set {
    maybeDump();
    @try{ cap(@"PCT", self); }@catch(__unused NSException *e){}
    return %orig;
}
- (NSData *)dataUsingEncoding:(NSStringEncoding)enc {
    maybeDump();
    @try{ cap(@"STR2DATA", self); }@catch(__unused NSException *e){}
    return %orig;
}
%end

%hook NSMutableURLRequest
- (void)setHTTPBody:(NSData *)body {
    maybeDump();
    @try{ capData(@"HTTPBODY", body); }@catch(__unused NSException *e){}
    %orig;
}
%end

// ---------- RUNTIME DISCOVERY (read-only) ----------
// 3 chokepoint Foundation ko bat duoc body (FB rap trong C++/Tigon). Dump ObjC runtime
// luc chay (bo nho da giai ma) de tim DUNG class/method FB dung serialize/gui request
// -> tu do viet hook dung tang o ban sau. Ghi ra fb_int_classes.log.
// case-insensitive substring (tu viet, tranh strcasestr dinh -Werror tren vai SDK).
static int ci_contains(const char *hay, const char *needle){
    if(!hay||!needle) return 0;
    size_t nl=strlen(needle);
    for(const char *h=hay; *h; h++){
        size_t i=0;
        while(i<nl && h[i] && tolower((unsigned char)h[i])==tolower((unsigned char)needle[i])) i++;
        if(i==nl) return 1;
    }
    return 0;
}
// PURE C: fopen/fprintf/strstr - KHONG NSString/NSFileHandle -> tranh filehandle-nil,
// tranh reentrancy dataUsingEncoding:, nhanh (ko alloc ObjC/class) -> ko watchdog.
static void runtimeDump(void){
    @autoreleasepool {
        NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
        NSString *pp = [docs stringByAppendingPathComponent:@"fb_int_classes.log"];
        const char *path = [pp fileSystemRepresentation];
        if(!path) return;
        FILE *f = fopen(path, "w");
        if(!f) return;
        setvbuf(f, NULL, _IONBF, 0);   // UNBUFFERED: ghi thang dia ngay. FB hay bi kill
                                        // (background/jetsam) truoc fclose -> buffer mat sach.
        unsigned int total=0;
        Class *all = objc_copyClassList(&total);
        fprintf(f, "=== FBIntSniff runtime class dump ===\ntotal_classes=%u\n", total);
        const char *ckeys[] = {"Tigon","GraphQL","Networker","FBHTTP","FBRequest","Mutation",
                               "FBNetwork","Liger","FBGraph","RequestBody","Pando",0};
        const char *mkeys[] = {"body","http","serial","variable","param","encode",
                               "request","data","send","submit","start","doc",0};
        for(unsigned int i=0;i<total;i++){
            const char *cn = class_getName(all[i]);
            if(!cn) continue;
            int match=0;
            for(int k=0; ckeys[k]; k++){ if(strstr(cn, ckeys[k])){ match=1; break; } }
            if(!match) continue;
            unsigned int n=0;
            Method *m = class_copyMethodList(all[i], &n);
            fprintf(f, "\n@ %s  (%u methods)\n", cn, n);
            for(unsigned int j=0;j<n && m;j++){
                const char *sel = sel_getName(method_getName(m[j]));
                if(!sel) continue;
                for(int mk=0; mkeys[mk]; mk++){ if(ci_contains(sel, mkeys[mk])){ fprintf(f, "   - %s\n", sel); break; } }
            }
            if(m) free(m);
        }
        if(all) free(all);
        fclose(f);
    }
}

%ctor {
    @autoreleasepool {
        NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
        gPath = [docs stringByAppendingPathComponent:@"fb_int_capture.log"];
        NSString *mark = [NSString stringWithFormat:@"\n##### FBIntSniff loaded %@ pid=%d #####\n",
                          [NSDate date], getpid()];
        NSData *ed = [mark dataUsingEncoding:NSUTF8StringEncoding];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:gPath];
        if (fh){ [fh seekToEndOfFile]; [fh writeData:ed]; [fh closeFile]; }
        else   { [ed writeToFile:gPath atomically:YES]; }
        // runtimeDump() KHONG goi o %ctor (luc nay objc_copyClassList tra 0 - class FB
        // chua dang ky). Trigger tu lan dau hook dataUsingEncoding: fire (post-load).
    }
}

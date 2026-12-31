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
static void dumpClass(Class c, NSFileHandle *fh){
    unsigned int n=0;
    Method *m = class_copyMethodList(c, &n);
    NSMutableString *s = [NSMutableString stringWithFormat:@"\n@ %s  (%u methods)\n", class_getName(c), n];
    for(unsigned int i=0;i<n;i++){
        NSString *ss = [NSString stringWithUTF8String:sel_getName(method_getName(m[i]))];
        NSString *low = ss.lowercaseString;
        if([low containsString:@"body"]||[low containsString:@"http"]||[low containsString:@"serial"]||
           [low containsString:@"variable"]||[low containsString:@"param"]||[low containsString:@"encode"]||
           [low containsString:@"request"]||[low containsString:@"data"]||[low containsString:@"send"]||
           [low containsString:@"submit"]||[low containsString:@"start"]||[low containsString:@"doc"])
            [s appendFormat:@"   - %@\n", ss];
    }
    if(m) free(m);
    @try{ [fh writeData:[s dataUsingEncoding:NSUTF8StringEncoding]]; }@catch(__unused NSException *e){}
}
static void runtimeDump(void){
    @autoreleasepool {
        NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
        NSString *p = [docs stringByAppendingPathComponent:@"fb_int_classes.log"];
        [@"=== FBIntSniff runtime class dump ===\n" writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:nil];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:p];
        if(!fh) return;
        [fh seekToEndOfFile];
        unsigned int total=0;
        Class *all = objc_copyClassList(&total);
        [fh writeData:[[NSString stringWithFormat:@"total_classes=%u\n", total] dataUsingEncoding:NSUTF8StringEncoding]];
        NSArray *keys = @[@"Tigon",@"GraphQL",@"Networker",@"FBHTTP",@"FBRequest",@"Mutation",
                          @"FBNetwork",@"Liger",@"FBGraph",@"RequestBody",@"MutationRequest",@"Pando"];
        for(unsigned int i=0;i<total;i++){
            const char *cn = class_getName(all[i]);
            if(!cn) continue;
            NSString *n = [NSString stringWithUTF8String:cn];
            if(!n) continue;
            for(NSString *k in keys){ if([n rangeOfString:k].location!=NSNotFound){ dumpClass(all[i], fh); break; } }
        }
        if(all) free(all);
        [fh closeFile];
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

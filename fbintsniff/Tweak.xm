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

%hook NSString
- (NSString *)stringByAddingPercentEncodingWithAllowedCharacters:(NSCharacterSet *)set {
    @try{ cap(@"PCT", self); }@catch(__unused NSException *e){}
    return %orig;
}
- (NSData *)dataUsingEncoding:(NSStringEncoding)enc {
    @try{ cap(@"STR2DATA", self); }@catch(__unused NSException *e){}
    return %orig;
}
%end

%hook NSMutableURLRequest
- (void)setHTTPBody:(NSData *)body {
    @try{ capData(@"HTTPBODY", body); }@catch(__unused NSException *e){}
    %orig;
}
%end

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
    }
}

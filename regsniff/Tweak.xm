// FBRegSniff - inject vao com.facebook.Facebook.
// MUC DICH: xem API reg account cua FB GUI/NHAN nhung gi. Hook tang Foundation
// (NSJSONSerialization) -> doc param reg o dang JSON TRUOC khi vao Tigon/QUIC +
// m* hoa, bypass cert-pinning, KHONG dung code RASP cua FB (an toan, da proven
// o dot capture reshare). Chi LOG (read-only), khong sua request.
// Ket qua ghi vao <FB container>/Documents/fb_reg_capture.log -> doc qua SSH.
//
// MO RONG (hook sau hon): hook Apple App Attest (DCAppAttestService trong
// DeviceCheck.framework - class HE THONG, RASP-safe) de xem nguon goc `aac`:
// May roothide chay App Attest duoc khong, clientDataHash (challenge) va
// assertion/attestation bytes la gi. Ghi rieng ra fb_attest_capture.log.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

static NSString *gLogPath;       // reg JSON log
static NSString *gAttestPath;    // attest/crypto log
static NSString *gApiPath;       // API tuong tac (like/react/cmt/share/story/group) log
static long gBytes = 0;
static long gApiBytes = 0;
static const long kCap = 4L*1024*1024;   // tran 4MB thi ngung ghi

// ---------- REG JSON (NSJSONSerialization) ----------
// FIX overhead (cross-review HIGH): scan RAW BYTE (case-fold ASCII) TRUOC khi alloc NSString.
// Ban cu alloc NSString + lowercaseString (2 ban copy toi 300KB) tren MOI JSON op -> memory
// pressure tren 6s 2GB -> splash->home (cung lop loi voi hook Foundation da go o FBIntSniff).
// Gio chi alloc khi da match keyword (hiem). Keyword von lowercase; byteCI fold haystack.
static BOOL byteCI(const unsigned char *h, NSUInteger hlen, const char *n){
    size_t nlen = strlen(n);
    if (!nlen || hlen < nlen) return NO;
    NSUInteger last = hlen - nlen;
    for (NSUInteger i = 0; i <= last; i++){
        size_t j = 0;
        for (; j < nlen; j++){
            unsigned char c = h[i+j];
            if (c >= 'A' && c <= 'Z') c += 32;
            if (c != (unsigned char)n[j]) break;
        }
        if (j == nlen) return YES;
    }
    return NO;
}
static BOOL anyKW(NSData *data, NSArray<NSString*> *kw){
    const unsigned char *b = (const unsigned char *)data.bytes;
    NSUInteger len = data.length;
    for (NSString *k in kw) if (byteCI(b, len, k.UTF8String)) return YES;
    return NO;
}
static NSArray *regKW(void){
    static NSArray *kw;
    if (!kw) kw = @[@"firstname", @"lastname", @"reg_instance", @"birthday",
                    @"encrypted_msisdn", @"advertiser_id", @"family_device_id",
                    @"machine_id", @"registration", @"registeraccount",
                    @"create_account", @"contactpoint", @"did_use_age", @"cliff",
                    @"new_user_id", @"session_key", @"oauth_token", @"access_token",
                    @"confirmation_code", @"sso_", @"attribution", @"aac",
                    @"cloud_trust", @"attest", @"client_registration"];
    return kw;
}

static void regLog(NSString *tag, NSData *data){
    @try{
        if (gBytes > kCap || data.length == 0 || data.length > 300000) return;
        if (!anyKW(data, regKW())) return;              // BYTE scan TRUOC, chua alloc NSString
        NSString *s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!s.length) return;
        NSString *entry = [NSString stringWithFormat:@"\n===== %@ | %@ | %lu bytes =====\n%@\n",
                           [NSDate date], tag, (unsigned long)data.length, s];
        NSData *ed = [entry dataUsingEncoding:NSUTF8StringEncoding];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:gLogPath];
        if (fh){ [fh seekToEndOfFile]; [fh writeData:ed]; [fh closeFile]; }
        else   { [ed writeToFile:gLogPath atomically:YES]; }
        gBytes += ed.length;
    }@catch(__unused NSException *e){}
}

// ---------- API TUONG TAC (like/react/cmt/follow/share/story/group) ----------
// Loc rieng cac GraphQL mutation/variables tuong tac (nho, RASP-safe cung tang JSON).
// Telemetry/pigeon thuong >6KB -> loai bang size; chi giu payload tuong tac nho.
static NSArray *apiKW(void){
    static NSArray *kw;
    if (!kw) kw = @[@"feedback_id", @"feedback_reaction", @"reaction_type", @"ufi",
                    @"comment_create", @"commentcreate", @"add_comment", @"inline_comment",
                    @"subscribe", @"follow_mutation", @"reshare", @"share_mutation",
                    @"sharesheet", @"storyviewer", @"story_bucket", @"bucket_id",
                    @"group_join", @"groupjoin", @"join_group", @"membership",
                    @"og_action", @"doc_id", @"friendly_name"];
    return kw;
}
static void apiLog(NSData *data){
    @try{
        if (gApiBytes > kCap || data.length < 40 || data.length > 6000) return;   // bo telemetry to
        if (!anyKW(data, apiKW())) return;              // BYTE scan TRUOC, chua alloc NSString
        NSString *s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!s.length) return;
        NSString *entry = [NSString stringWithFormat:@"\n===== %@ | %lu bytes =====\n%@\n",
                           [NSDate date], (unsigned long)data.length, s];
        NSData *ed = [entry dataUsingEncoding:NSUTF8StringEncoding];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:gApiPath];
        if (fh){ [fh seekToEndOfFile]; [fh writeData:ed]; [fh closeFile]; }
        else   { [ed writeToFile:gApiPath atomically:YES]; }
        gApiBytes += ed.length;
    }@catch(__unused NSException *e){}
}

%hook NSJSONSerialization
+ (NSData *)dataWithJSONObject:(id)obj options:(NSJSONWritingOptions)opt error:(NSError **)err {
    NSData *d = %orig;
    regLog(@"REQ", d);
    apiLog(d);
    return d;
}
+ (id)JSONObjectWithData:(NSData *)data options:(NSJSONReadingOptions)opt error:(NSError **)err {
    id o = %orig;
    regLog(@"RESP", data);
    return o;
}
%end

// ---------- APP ATTEST (DeviceCheck.framework) ----------
static NSString *hexHead(NSData *d, NSUInteger max){
    if (!d) return @"(nil)";
    NSUInteger n = MIN(d.length, max);
    const unsigned char *b = (const unsigned char *)d.bytes;
    NSMutableString *s = [NSMutableString stringWithCapacity:n*2];
    for (NSUInteger i=0;i<n;i++) [s appendFormat:@"%02x", b[i]];
    if (d.length > max) [s appendString:@"..."];
    return s;
}

static NSString *gDocs;
static int gAsrN = 0;
static void dumpBin(NSData *d, NSString *name){
    @try{ if (d.length) [d writeToFile:[gDocs stringByAppendingPathComponent:name] atomically:YES]; }
    @catch(__unused NSException *e){}
}

static void attestLog(NSString *fmt, ...){
    @try{
        va_list ap; va_start(ap, fmt);
        NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
        va_end(ap);
        NSString *entry = [NSString stringWithFormat:@"\n[%@] %@\n", [NSDate date], msg];
        NSData *ed = [entry dataUsingEncoding:NSUTF8StringEncoding];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:gAttestPath];
        if (fh){ [fh seekToEndOfFile]; [fh writeData:ed]; [fh closeFile]; }
        else   { [ed writeToFile:gAttestPath atomically:YES]; }
    }@catch(__unused NSException *e){}
}

@interface DCAppAttestService : NSObject
+ (DCAppAttestService *)sharedService;
- (BOOL)isSupported;
- (void)generateKeyWithCompletionHandler:(void(^)(NSString *keyId, NSError *error))h;
- (void)attestKey:(NSString *)keyId clientDataHash:(NSData *)hash completionHandler:(void(^)(NSData *attestation, NSError *error))h;
- (void)generateAssertion:(NSString *)keyId clientDataHash:(NSData *)hash completionHandler:(void(^)(NSData *assertion, NSError *error))h;
@end

%hook DCAppAttestService
- (BOOL)isSupported {
    BOOL r = %orig;
    attestLog(@"isSupported -> %@", r ? @"YES" : @"NO");
    return r;
}
- (void)generateKeyWithCompletionHandler:(void(^)(NSString *, NSError *))h {
    attestLog(@"generateKey CALLED");
    %orig(^(NSString *keyId, NSError *err){
        attestLog(@"generateKey DONE keyId=%@ err=%@", keyId, err);
        if (h) h(keyId, err);
    });
}
- (void)attestKey:(NSString *)keyId clientDataHash:(NSData *)hash completionHandler:(void(^)(NSData *, NSError *))h {
    attestLog(@"attestKey CALL keyId=%@ clientDataHash=%@ (len=%lu)",
              keyId, hexHead(hash, 32), (unsigned long)hash.length);
    %orig(keyId, hash, ^(NSData *att, NSError *err){
        attestLog(@"attestKey DONE attestation len=%lu head=%@ err=%@",
                  (unsigned long)att.length, hexHead(att, 48), err);
        dumpBin(att, @"attest_object.bin");
        if (h) h(att, err);
    });
}
- (void)generateAssertion:(NSString *)keyId clientDataHash:(NSData *)hash completionHandler:(void(^)(NSData *, NSError *))h {
    attestLog(@"generateAssertion CALL keyId=%@ clientDataHash=%@ (len=%lu)",
              keyId, hexHead(hash, 32), (unsigned long)hash.length);
    NSData *ch = hash;
    %orig(keyId, hash, ^(NSData *asr, NSError *err){
        attestLog(@"generateAssertion DONE assertion len=%lu head=%@ err=%@",
                  (unsigned long)asr.length, hexHead(asr, 48), err);
        dumpBin(asr, [NSString stringWithFormat:@"assertion_%d.bin", gAsrN]);
        dumpBin(ch,  [NSString stringWithFormat:@"assertion_%d_clienthash.bin", gAsrN]);
        gAsrN++;
        if (h) h(asr, err);
    });
}
%end

%ctor {
    @autoreleasepool {
        NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
        gDocs       = docs;
        gLogPath    = [docs stringByAppendingPathComponent:@"fb_reg_capture.log"];
        gAttestPath = [docs stringByAppendingPathComponent:@"fb_attest_capture.log"];
        gApiPath    = [docs stringByAppendingPathComponent:@"fb_api_capture.log"];
        attestLog(@"=== FBRegSniff attest hook loaded; DCAppAttestService class=%@ ===",
                  objc_getClass("DCAppAttestService") ? @"FOUND" : @"nil");
    }
}

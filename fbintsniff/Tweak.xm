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
#include <time.h>

static NSString *gPath;
static long gBytes = 0;
static const long kCap = 8L*1024*1024;   // tran 8MB thi ngung ghi
static void runtimeDump(void);           // forward-ref: trigger tu hook post-load
static void enumNames(void);             // enumerate ten class tren MAIN thread (an toan)
static NSString *gListPath;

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
    @try{ runtimeDump(); }@catch(__unused NSException *e){}   // objc_getClass probe (hook-thread safe)
    // objc_copyClassList CRASH tu hook thread -> dispatch sang MAIN (on dinh runtime).
    dispatch_async(dispatch_get_main_queue(), ^{ @try{ enumNames(); }@catch(__unused NSException *e){} });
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

// ---------- GRAPHQL CAPTURE (tang DUNG: truoc Tigon C++ serialize) ----------
// Class probe tim ra: FBGraphQLRequest co setFriendlyName:/query/queryID;
// FBGraphQLQuery co queryName/parameters (= variables). Day la noi body tuong tac
// con la NSDictionary cleartext TRUOC khi Tigon form-encode. Chi doc method object-
// return (ABI an toan), KHONG dung scalar init (tranh sai type). Ghi fb_gql_capture.log.
@interface FBGraphQLQuery : NSObject
- (id)parameters;
- (id)queryName;
@end
@interface FBGraphQLRequest : NSObject
- (id)query;
@end

static NSString *gGqlPath;
static NSString *gGqlAllPath;
static int gAllN = 0;
static void logAll(NSString *fn, NSString *qname){   // moi friendlyName (capped) de xac nhan hook fire + catalog
    if(gAllN >= 400) return;
    @try{
        const char *path=[gGqlAllPath fileSystemRepresentation];
        if(!path) return;
        FILE *f=fopen(path,"a"); if(!f) return;
        setvbuf(f,NULL,_IONBF,0);
        fprintf(f,"%s | %s\n", fn?[fn UTF8String]:"", qname?[qname UTF8String]:"");
        fclose(f);
        gAllN++;
    }@catch(__unused NSException *e){}
}
static BOOL isInteraction(NSString *low){
    if(!low.length) return NO;
    static NSArray *kw;
    if(!kw) kw=@[@"reaction",@"feedback",@"comment",@"ufi",@"subscribe",@"follow",
                 @"reshare",@"share",@"group",@"join",@"like",@"poke",@"sticker",@"react",@"member"];
    for(NSString *k in kw) if([low rangeOfString:k].location!=NSNotFound) return YES;
    return NO;
}
static void logGQL(NSString *fn, NSString *qname, NSString *params){
    @try{
        const char *path=[gGqlPath fileSystemRepresentation];
        if(!path) return;
        FILE *f=fopen(path,"a"); if(!f) return;
        setvbuf(f,NULL,_IONBF,0);
        fprintf(f,"\n===== %ld | fn=%s | query=%s =====\n%s\n",
            (long)time(NULL), fn?[fn UTF8String]:"", qname?[qname UTF8String]:"",
            params?[params UTF8String]:"(nil)");
        fclose(f);
    }@catch(__unused NSException *e){}
}

%hook FBGraphQLRequest
- (void)setFriendlyName:(id)fn {
    %orig;
    @try{
        NSString *fns = [fn description];
        id q = [self query];
        NSString *qname = q ? [[q queryName] description] : nil;
        logAll(fns, qname);
        if(isInteraction([fns lowercaseString]) || isInteraction([qname lowercaseString])){
            id params = q ? [q parameters] : nil;
            logGQL(fns, qname, [params description]);
        }
    }@catch(__unused NSException *e){}
}
%end

// FBNetworkerRequest = tang HTTP hot-path THAT (113 method; setName: da fire -> xac nhan).
// setName: fire QUA SOM (callPath/loggingProperties chua set -> entry rong). Diem bat DUNG
// la httpRequestDidStart: (fire luc request rap xong, sap gui): luc nay callPath +
// loggingProperties (chua request_friendly_name) + purpose + bodyProvider da day du.
// Bat MOI request di ra (feed-load passive cung fire -> chung minh pipeline KHONG can tap).
@interface FBNetworkerRequest : NSObject
- (id)callPath;
- (id)name;
- (id)logName;
- (id)purpose;
- (id)loggingProperties;
- (id)analyticsTags;
- (id)bodyProvider;
- (id)networkRequest;
- (id)request;
@end

static NSString *gNetPath;
static int gNetN = 0;
static void logNet(FBNetworkerRequest *r){   // moi request di ra (capped) -> fb_net_start.log
    if(gNetN >= 800) return;
    @try{
        const char *path=[gNetPath fileSystemRepresentation];
        if(!path) return;
        NSString *cp   = [[r callPath] description];
        NSString *nm   = [[r name] description];
        NSString *ln   = [[r logName] description];
        NSString *pp   = [[r purpose] description];
        NSString *lp   = [[r loggingProperties] description];   // chua request_friendly_name
        const char *bp = [r bodyProvider] ? object_getClassName([r bodyProvider]) : "nil";
        FILE *f=fopen(path,"a"); if(!f) return;
        setvbuf(f,NULL,_IONBF,0);
        fprintf(f,"\n----- %ld -----\n path=%s\n name=%s  log=%s  purpose=%s\n bodyProvider=%s\n logProps=%s\n",
            (long)time(NULL), cp?[cp UTF8String]:"", nm?[nm UTF8String]:"", ln?[ln UTF8String]:"",
            pp?[pp UTF8String]:"", bp, lp?[lp UTF8String]:"");
        fclose(f);
        gNetN++;
    }@catch(__unused NSException *e){}
}

%hook FBNetworkerRequest
- (void)setName:(id)nm {
    %orig;
    @try{
        NSString *nms=[nm description];
        NSString *cp=[[self callPath] description];
        logAll(nms, cp ?: @"(networker)");
    }@catch(__unused NSException *e){}
}
- (void)httpRequestDidStart:(id)req {
    @try{ logNet(self); }@catch(__unused NSException *e){}
    %orig;
}
%end

// enumerate TEN class tren MAIN thread (objc_copyClassList an toan o main, crash o hook thread).
// CHI ten (ko class_copyMethodList -> tranh crash realize class la). -> fb_int_classlist.log
static void enumNames(void){
    @autoreleasepool {
        const char *path=[gListPath fileSystemRepresentation];
        if(!path) return;
        FILE *f=fopen(path,"w"); if(!f) return;
        setvbuf(f,NULL,_IONBF,0);
        unsigned int total=0;
        Class *all=objc_copyClassList(&total);
        fprintf(f,"total=%u\n",total);
        const char *keys[]={"GraphQL","Mutation","Tigon","Relay","Networker","Liger","Pando",0};
        for(unsigned int i=0;i<total;i++){
            const char *cn=class_getName(all[i]);
            if(!cn) continue;
            for(int k=0;keys[k];k++){ if(strstr(cn,keys[k])){ fprintf(f,"%s\n",cn); break; } }
        }
        if(all) free(all);
        fprintf(f,"=== done ===\n");
        fclose(f);
    }
}

// ---------- RUNTIME DISCOVERY (read-only) ----------
// 3 chokepoint Foundation ko bat duoc body (FB rap trong C++/Tigon). Dump ObjC runtime
// luc chay (bo nho da giai ma) de tim DUNG class/method FB dung serialize/gui request
// -> tu do viet hook dung tang o ban sau. Ghi ra fb_int_classes.log.
// PURE C: fopen/fprintf/objc_getClass - KHONG NSString/NSFileHandle -> tranh filehandle-nil,
// tranh reentrancy dataUsingEncoding:, nhanh (ko alloc ObjC/class) -> ko watchdog.
static void runtimeDump(void){
    @autoreleasepool {
        NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
        NSString *pp = [docs stringByAppendingPathComponent:@"fb_int_classes.log"];
        const char *path = [pp fileSystemRepresentation];
        if(!path) return;
        FILE *f = fopen(path, "w");
        if(!f) return;
        setvbuf(f, NULL, _IONBF, 0);   // UNBUFFERED: ghi thang dia ngay (FB hay bi kill background).
        fprintf(f, "=== FBIntSniff class probe ===\n");  // marker ngay: chung minh write OK
        // KHONG objc_copyClassList (treo khi goi tu hook thread luc FB active). Dung
        // objc_getClass() probe tung ten (lookup hash, an toan moi thread).
        const char *cands[] = {
            "FBRequest","FBAPIRequest","FBGraphQLRequest","FBGraphQLQuery","FBGraphQLMutation",
            "FBGraphQLBatchRequest","FBGraphQLNetworkRequest","FBGraphQLRequestConfig","FBRequestConfig",
            "FBHTTPRequest","FBHTTPRequestResponse","FBNetworker","FBNetworkerRequest","FBRequester",
            "FBTigonService","FBTigonServiceHolder","FBTigonServiceWrapper","FBTigonServiceLayer",
            "TigonService","FBTigonRequest","FBGraphQLService","FBGraphQLServiceFactory",
            "FBGraphQLRunner","FBGraphServiceController","FBGraphQLConsistencyRequest",
            "FBMutationRequest","FBDataStoreMutation","FBGraphQLCancellableToken","FBTigonFlowObserver",
            "FBGraphQLBatchMutation","FBUFIReactionMutation","FBFeedbackReactionMutation",
            "FBCommentCreateMutation","FBSubscribeMutation","FBGraphObjectMutationRequest",
            "FBLigerHTTPClient","FBLigerRequest","FBHTTPRequestSender","FBHTTPFlowControl",0};
        for(int c=0; cands[c]; c++){
            Class cls = objc_getClass(cands[c]);
            if(!cls) continue;
            unsigned int n=0;
            Method *m = class_copyMethodList(cls, &n);
            fprintf(f, "\n@ %s  (%u methods)\n", cands[c], n);
            for(unsigned int j=0;j<n && m;j++){
                const char *sel = sel_getName(method_getName(m[j]));
                if(sel) fprintf(f, "   - %s\n", sel);
            }
            if(m) free(m);
        }
        fprintf(f, "\n=== done ===\n");
        fclose(f);
    }
}

%ctor {
    @autoreleasepool {
        NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
        gPath = [docs stringByAppendingPathComponent:@"fb_int_capture.log"];
        gGqlPath = [docs stringByAppendingPathComponent:@"fb_gql_capture.log"];
        gGqlAllPath = [docs stringByAppendingPathComponent:@"fb_gql_all.log"];
        gListPath = [docs stringByAppendingPathComponent:@"fb_int_classlist.log"];
        gNetPath = [docs stringByAppendingPathComponent:@"fb_net_start.log"];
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

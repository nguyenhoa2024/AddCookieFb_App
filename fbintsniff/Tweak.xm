// FBIntSniff - inject com.facebook.Facebook (TWEAK RIENG, tach FBRegSniff/FBFarmKit). LOG-ONLY.
// MUC DICH: soi API tuong tac THAT (like/react/comment/follow/share/group-join).
//
// BAI HOC v1-v12: hook tang Foundation (NSString dataUsingEncoding/percent-encode,
// NSMutableURLRequest setHTTPBody) = bat duoc 0 (body rap trong C++/Tigon, KHONG qua
// Foundation) + CHAY HANG NGHIN LAN/GIAY luc launch -> lam cham -> iOS suspend FB ve home
// (A/B xac nhan: go tweak thi FB chay binh thuong toi man login). => BO HAN tang Foundation.
//
// BAN NHE (chuan): CHI hook dung hot-path, fire THUA (per-request, ko per-string) -> ~0 overhead:
//   [1] FBNetworkerRequest -httpRequestDidStart:  (request rap xong, sap gui) -> callPath +
//       loggingProperties (chua request_friendly_name) + purpose          -> fb_net_start.log
//   [2] FBGraphQLQuery -parameters  (luc serialize query) -> variables THAT (dung %orig,
//       KHONG goi lai [self parameters] -> tranh de quy)                   -> fb_gql_*.log
// Class-probe (objc_getClass, hook-thread safe, unbuffered) chay 1 lan tu hook dau.
// Log o <FB container>/Documents/, doc qua SSH. Chi doc, khong sua request.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

static NSString *gNetPath, *gGqlPath, *gAllPath, *gCapPath;
static int gNetN = 0, gAllN = 0;
static void runtimeDump(void);

@interface FBNetworkerRequest : NSObject
- (id)callPath;
- (id)purpose;
- (id)logName;
- (id)loggingProperties;
@end
@interface FBGraphQLQuery : NSObject
- (id)queryName;
@end

static void ensureDump(void){                 // probe class 1 lan, tu hook dau tien fire
    static BOOL done = NO;
    if(done) return; done = YES;
    @try{ runtimeDump(); }@catch(__unused NSException *e){}
}

static BOOL isInteraction(NSString *low){
    if(!low.length) return NO;
    static NSArray *kw;
    if(!kw) kw=@[@"reaction",@"feedback",@"comment",@"ufi",@"subscribe",@"follow",@"reshare",
                 @"share",@"group",@"join",@"like",@"poke",@"sticker",@"react",@"member"];
    for(NSString *k in kw) if([low rangeOfString:k].location!=NSNotFound) return YES;
    return NO;
}

// ghi 1 dong pure-C unbuffered (FB hay bi kill nen -> ghi thang dia)
static void appendC(NSString *path, const char *text){
    @try{
        const char *p=[path fileSystemRepresentation]; if(!p||!text) return;
        FILE *f=fopen(p,"a"); if(!f) return; setvbuf(f,NULL,_IONBF,0);
        fputs(text,f); fclose(f);
    }@catch(__unused NSException *e){}
}

static void logNet(FBNetworkerRequest *r){     // moi request di ra (capped)
    if(gNetN >= 1500) return; gNetN++;
    @try{
        NSString *cp=[[r callPath] description], *pp=[[r purpose] description];
        NSString *ln=[[r logName] description], *lp=[[r loggingProperties] description];
        NSString *s=[NSString stringWithFormat:@"\n-- %ld --\n path=%@ purpose=%@ log=%@\n props=%@\n",
            (long)time(NULL), cp?:@"", pp?:@"", ln?:@"", lp?:@""];
        appendC(gNetPath, [s UTF8String]);
    }@catch(__unused NSException *e){}
}

%hook FBNetworkerRequest
- (void)httpRequestDidStart:(id)req {
    @try{ ensureDump(); logNet(self); }@catch(__unused NSException *e){}
    %orig;
}
%end

%hook FBGraphQLQuery
- (id)parameters {
    id p = %orig;                              // = variables (dung ket qua %orig, KHONG goi lai)
    @try{
        ensureDump();
        NSString *qn=[[self queryName] description];
        if(gAllN < 500){ gAllN++;              // catalog moi query name (chung minh fire)
            appendC(gAllPath, [[NSString stringWithFormat:@"%@\n", qn?:@"(nil)"] UTF8String]); }
        if(isInteraction([qn lowercaseString])){   // interaction -> dump full variables
            NSString *s=[NSString stringWithFormat:@"\n===== %ld | query=%@ =====\n%@\n",
                (long)time(NULL), qn?:@"", [p description]?:@"(nil)"];
            appendC(gGqlPath, [s UTF8String]);
        }
    }@catch(__unused NSException *e){}
    return p;
}
%end

// ---------- RUNTIME CLASS PROBE (read-only, 1 lan, pure-C unbuffered) ----------
// objc_getClass() probe tung ten (lookup hash, an toan moi thread; objc_copyClassList treo
// khi goi tu hook thread). Dump method list cua class ton tai -> tim dung hook target.
static void runtimeDump(void){
    @autoreleasepool {
        const char *path = [gCapPath fileSystemRepresentation];
        if(!path) return;
        FILE *f = fopen(path, "w"); if(!f) return;
        setvbuf(f, NULL, _IONBF, 0);
        fprintf(f, "=== FBIntSniff class probe ===\n");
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
        gNetPath = [docs stringByAppendingPathComponent:@"fb_net_start.log"];
        gGqlPath = [docs stringByAppendingPathComponent:@"fb_gql_capture.log"];
        gAllPath = [docs stringByAppendingPathComponent:@"fb_gql_all.log"];
        gCapPath = [docs stringByAppendingPathComponent:@"fb_int_classes.log"];
        NSString *mark = [NSString stringWithFormat:@"\n##### FBIntSniff(light) loaded %@ pid=%d #####\n",
                          [NSDate date], getpid()];
        appendC([docs stringByAppendingPathComponent:@"fb_int_capture.log"], [mark UTF8String]);
    }
}

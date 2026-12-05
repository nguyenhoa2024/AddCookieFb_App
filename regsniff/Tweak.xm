// FBRegSniff - inject vao com.facebook.Facebook.
// MUC DICH: xem API reg account cua FB GUI/NHAN nhung gi. Hook tang Foundation
// (NSJSONSerialization) -> doc param reg o dang JSON TRUOC khi vao Tigon/QUIC +
// m* hoa, bypass cert-pinning, KHONG dung code RASP cua FB (an toan, da proven
// o dot capture reshare). Chi LOG (read-only), khong sua request.
// Ket qua ghi vao <FB container>/Documents/fb_reg_capture.log -> doc qua SSH.
#import <Foundation/Foundation.h>

static NSString *gLogPath;
static long gBytes = 0;
static const long kCap = 4L*1024*1024;   // tran 4MB thi ngung ghi

// Keyword nhan biet request/response LIEN QUAN REG (so khop lowercase).
static BOOL regRelevant(NSString *low){
    static NSArray *kw;
    if (!kw) kw = @[@"firstname", @"lastname", @"reg_instance", @"birthday",
                    @"encrypted_msisdn", @"advertiser_id", @"family_device_id",
                    @"machine_id", @"registration", @"registeraccount",
                    @"create_account", @"contactpoint", @"did_use_age", @"cliff",
                    @"new_user_id", @"session_key", @"oauth_token", @"access_token",
                    @"confirmation_code", @"sso_", @"attribution"];
    for (NSString *k in kw) if ([low rangeOfString:k].location != NSNotFound) return YES;
    return NO;
}

static void regLog(NSString *tag, NSData *data){
    @try{
        if (gBytes > kCap || data.length == 0 || data.length > 300000) return;
        NSString *s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!s.length) return;
        if (!regRelevant(s.lowercaseString)) return;
        NSString *entry = [NSString stringWithFormat:@"\n===== %@ | %@ | %lu bytes =====\n%@\n",
                           [NSDate date], tag, (unsigned long)data.length, s];
        NSData *ed = [entry dataUsingEncoding:NSUTF8StringEncoding];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:gLogPath];
        if (fh){ [fh seekToEndOfFile]; [fh writeData:ed]; [fh closeFile]; }
        else   { [ed writeToFile:gLogPath atomically:YES]; }
        gBytes += ed.length;
    }@catch(__unused NSException *e){}
}

%hook NSJSONSerialization
+ (NSData *)dataWithJSONObject:(id)obj options:(NSJSONWritingOptions)opt error:(NSError **)err {
    NSData *d = %orig;
    regLog(@"REQ", d);
    return d;
}
+ (id)JSONObjectWithData:(NSData *)data options:(NSJSONReadingOptions)opt error:(NSError **)err {
    id o = %orig;
    regLog(@"RESP", data);
    return o;
}
%end

%ctor {
    @autoreleasepool {
        NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
        gLogPath = [docs stringByAppendingPathComponent:@"fb_reg_capture.log"];
    }
}

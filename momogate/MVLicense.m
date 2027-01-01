#import "MVLicense.h"
#import <UIKit/UIKit.h>
#import <time.h>

#ifndef MV_APP_KEY
#define MV_APP_KEY soul
#endif
#define MV_LIC_STR_(x) #x
#define MV_LIC_STR(x) MV_LIC_STR_(x)

static NSString *const kMVLicCardKey = @"com.moyao.license.card";
static NSString *const kMVLicTokenKey = @"com.moyao.license.token";
static NSString *const kMVLicExpiresKey = @"com.moyao.license.expires";
static NSString *const kMVLicPlanKey = @"com.moyao.license.plan";
static NSString *const kMVLicCheckedKey = @"com.moyao.license.checked";
static NSString *const kMVLicDevIdKey = @"com.moyao.license.devid";
static NSString *const kMVLicBaseKey = @"com.moyao.license.base";
static NSString *const kMVLicSupport = @"QQ：909211005";

static NSString *MVLicBundle(void) {
    return [NSString stringWithUTF8String:MV_LIC_STR(MV_APP_KEY)];
}

static NSString *MVLicBase(void) {
    NSString *b = [NSUserDefaults.standardUserDefaults stringForKey:kMVLicBaseKey];
    if (b.length == 0) b = @"https://aimi888.cc";
    while ([b hasSuffix:@"/"]) b = [b substringToIndex:b.length - 1];
    return b;
}

static NSString *MVLicDeviceID(void) {
    NSString *u = [UIDevice currentDevice].identifierForVendor.UUIDString;
    if (u.length == 0) {
        NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
        u = [d stringForKey:kMVLicDevIdKey];
        if (u.length == 0) {
            u = NSUUID.UUID.UUIDString;
            [d setObject:u forKey:kMVLicDevIdKey];
            [d synchronize];
        }
    }
    return u ?: @"unknown-device";
}

static NSString *MVLicDeviceName(void) {
    NSString *n = [UIDevice currentDevice].name;
    return n.length ? n : @"iPhone";
}

static NSString *MVLicFormatDate(long long ts) {
    if (ts <= 0) return @"永久";
    static NSDateFormatter *fmt; static dispatch_once_t once;
    dispatch_once(&once, ^{
        fmt = [[NSDateFormatter alloc] init];
        fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        fmt.dateFormat = @"yyyy-MM-dd";
    });
    return [fmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)ts]];
}

static NSDictionary *MVLicPost(NSString *path, NSDictionary *body, NSError **outErr) {
    NSURL *url = [NSURL URLWithString:[MVLicBase() stringByAppendingString:path]];
    if (!url) {
        if (outErr) *outErr = [NSError errorWithDomain:@"MVLicense" code:-2 userInfo:@{NSLocalizedDescriptionKey: @"地址无效"}];
        return nil;
    }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:12.0];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [req setValue:@"SanJianKeVoice/1.0" forHTTPHeaderField:@"User-Agent"];
    NSError *jerr = nil;
    NSData *jd = [NSJSONSerialization dataWithJSONObject:body options:0 error:&jerr];
    if (!jd) { if (outErr) *outErr = jerr; return nil; }
    req.HTTPBody = jd;
    __block NSData *res = nil; __block NSError *err = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *e) {
        res = data; err = e; dispatch_semaphore_signal(sem);
    }];
    [task resume];
    long timedOut = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15.0 * NSEC_PER_SEC)));
    if (timedOut != 0) {
        [task cancel];
        if (outErr) *outErr = [NSError errorWithDomain:@"MVLicense" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"请求超时"}];
        return nil;
    }
    if (err) { if (outErr) *outErr = err; return nil; }
    if (!res.length) {
        if (outErr) *outErr = [NSError errorWithDomain:@"MVLicense" code:-3 userInfo:@{NSLocalizedDescriptionKey: @"服务器无响应"}];
        return nil;
    }
    id obj = [NSJSONSerialization JSONObjectWithData:res options:0 error:&jerr];
    if (![obj isKindOfClass:[NSDictionary class]]) {
        if (outErr) *outErr = [NSError errorWithDomain:@"MVLicense" code:-4 userInfo:@{NSLocalizedDescriptionKey: @"服务器返回异常"}];
        return nil;
    }
    return (NSDictionary *)obj;
}

static __weak UIWindow *gMVLicHostWindow = nil;

static UIViewController *MVLicTopVC(void) {
    UIWindow *win = gMVLicHostWindow;
    if (!win) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (scene.activationState != UISceneActivationStateForegroundActive) continue;
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) { if (w.isKeyWindow) { win = w; break; } }
        if (win) break;
    }
    }
    if (!win) win = UIApplication.sharedApplication.windows.firstObject;
    UIViewController *vc = win.rootViewController;
    while (vc) {
        if (vc.presentedViewController) vc = vc.presentedViewController;
        else if ([vc isKindOfClass:[UINavigationController class]] && ((UINavigationController *)vc).visibleViewController) vc = ((UINavigationController *)vc).visibleViewController;
        else if ([vc isKindOfClass:[UITabBarController class]] && ((UITabBarController *)vc).selectedViewController) vc = ((UITabBarController *)vc).selectedViewController;
        else {
            UIViewController *child = nil;
            for (UIViewController *c in vc.childViewControllers.reverseObjectEnumerator) { if (c.view.window) { child = c; break; } }
            if (child) vc = child; else break;
        }
    }
    return vc;
}

@interface MVLicense ()
@property (nonatomic, copy) NSString *card;
@property (nonatomic, copy) NSString *token;
@property (nonatomic, assign) long long expiresAt; // 0 = 永久
@property (nonatomic, copy) NSString *planLabel;
@property (nonatomic, assign) long long checkedAt;
+ (void)presentNotice:(NSString *)title message:(NSString *)message attempt:(int)attempt;
- (void)presentActivationAlertWithMessage:(NSString *)message prefill:(NSString *)prefill attempt:(int)attempt;
@end

@implementation MVLicense

+ (instancetype)shared {
    static MVLicense *inst; static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [MVLicense new]; });
    return inst;
}

+ (void)setHostWindow:(UIWindow *)window {
    gMVLicHostWindow = window;
}

- (instancetype)init {
    if ((self = [super init])) {
        NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
        _card = [d stringForKey:kMVLicCardKey] ?: @"";
        _token = [d stringForKey:kMVLicTokenKey] ?: @"";
        _expiresAt = (long long)[d integerForKey:kMVLicExpiresKey];
        _planLabel = [d stringForKey:kMVLicPlanKey] ?: @"";
        _checkedAt = (long long)[d integerForKey:kMVLicCheckedKey];
    }
    return self;
}

#pragma mark - state

- (void)save {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setObject:self.card ?: @"" forKey:kMVLicCardKey];
    [d setObject:self.token ?: @"" forKey:kMVLicTokenKey];
    [d setObject:@(self.expiresAt) forKey:kMVLicExpiresKey];
    [d setObject:self.planLabel ?: @"" forKey:kMVLicPlanKey];
    [d setObject:@(self.checkedAt) forKey:kMVLicCheckedKey];
    [d synchronize];
}

- (void)clearCache {
    self.card = @""; self.token = @""; self.expiresAt = 0; self.planLabel = @""; self.checkedAt = 0;
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d removeObjectForKey:kMVLicCardKey];
    [d removeObjectForKey:kMVLicTokenKey];
    [d removeObjectForKey:kMVLicExpiresKey];
    [d removeObjectForKey:kMVLicPlanKey];
    [d removeObjectForKey:kMVLicCheckedKey];
    [d synchronize];
}

- (NSString *)cardCode { return self.card ?: @""; }

- (BOOL)isActive {
    if (self.card.length == 0 || self.token.length == 0) return NO;
    if (self.expiresAt == 0) return YES;
    return self.expiresAt > (long long)time(NULL);
}

- (NSString *)statusText {
    if ([self isActive]) {
        NSString *plan = self.planLabel.length ? self.planLabel : @"已激活";
        if (self.expiresAt == 0) return [NSString stringWithFormat:@"已激活（%@ · 永久）", plan];
        return [NSString stringWithFormat:@"已激活（%@ · 到期 %@）", plan, MVLicFormatDate(self.expiresAt)];
    }
    if (self.card.length > 0) return @"已过期，请重新激活";
    return @"未激活，请先输入卡密";
}

#pragma mark - activation

- (void)activateWithCard:(NSString *)cardRaw completion:(void (^)(BOOL, NSString *))completion {
    NSString *card = [cardRaw ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    card = [card stringByReplacingOccurrencesOfString:@" " withString:@""];
    card = card.uppercaseString;
    if (card.length == 0) {
        if (completion) completion(NO, @"请输入卡密");
        return;
    }
    NSDictionary *body = @{
        @"card": card,
        @"device": MVLicDeviceID(),
        @"bundle": MVLicBundle(),
        @"device_name": MVLicDeviceName(),
    };
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *err = nil;
        NSDictionary *r = MVLicPost(@"/api/license/activate", body, &err);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!r) {
                if (completion) completion(NO, [NSString stringWithFormat:@"网络请求失败，请检查网络后重试（%@）", kMVLicSupport]);
                return;
            }
            if ([r[@"ok"] boolValue]) {
                self.card = card;
                self.token = r[@"token"] ?: @"";
                self.expiresAt = [r[@"expires_at"] longLongValue];
                self.planLabel = [r[@"plan_label"] isKindOfClass:[NSString class]] ? r[@"plan_label"] : @"";
                self.checkedAt = (long long)time(NULL);
                [self save];
                NSString *plan = self.planLabel.length ? self.planLabel : @"卡密";
                NSString *msg;
                if (self.expiresAt == 0) {
                    msg = [NSString stringWithFormat:@"激活成功（%@ · 永久有效）\n如需帮助联系 %@", plan, kMVLicSupport];
                } else {
                    msg = [NSString stringWithFormat:@"激活成功（%@）\n有效期至 %@\n如需帮助联系 %@", plan, MVLicFormatDate(self.expiresAt), kMVLicSupport];
                }
                if (completion) completion(YES, msg);
            } else {
                NSString *msg = [r[@"message"] isKindOfClass:[NSString class]] ? r[@"message"] : @"激活失败";
                if (completion) completion(NO, msg);
            }
        });
    });
}

#pragma mark - verify

- (void)refreshWithCompletion:(void (^)(BOOL, NSString *))completion {
    if (![self isActive]) {
        if (completion) completion(NO, nil);
        return;
    }
    NSDictionary *body = @{
        @"card": self.card ?: @"",
        @"device": MVLicDeviceID(),
        @"bundle": MVLicBundle(),
        @"token": self.token ?: @"",
    };
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *err = nil;
        NSDictionary *r = MVLicPost(@"/api/license/verify", body, &err);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!r) {
                // 网络异常/服务器不可达：保持本地缓存状态，避免误伤已付费用户
                if (completion) completion(YES, nil);
                return;
            }
            if ([r[@"ok"] boolValue]) {
                self.expiresAt = [r[@"expires_at"] longLongValue];
                if ([r[@"plan_label"] isKindOfClass:[NSString class]] && ((NSString *)r[@"plan_label"]).length) self.planLabel = r[@"plan_label"];
                self.checkedAt = (long long)time(NULL);
                [self save];
                if (completion) completion(YES, nil);
            } else {
                NSString *code = [r[@"code"] isKindOfClass:[NSString class]] ? r[@"code"] : @"";
                BOOL fatal = [code isEqualToString:@"EXPIRED"] || [code isEqualToString:@"DISABLED"] || [code isEqualToString:@"USED_BY_OTHER"] || [code isEqualToString:@"BAD_TOKEN"] || [code isEqualToString:@"INVALID"] || [code isEqualToString:@"NOT_ACTIVATED"] || [code isEqualToString:@"WRONG_APP"];
                if (fatal) {
                    [self clearCache];
                    NSString *msg = [r[@"message"] isKindOfClass:[NSString class]] ? r[@"message"] : @"授权已失效，请重新激活";
                    if (completion) completion(NO, msg);
                } else {
                    if (completion) completion(YES, nil);
                }
            }
        });
    });
}

#pragma mark - UI

+ (void)presentNotice:(NSString *)title message:(NSString *)message {
    [self presentNotice:title message:message attempt:0];
}

+ (void)presentNotice:(NSString *)title message:(NSString *)message attempt:(int)attempt {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *top = MVLicTopVC();
        if (!top) return;
        if ([top isKindOfClass:[UIAlertController class]] && attempt < 12) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self presentNotice:title message:message attempt:attempt + 1];
            });
            return;
        }
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [top presentViewController:ac animated:YES completion:nil];
    });
}

- (void)presentActivationAlertWithMessage:(NSString *)message prefill:(NSString *)prefill {
    [self presentActivationAlertWithMessage:message prefill:prefill attempt:0];
}

- (void)presentActivationAlertWithMessage:(NSString *)message prefill:(NSString *)prefill attempt:(int)attempt {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *top = MVLicTopVC();
        if (!top) return;
        if ([top isKindOfClass:[UIAlertController class]]) {
            if (attempt < 20) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [self presentActivationAlertWithMessage:message prefill:prefill attempt:attempt + 1];
                });
            }
            return;
        }
        NSString *msg = message.length ? message : [NSString stringWithFormat:@"请输入卡密（一卡一机，首次激活开始计时）\n联系方式 %@", kMVLicSupport];
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"三剑客玩机 · 卡密激活" message:msg preferredStyle:UIAlertControllerStyleAlert];
        [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"SJK-XXXX-XXXX-XXXX-XXXX";
            tf.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
            tf.autocorrectionType = UITextAutocorrectionTypeNo;
            tf.clearButtonMode = UITextFieldViewModeWhileEditing;
            tf.text = prefill ?: @"";
            tf.font = [UIFont monospacedSystemFontOfSize:15 weight:UIFontWeightMedium];
        }];
        __weak MVLicense *weakSelf = self;
        [ac addAction:[UIAlertAction actionWithTitle:@"激活" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            NSString *code = ac.textFields.firstObject.text ?: @"";
            NSString *trimmed = [code stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (trimmed.length == 0) {
                [MVLicense presentNotice:@"提示" message:@"请输入卡密"];
                return;
            }
            [weakSelf activateWithCard:trimmed completion:^(BOOL ok, NSString *m) {
                [MVLicense presentNotice:(ok ? @"激活成功" : @"激活失败") message:m ?: @""];
            }];
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [top presentViewController:ac animated:YES completion:nil];
    });
}

- (BOOL)gateOrPromptWithFallback:(void (^)(void))fallback {
    if ([self isActive]) {
        [self refreshWithCompletion:^(BOOL active, NSString *message) {
            if (!active && message.length) {
                [MVLicense presentNotice:@"卡密已失效" message:[NSString stringWithFormat:@"%@\n联系方式 %@", message, kMVLicSupport]];
            }
        }];
        return YES;
    }
    NSString *msg;
    if (self.card.length > 0 || self.token.length > 0) {
        msg = [NSString stringWithFormat:@"卡密已过期或已失效（%@），请输入新卡密激活。\n一卡一机，首次激活开始计时。\n联系方式 %@", self.card.length ? self.card : @"原卡密", kMVLicSupport];
    } else {
        msg = [NSString stringWithFormat:@"尚未激活卡密：触发词将按普通文字发送。\n请输入卡密激活后使用语音发送，一卡一机，首次激活开始计时。\n联系方式 %@", kMVLicSupport];
    }
    [self presentActivationAlertWithMessage:msg prefill:self.card];
    return NO;
}

@end

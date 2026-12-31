#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import "MVSpeech.h"

static NSString *const kMVArmed = @"com.moyao.xhsvoice.armed";
static IMP gOrigSendD = NULL;
static IMP gOrigSendI = NULL;

#pragma mark - helpers
static UIWindow *MVKeyWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (scene.activationState != UISceneActivationStateForegroundActive) continue;
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) if (w.isKeyWindow) return w;
    }
    return [UIApplication sharedApplication].keyWindow ?: UIApplication.sharedApplication.windows.firstObject;
}
static UIWindow *gMVHostWindow = nil;
static UIViewController *MVDeepestVC(UIViewController *vc) {
    if (!vc) return nil;
    if (vc.presentedViewController) return MVDeepestVC(vc.presentedViewController);
    if ([vc isKindOfClass:[UINavigationController class]]) {
        UIViewController *v = ((UINavigationController *)vc).visibleViewController;
        if (v && v != vc) return MVDeepestVC(v);
    }
    if ([vc isKindOfClass:[UITabBarController class]]) {
        UIViewController *v = ((UITabBarController *)vc).selectedViewController;
        if (v && v != vc) return MVDeepestVC(v);
    }
    for (UIViewController *c in vc.childViewControllers.reverseObjectEnumerator) {
        if (c.view.window) return MVDeepestVC(c);
    }
    return vc;
}
static UIViewController *MVTopVC(void) {
    UIWindow *win = gMVHostWindow ?: MVKeyWindow();
    if (!win) win = UIApplication.sharedApplication.windows.firstObject;
    UIViewController *root = win.rootViewController;
    return root ? MVDeepestVC(root) : nil;
}
static NSString *MVInputText(void) {
    __block NSString *found = nil;
    __block void (^walk)(UIView *);
    walk = ^(UIView *v) {
        if (found.length) return;
        if ([v isKindOfClass:[UITextView class]]) { NSString *t = ((UITextView *)v).text; if (t.length) { found = t; return; } }
        else if ([v isKindOfClass:[UITextField class]]) { NSString *t = ((UITextField *)v).text; if (t.length) { found = t; return; } }
        for (UIView *sub in v.subviews) walk(sub);
    };
    UIViewController *top = MVTopVC();
    if (top.view) walk(top.view);
    if (!found.length) found = UIPasteboard.generalPasteboard.string ?: @"";
    return found;
}
static NSString *MVTakeArmed(void) {
    NSString *p = [NSUserDefaults.standardUserDefaults stringForKey:kMVArmed];
    if (p.length) {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:kMVArmed];
        [NSUserDefaults.standardUserDefaults synchronize];
        if ([[NSFileManager defaultManager] fileExistsAtPath:p]) return p;
    }
    return nil;
}
static double MVDuration(NSString *path) {
    AVURLAsset *a = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:path] options:nil];
    double d = CMTimeGetSeconds(a.duration);
    return (d > 0 && d < 3600) ? d : 1.0;
}

#pragma mark - 发送 hook：sendVoiceMessageWithvoicePath:voiceType:duration:chatModel:
// duration 为 double 的常见情况
static id MV_sendD(id self, SEL _cmd, id voicePath, long voiceType, double duration, id chatModel) {
    NSString *armed = MVTakeArmed();
    if (armed) {
        double d = MVDuration(armed);
        NSLog(@"[XhsVoice] swap voice %@ -> %@ (type=%ld, dur %.1f -> %.1f)", voicePath, armed, voiceType, duration, d);
        return ((id (*)(id, SEL, id, long, double, id))gOrigSendD)(self, _cmd, armed, voiceType, d, chatModel);
    }
    return ((id (*)(id, SEL, id, long, double, id))gOrigSendD)(self, _cmd, voicePath, voiceType, duration, chatModel);
}
// duration 为整数（毫秒）的备用情况
static id MV_sendI(id self, SEL _cmd, id voicePath, long voiceType, long duration, id chatModel) {
    NSString *armed = MVTakeArmed();
    if (armed) {
        double d = MVDuration(armed) * 1000.0;
        NSLog(@"[XhsVoice] swap voice %@ -> %@ (type=%ld, dur %ld -> %.0f)", voicePath, armed, voiceType, duration, d);
        return ((id (*)(id, SEL, id, long, long, id))gOrigSendI)(self, _cmd, armed, voiceType, (long)d, chatModel);
    }
    return ((id (*)(id, SEL, id, long, long, id))gOrigSendI)(self, _cmd, voicePath, voiceType, duration, chatModel);
}

static void MVInstallSendHook(void) {
    Class cls = objc_getClass("XYPMMessageSendManager");
    if (!cls) { NSLog(@"[XhsVoice] XYPMMessageSendManager not found"); return; }
    SEL sel = sel_registerName("sendVoiceMessageWithvoicePath:voiceType:duration:chatModel:");
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) { NSLog(@"[XhsVoice] sendVoiceMessage selector not found"); return; }
    const char *enc = method_getTypeEncoding(m);
    NSLog(@"[XhsVoice] found sendVoiceMessage enc=%s", enc ?: "?");
    // 编码里第 5 个参数：看是否包含 'd'
    if (enc && strstr(enc, "d") && strstr(enc, "@24")) {
        gOrigSendD = method_setImplementation(m, (IMP)MV_sendD);
    } else if (enc) {
        gOrigSendD = method_setImplementation(m, (IMP)MV_sendD); // 默认按 double 处理
    }
}

#pragma mark - 悬浮按钮
@interface MVOverlay : NSObject
@property (nonatomic, weak) UIButton *button;
+ (instancetype)shared;
- (void)attachIfNeeded;
@end
@implementation MVOverlay
+ (instancetype)shared { static MVOverlay *o; static dispatch_once_t t; dispatch_once(&t, ^{ o = [MVOverlay new]; }); return o; }
- (void)attachIfNeeded {
    if (self.button.window) return;
    UIWindow *win = MVKeyWindow(); if (!win) return;
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.frame = CGRectMake(win.bounds.size.width - 66, win.bounds.size.height * 0.45, 52, 52);
    btn.layer.cornerRadius = 26; btn.backgroundColor = [UIColor colorWithRed:0.86 green:0.20 blue:0.28 alpha:0.95];
    [btn setTitle:@"TTS" forState:UIControlStateNormal]; [btn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    btn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleBottomMargin;
    [btn addTarget:self action:@selector(onTap) forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onPan:)];
    pan.cancelsTouchesInView = NO;
    [btn addGestureRecognizer:pan];
    [win addSubview:btn]; self.button = btn; gMVHostWindow = win;
}
- (void)onPan:(UIPanGestureRecognizer *)g {
    UIView *v = g.view; CGPoint p = [g translationInView:v.superview];
    v.center = CGPointMake(v.center.x + p.x, v.center.y + p.y); [g setTranslation:CGPointZero inView:v.superview];
}
- (void)presentVoicePicker {
    NSArray<AVSpeechSynthesisVoice *> *vs = [[MVSpeech shared] chineseVoices];
    if (vs.count == 0) { [self toast:@"系统里没有可用的中文音色，请先在 设置 → 辅助功能 → 朗读内容 → 声音 中下载语音包"]; return; }
    AVSpeechSynthesisVoice *cur = [[MVSpeech shared] currentVoice];
    NSMutableArray *rows = [NSMutableArray array];
    for (AVSpeechSynthesisVoice *v in vs) {
        NSString *nm = v.name.length ? v.name : v.identifier;
        [rows addObject:@[nm, v.language ?: @"", v.identifier ?: @"", v]];
    }
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择音色" message:[NSString stringWithFormat:@"当前：%@（共 %lu 个中文音色）", cur.name ?: @"默认", (unsigned long)vs.count] preferredStyle:UIAlertControllerStyleActionSheet];
    __weak MVOverlay *weakSelf = self;
    for (NSArray *row in rows) {
        AVSpeechSynthesisVoice *v = row[3];
        BOOL isCur = [v.identifier isEqualToString:cur.identifier];
        NSString *title = [NSString stringWithFormat:@"%@%@ · %@", isCur ? @"✓ " : @"", row[0], row[1]];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [[MVSpeech shared] selectVoiceIdentifier:v.identifier];
            [weakSelf toast:[NSString stringWithFormat:@"已选择音色：%@（%@）", row[0], row[1]]];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [MVTopVC() presentViewController:sheet animated:YES completion:nil];
}
- (void)toast:(NSString *)msg {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"墨声 · 小红书" message:msg preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [MVTopVC() presentViewController:ac animated:YES completion:nil];
    });
}
- (void)onTap {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"墨声 · 小红书" message:@"输入要转成语音的文字" preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.text = MVInputText(); }];
    __weak MVOverlay *weakSelf = self;
    [ac addAction:[UIAlertAction actionWithTitle:@"试听" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [[MVSpeech shared] speakText:ac.textFields.firstObject.text rate:0.5f];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"准备发送" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *text = ac.textFields.firstObject.text; if (text.length == 0) return;
        [[MVSpeech shared] prepareM4AForText:text rate:0.5f completion:^(NSURL *url, NSError *err) {
            if (!url) { [weakSelf toast:err.localizedDescription ?: @"合成失败"]; return; }
            [NSUserDefaults.standardUserDefaults setObject:url.path forKey:kMVArmed];
            [NSUserDefaults.standardUserDefaults synchronize];
            weakSelf.button.backgroundColor = [UIColor colorWithRed:0.20 green:0.66 blue:0.35 alpha:0.95];
            [weakSelf toast:@"已就绪：现在去聊天页录一条语音并发送，发出的会是你输入的文字。"];
        }];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"换音色" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [weakSelf presentVoicePicker]; });
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [MVTopVC() presentViewController:ac animated:YES completion:nil];
}
@end

%hook UIViewController
- (void)viewDidAppear:(BOOL)animated { %orig; dispatch_async(dispatch_get_main_queue(), ^{ [[MVOverlay shared] attachIfNeeded]; }); }
%end

%ctor {
    NSLog(@"[XhsVoice] loaded in %@", NSBundle.mainBundle.bundleIdentifier);
    MVInstallSendHook();
}

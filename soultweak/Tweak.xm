#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import "MVSpeech.h"

static NSString *const kMVArmed = @"com.moyao.soulvoice.armed";
static NSMutableDictionary<NSString *, NSValue *> *gOrigDidTap; // className -> original IMP (didTapFinishRecording:audioURL:)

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

#pragma mark - hook: didTapFinishRecording:audioURL:
static id MV_didTapFinish(id self, SEL _cmd, id arg1, id arg2) {
    NSString *key = NSStringFromClass(object_getClass(self));
    NSValue *origBox = gOrigDidTap[key];
    if (!origBox) { for (NSString *k in gOrigDidTap) { if ([k hasSuffix:key]) { origBox = gOrigDidTap[k]; break; } } }
    if (!origBox) return nil;
    IMP orig = (IMP)origBox.pointerValue;
    NSString *armed = MVTakeArmed();
    if (armed) {
        id newArg = armed;
        if ([arg2 isKindOfClass:[NSURL class]]) newArg = [NSURL fileURLWithPath:armed];
        NSLog(@"[SoulVoice] didTapFinishRecording swap %@ -> %@ (arg1=%@)", arg2, newArg, [arg1 class]);
        return ((id (*)(id, SEL, id, id))orig)(self, _cmd, arg1, newArg);
    }
    return ((id (*)(id, SEL, id, id))orig)(self, _cmd, arg1, arg2);
}
static void MVInstallHooks(void) {
    gOrigDidTap = [NSMutableDictionary dictionary];
    SEL sel = sel_registerName("didTapFinishRecording:audioURL:");
    int count = objc_getClassList(NULL, 0);
    if (count <= 0) return;
    Class *classes = (Class *)malloc(sizeof(Class) * count);
    objc_getClassList(classes, count);
    for (int i = 0; i < count; i++) {
        Class cls = classes[i];
        unsigned int mc = 0; Method *ml = class_copyMethodList(cls, &mc);
        for (unsigned int j = 0; j < mc; j++) {
            Method m = ml[j];
            if (method_getName(m) != sel) continue;
            const char *enc = method_getTypeEncoding(m);
            if (!enc || strcmp(enc, "v32@0:8@16@24") != 0) continue; // 只 hook 直接实现且签名完全匹配的方法
            NSString *key = NSStringFromClass(cls);
            NSLog(@"[SoulVoice] hook %@ enc=%s", key, enc);
            gOrigDidTap[key] = [NSValue valueWithPointer:(void *)method_getImplementation(m)];
            method_setImplementation(m, (IMP)MV_didTapFinish);
        }
        free(ml);
    }
    free(classes);
}

#pragma mark - 悬浮按钮
@interface MVOverlay : NSObject
@property (nonatomic, weak) UIButton *button;
+ (instancetype)shared;
- (void)attachIfNeeded;
@end
@implementation MVOverlay
+ (instancetype)shared { static MVOverlay *o; static dispatch_once_t once; dispatch_once(&once, ^{ o = [MVOverlay new]; }); return o; }
- (void)attachIfNeeded {
    if (self.button.window) return;
    UIWindow *win = MVKeyWindow(); if (!win) return;
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.frame = CGRectMake(win.bounds.size.width - 66, win.bounds.size.height * 0.45, 52, 52);
    btn.layer.cornerRadius = 26; btn.backgroundColor = [UIColor colorWithRed:0.98 green:0.62 blue:0.14 alpha:0.95];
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
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"墨声 · Soul" message:msg preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [MVTopVC() presentViewController:ac animated:YES completion:nil];
    });
}
- (void)onTap {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"墨声 · Soul" message:@"输入要转成语音的文字" preferredStyle:UIAlertControllerStyleAlert];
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
    NSLog(@"[SoulVoice] loaded in %@", NSBundle.mainBundle.bundleIdentifier);
    MVInstallHooks();
}

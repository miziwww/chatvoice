#import <UIKit/UIKit.h>
#import "MVLicense.h"

// 三剑客玩机 · 三剑客改机卡密授权层（0.1.0）
// 注入三剑客改机（com.doubao.fakeloc）：未激活/过期时显示全屏卡密激活界面，
// 输入卡密激活通过后放行进入三剑客改机；前台恢复时后台校验，失效则重新拦截。

@interface MVGateVC : UIViewController <UITextFieldDelegate>
@property (nonatomic, strong) UITextField *cardField;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *activateBtn;
@property (nonatomic, copy) NSString *initialMessage;
- (void)updateMessage:(NSString *)msg;
@end

static MVGateVC *gGate = nil;
static NSTimer *gTickTimer = nil;

@implementation MVGateVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.055 green:0.075 blue:0.115 alpha:1.0];
    CGFloat W = self.view.bounds.size.width;
    CGFloat H = self.view.bounds.size.height;

    UILabel *brand = [[UILabel alloc] initWithFrame:CGRectMake(24, H * 0.13, W - 48, 22)];
    brand.text = @"三剑客玩机";
    brand.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    brand.textColor = [UIColor colorWithRed:0.45 green:0.52 blue:1.0 alpha:1.0];
    brand.textAlignment = NSTextAlignmentCenter;
    brand.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:brand];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(24, H * 0.13 + 28, W - 48, 40)];
    title.text = @"三剑客改机 · 卡密授权";
    title.font = [UIFont boldSystemFontOfSize:27];
    title.textColor = UIColor.whiteColor;
    title.textAlignment = NSTextAlignmentCenter;
    title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:title];

    UILabel *desc = [[UILabel alloc] initWithFrame:CGRectMake(24, H * 0.13 + 76, W - 48, 44)];
    desc.numberOfLines = 2;
    desc.text = @"本功能为付费授权功能\n一卡一机 · 首次激活开始计时 · 激活后进入三剑客改机";
    desc.font = [UIFont systemFontOfSize:13.5];
    desc.textColor = [UIColor colorWithWhite:0.62 alpha:1.0];
    desc.textAlignment = NSTextAlignmentCenter;
    desc.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:desc];

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(24, H * 0.13 + 140, W - 48, 258)];
    card.backgroundColor = [UIColor colorWithRed:0.10 green:0.13 blue:0.20 alpha:1.0];
    card.layer.cornerRadius = 16.0;
    card.layer.borderWidth = 1.0;
    card.layer.borderColor = [UIColor colorWithRed:0.17 green:0.22 blue:0.33 alpha:1.0].CGColor;
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:card];

    UILabel *fl = [[UILabel alloc] initWithFrame:CGRectMake(16, 16, 200, 16)];
    fl.text = @"卡密";
    fl.font = [UIFont systemFontOfSize:12];
    fl.textColor = [UIColor colorWithWhite:0.58 alpha:1.0];
    [card addSubview:fl];

    UITextField *tf = [[UITextField alloc] initWithFrame:CGRectMake(16, 38, W - 48 - 32, 48)];
    tf.backgroundColor = [UIColor colorWithRed:0.055 green:0.075 blue:0.115 alpha:1.0];
    tf.layer.cornerRadius = 10.0;
    tf.layer.borderWidth = 1.0;
    tf.layer.borderColor = [UIColor colorWithRed:0.18 green:0.23 blue:0.35 alpha:1.0].CGColor;
    tf.textColor = UIColor.whiteColor;
    tf.tintColor = [UIColor colorWithRed:0.42 green:0.5 blue:1.0 alpha:1.0];
    tf.font = [UIFont monospacedSystemFontOfSize:15 weight:UIFontWeightMedium];
    tf.placeholder = @"SJK-XXXX-XXXX-XXXX-XXXX";
    tf.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
    tf.autocorrectionType = UITextAutocorrectionTypeNo;
    tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    tf.returnKeyType = UIReturnKeyDone;
    tf.delegate = self;
    tf.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UIView *pad = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 48)];
    tf.leftView = pad;
    tf.leftViewMode = UITextFieldViewModeAlways;
    [card addSubview:tf];
    self.cardField = tf;

    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    btn.frame = CGRectMake(16, 100, W - 48 - 32, 46);
    btn.backgroundColor = [UIColor colorWithRed:0.32 green:0.39 blue:0.93 alpha:1.0];
    [btn setTitle:@"激活并进入" forState:UIControlStateNormal];
    [btn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    btn.layer.cornerRadius = 10.0;
    btn.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [btn addTarget:self action:@selector(onActivate) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:btn];
    self.activateBtn = btn;

    UILabel *st = [[UILabel alloc] initWithFrame:CGRectMake(16, 158, W - 48 - 32, 88)];
    st.numberOfLines = 0;
    st.font = [UIFont systemFontOfSize:12.5];
    st.textColor = [UIColor colorWithRed:1.0 green:0.65 blue:0.45 alpha:1.0];
    st.text = self.initialMessage.length ? self.initialMessage : @"尚未激活卡密，请输入卡密激活后使用三剑客改机。";
    st.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [card addSubview:st];
    self.statusLabel = st;

    UILabel *foot = [[UILabel alloc] initWithFrame:CGRectMake(24, H - 92, W - 48, 60)];
    foot.numberOfLines = 2;
    foot.text = @"如遇问题请联系 QQ：909211005\n激活后若换机请联系管理员解绑设备";
    foot.font = [UIFont systemFontOfSize:12];
    foot.textColor = [UIColor colorWithWhite:0.48 alpha:1.0];
    foot.textAlignment = NSTextAlignmentCenter;
    foot.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    [self.view addSubview:foot];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onBgTap)];
    tap.cancelsTouchesInView = NO;
    [self.view addGestureRecognizer:tap];
}

- (void)onBgTap {
    [self.cardField resignFirstResponder];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    [self onActivate];
    return YES;
}

- (void)updateMessage:(NSString *)msg {
    if (msg.length) {
        self.statusLabel.textColor = [UIColor colorWithRed:1.0 green:0.65 blue:0.45 alpha:1.0];
        self.statusLabel.text = msg;
    }
}

- (void)onActivate {
    NSString *code = self.cardField.text ?: @"";
    NSString *trimmed = [code stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        self.statusLabel.text = @"请输入卡密";
        return;
    }
    [self.cardField resignFirstResponder];
    self.statusLabel.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    self.statusLabel.text = @"正在激活，请稍候…";
    self.activateBtn.enabled = NO;
    __weak MVGateVC *weakSelf = self;
    [[MVLicense shared] activateWithCard:trimmed completion:^(BOOL ok, NSString *message) {
        weakSelf.activateBtn.enabled = YES;
        if (ok) {
            gGate = nil;
            [weakSelf dismissViewControllerAnimated:YES completion:^{
                [MVLicense presentNotice:@"激活成功" message:message ?: @"三剑客改机已授权，欢迎使用。"];
            }];
        } else {
            weakSelf.statusLabel.textColor = [UIColor colorWithRed:1.0 green:0.65 blue:0.45 alpha:1.0];
            weakSelf.statusLabel.text = message ?: @"激活失败，请检查卡密后重试";
        }
    }];
}

@end

static UIViewController *MVGateTopVC(void) {
    UIWindow *win = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (scene.activationState != UISceneActivationStateForegroundActive) continue;
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) { if (w.isKeyWindow) { win = w; break; } }
        if (win) break;
    }
    if (!win) win = UIApplication.sharedApplication.windows.firstObject;
    UIViewController *vc = win.rootViewController;
    while (vc.presentedViewController && ![vc.presentedViewController isKindOfClass:[MVGateVC class]]) {
        vc = vc.presentedViewController;
    }
    return vc;
}

static void MVGateShow(NSString *msg) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gGate) {
            if (gGate.isViewLoaded && gGate.view.window) { [gGate updateMessage:msg]; return; }
            if (gGate.isBeingPresented || gGate.presentingViewController) return;
        }
        gGate = nil;
        UIViewController *top = MVGateTopVC();
        if (!top) return;
        if ([top isKindOfClass:[MVGateVC class]]) { gGate = (MVGateVC *)top; [gGate updateMessage:msg]; return; }
        MVGateVC *vc = [MVGateVC new];
        vc.modalPresentationStyle = UIModalPresentationOverFullScreen;
        vc.initialMessage = msg;
        gGate = vc;
        [top presentViewController:vc animated:YES completion:nil];
    });
}

static NSString *MVGateInactiveMessage(MVLicense *lic) {
    if (lic.cardCode.length > 0) {
        return [NSString stringWithFormat:@"卡密已过期或已失效（%@），请输入新卡密激活。\n联系方式 QQ：909211005", lic.cardCode];
    }
    return @"尚未激活卡密，请输入卡密激活后使用三剑客改机。\n联系方式 QQ：909211005";
}

static void MVGateCheck(void) {
    MVLicense *lic = [MVLicense shared];
    if (![lic isActive]) {
        MVGateShow(MVGateInactiveMessage(lic));
        return;
    }
    [lic refreshWithCompletion:^(BOOL active, NSString *message) {
        if (!active) {
            MVGateShow([NSString stringWithFormat:@"%@\n联系方式 QQ：909211005", message.length ? message : @"授权已失效，请重新激活"]);
        } else if (gGate && gGate.presentingViewController) {
            MVGateVC *gate = gGate;
            gGate = nil;
            [gate dismissViewControllerAnimated:YES completion:nil];
        }
    }];
}

// 每秒巡检查：App 可能重建 keyWindow/rootViewController，未激活时确保拦截页始终在最上层
static void MVGateTick(void) {
    MVLicense *lic = [MVLicense shared];
    if ([lic isActive]) return;
    if (gGate && gGate.isBeingPresented) return;
    if (gGate && gGate.presentingViewController && gGate.view.window) return;
    MVGateShow(MVGateInactiveMessage(lic));
}

%ctor {
    NSLog(@"[WanjiLicense] loaded in %@", NSBundle.mainBundle.bundleIdentifier);
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            MVGateCheck();
        });
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MVGateCheck();
        gTickTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *timer) {
            MVGateTick();
        }];
    });
}

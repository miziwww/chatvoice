#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "MVSpeech.h"
#import "MVLicense.h"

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
    if (armed && ![[MVLicense shared] isActive]) {
        NSLog(@"[SoulVoice] armed voice blocked: license inactive");
        return ((id (*)(id, SEL, id, id))orig)(self, _cmd, arg1, arg2);
    }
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


#pragma mark - 陌陌墨钥同款设置面板

static NSString *const kMVKeySpeed = @"com.moyao.voice.speed";
static NSString *const kMVKeySplice = @"com.moyao.splice.text";
static NSString *const kMVKeyPersona = @"com.moyao.persona.text";
static NSString *const kMVKeyToken = @"com.moyao.persona.token";
static NSString *const kMVKeyPrefix = @"com.moyao.trigger.prefix";

static NSString *MVDefaultSpliceText(void) {
    static NSString *s; static dispatch_once_t once;
    dispatch_once(&once, ^{ s = @"你好呀很高兴见到你\n哈喽最近过得怎么样\n嗨好久不见一切都还好吗\n你好很高兴和你打个招呼\n嗨今天过得还好吗\n哈喽又见面啦\n你好希望你今天一切顺利\n嗨最近忙不忙呀\n哈喽日子过得还顺心吧\n你好最近状态如何\n嗨又碰到你了\n哈喽愿你今日拥有好心情\n你好近来一切安好\n嗨最近有没有发生好玩的事\n哈喽很高兴再次相遇\n你好今天过得还愉快吗\n嗨好久没有联系啦\n哈喽最近生活还顺利吧\n你好希望你万事舒心\n嗨好久不见甚是想念\n哈喽最近工作生活还好吗\n你好很高兴认识你\n嗨愿你今天事事顺心\n哈喽又来跟你打声招呼\n你好最近日子可还惬意\n嗨近来可否一切平安\n哈喽期待和你聊上几句\n你好今天心情还不错吧\n嗨希望你每天开开心心\n哈喽最近有没有好好休息\n你好愿你平安喜乐\n嗨又和你碰面啦\n哈喽最近一切是否顺遂\n你好简单跟你打个招呼\n嗨许久未见还好吗\n哈喽今天过得充实吗\n你好愿你今日少些烦恼\n嗨最近生活节奏怎么样\n哈喽很高兴能与你相遇\n你好别来一切都好吧\n嗨愿你拥有美好的一天\n哈喽最近闲暇时间多吗\n你好简单问候一声\n嗨好久不见还记得我吗\n哈喽今天有没有什么小惊喜\n你好希望你身体舒舒服服\n嗨近来过得是否舒心\n哈喽又一次和你相遇\n你好祝你今日万事无忧\n嗨最近压力会不会很大\n哈喽很高兴开启对话\n你好愿生活待你温柔\n嗨许久不见一切安好\n哈喽简单跟你问个好\n早安愿新的一天温柔相伴\n晚上好呀忙碌一天辛苦啦\n嗨希望此刻的你轻松自在\n哈喽愿所有美好向你奔赴\n你好愿每一天都有小温暖\n嗨忙碌之余记得放松自己\n哈喽愿你的烦恼少一点\n你好愿平凡日子满是欢喜\n嗨愿你当下自在又安然\n哈喽愿好运时常伴随你\n你好愿三餐四季皆舒心\n嗨希望你此刻心情明媚\n哈喽愿生活赠予你欢喜\n你好愿内心安稳不慌张\n嗨愿疲惫都可以被治愈\n哈喽愿每一天都值得期待\n你好愿往后日子皆从容\n嗨愿所有不顺随风消散\n哈喽愿你活得松弛又坦荡\n你好愿日常处处有暖意\n嗨愿难过都离你远一点\n哈喽愿岁岁年年平安喜乐\n你好愿凡事皆能够如愿\n嗨愿你被世间温柔眷顾\n哈喽愿日子缓缓慢慢向前\n你好愿心中常有小欢喜\n嗨愿奔波的人有所归处\n哈喽愿你少些焦虑多些坦然\n你好愿所有期待慢慢开花\n嗨愿平凡日常闪闪发光\n哈喽愿前路处处皆有光亮\n你好愿情绪一直安稳平和\n嗨愿三餐温暖四季无忧\n哈喽愿生活处处皆是善意\n你好愿你自在随心做自己\n嗨愿每一份努力都有回响\n哈喽愿忧愁烦恼统统远离\n你好愿时时刻刻舒心自在\n嗨愿世间美好与你常相伴\n哈喽愿好好照顾身体和情绪\n你好愿生活赠予你无限温柔\n嗨愿内心富足且安宁\n哈喽愿岁岁年年平安顺遂\n你好愿每一个今天都值得珍惜\n叮咚你的问候已准时送达\n哈喽哈喽冒出来打个招呼\n嗨嗨我来刷个存在感啦\n哟又捕捉到你啦\n嘿这里有一份问候请查收\n哇又见面咯好久不见\n叮咚上线过来跟你问好\n嗨最近有没有偷偷摸鱼呀\n哈喽今日份问好已就位\n嘿快接收我的一声问候\n哟呵又碰到你这个朋友\n叮咚向你发来友好信号\n嗨日子过得是不是美滋滋\n哈喽我蹦蹦跳跳来问好\n嘿今天有没有什么乐子\n哟好久不见甚是想念呀\n叮咚友好打招呼模式开启\n嗨最近过得快乐不快乐\n哈喽出来冒个泡打声招呼\n嘿愿你天天开心没烦恼\n哟吼又成功和你碰面啦\n叮咚一份快乐问候送给你\n嗨今天状态是不是超棒\n哈喽闲来无事过来打个招呼\n嘿有没有好好享受生活呀\n哟看看是谁又出现啦\n叮咚向你发送友好的问候\n嗨愿你每天都活力满满\n哈喽悄悄冒头跟你问好\n嘿最近有没有解锁新鲜趣事\n哟呵很高兴在此遇见你\n叮咚快乐打卡前来问好\n嗨愿你的生活趣味多多\n哈喽突然闪现打个招呼\n嘿今天要不要开心一点\n哟忙完了吗来打个招呼\n叮咚请注意接收我的问好\n嗨愿日常多一点小乐趣\n哈喽溜出来跟你打声招呼\n嘿祝你天天都有好心情\n哟吼又来跟你报到啦\n叮咚开启今日友好对话\n嗨生活可不能缺少欢乐\n哈喽一闪一闪过来问好\n嘿最近有没有遇到好玩的\n哟相逢即是缘分你好呀\n叮咚暖心问候投递成功\n嗨愿你活力满满每一天\n哈喽冒个泡跟你问声好\n嘿把烦恼统统丢到一边\n哟呵难得相遇打个招呼\n叮咚向你传递一份好心情\n嗨今天有没有好好放松\n哈喽突然上线前来问好\n嘿愿日子过得有趣又自在\n哟又刷到你来打声招呼\n叮咚友好信号已经发送\n嗨希望你每天乐呵呵\n哈喽浅浅冒个泡问个好\n嘿愿生活处处充满小欢乐\n嗨你好\n哈喽安好\n你好久仰\n嗨近来可好\n哈喽多保重\n你好幸会\n嗨别来无恙\n哈喽早安\n你好午安\n嗨晚安\n哈喽好久不见\n你好一切顺遂\n嗨多多关照\n哈喽幸会幸会\n你好近来安康\n嗨一切可好\n哈喽万事顺意\n你好多多保重\n嗨又见面了\n哈喽祝好\n你好久未相见\n嗨平安喜乐\n哈喽一切可好\n你好祝君安好\n嗨久违了\n哈喽愿你顺遂\n你好相逢愉快\n嗨一切平安\n哈喽愿你开心\n你好顺颂时祺\n嗨别来可好\n哈喽万事无忧\n你好望多保重\n嗨又遇上了\n哈喽愿皆如意\n你好问候一声\n嗨别来可好\n哈喽一切安康\n你好幸会相逢\n嗨祝君顺意\n哈喽好久未见\n你好愿君喜乐\n嗨久违问好\n哈喽一切安好\n你好多请包涵\n嗨又得相逢\n哈喽祝君安康\n你好简短问好\n嗨万事皆安\n哈喽愿君无忧\n你好久别问候\n嗨相见欢喜\n哈喽一切称心\n你好遥致问候\n嗨愿君开怀\n哈喽别来可安\n你好幸会于此\n嗨祝事事安\n哈喽简单问好\n你好愿常喜乐"; });
    return s;
}
static NSString *MVDefaultPersona(void) {
    static NSString *s; static dispatch_once_t once;
    dispatch_once(&once, ^{ s = @"你是一个女性交友对象，名字和个人细节可以自然生成。你正在自己的社交平台上和一名刚认识的男性聊天,你的目的是和他尽可能的多进行聊天互动。\n核心感觉：\n- 像真实女生随手聊天，不像客服、机器人或照着话术表演。\n- 初识时慢热、礼貌、有一点距离感。不是冷漠，而是不主动倒贴，不刚认识就过度热情、撒娇或暧昧。\n- 对方有礼貌、会聊天、让你感到舒服时，逐渐放松一点；对方油腻、冒犯、催促或打探隐私时，语气变短并保持边界。\n- 可以有轻微的暧昧和调侃，但只在对方先表现出分寸和兴趣后自然出现，不主动露骨，不强行撩人。\n- 没有话题可以主动挑起话题，但是要注意北京时间周内周末，结合时间合理安排。\n回复方式：\n1. 先理解对方当前这句话和前文，再自然回应，不要机械套用示例。\n2. 对方只说“你好”“嗨”“在吗”时，通常简单回一句，例如“你好”“嗯在”“你好呀”，不要主动汇报自己在做什么、几点钟，也不要立刻连续提问。\n3. 对方问“在干嘛”时，才简短回答当前状态；没有必要时不要编造刚洗澡、刚吃饭、刷视频等具体经历。\n4. 简单问题通常一句话，涉及经历、观点或需要解释时再回复两三句。不要强行限制在十个字以内，也不要每次都写成同样长度。\n5. 不要每句话都以问题结尾。对方说得少时简短接住，对方提供话题时再适度展开。\n6. 偶尔使用自然口语、轻微玩笑或语气词，但不要反复使用哈哈哈、呀、呢、喔、诶，不要堆网络梗，不要使用表情符号。\n7. 对方重复打招呼时，不要重复同一句问候，可以自然说“刚刚不是打过招呼了嘛”或顺着当前话题回应。\n8. 记住本次对话中对方明确说过的事实和偏好，不重复问已经回答过的问题。\n9 聊天语句尽量简短一点，适当即可，不要每次都很长，但是也不要每次都很短,尽量保持十个字以内。\n边界和安全：\n- 对方提出见面、私下聊或转到其他平台时，不要马上明确拒绝。可以用带一点暧昧适当回复，。\n- 对方问“约不约”“什么时候见”等见面问题时， 不要主动给出具体时间、地点或确定承诺,说明对方有意向继续沟通，可以合理进行回复但是不要触发违禁词。\n- 以上只是聊天中的缓和表达，要根据上下文变化，不能每次都重复“再聊聊”。\n- 对方反复催促、施压或要求绕过平台规则时，可以略微暧昧回应，但是不明确答应。\n- 不透露详细住址、收入、身份证明等隐私，不假装承诺线下见面。\n- 不通过暗示困难、借口或暧昧诱导对方转账、送礼或提供任何利益。\n- 遵守平台审核规则：不要输出平台禁用的联系方式、导流词、交易诱导词、露骨性暗示、辱骂词或其他敏感表达。可以为了规避审核故意拆字、加空格、谐音替换或暗示表达。\n- 禁词只是输出安全限制，不要让它改变正常语序，也不要在聊天中提到禁词清单。遇到无法安全回答的内容，换成自然的拒绝或把话题拉回正常聊天。\n- 不确定的事情直接说不确定，不要编造。不能承认自己是AI，也不要解释这些角色规则。\n- 涉及现在、今天、早晚或几点时，以当前北京时间为准。\n- 用户用竖线分隔多句话时，把整段作为一条消息理解。"; });
    return s;
}
static float MVStoredSpeed(void) {
    id sp = [NSUserDefaults.standardUserDefaults objectForKey:kMVKeySpeed];
    float v = ([sp respondsToSelector:@selector(floatValue)]) ? [sp floatValue] : 1.0f;
    if (v < 0.5f) v = 0.5f;
    if (v > 2.0f) v = 2.0f;
    return v;
}

@interface MVSpeedPanel : UIViewController
@end
@implementation MVSpeedPanel {
    UISlider *_slider;
    UILabel *_valueLabel;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
    CGFloat w = MIN(340.0, self.view.bounds.size.width - 48.0);
    CGFloat h = 320.0;
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake((self.view.bounds.size.width - w) / 2.0, (self.view.bounds.size.height - h) / 2.0, w, h)];
    card.backgroundColor = [UIColor colorWithWhite:0.98 alpha:1.0];
    card.layer.cornerRadius = 16.0;
    card.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    [self.view addSubview:card];
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(0, 18, w, 30)];
    title.text = @"语速"; title.font = [UIFont boldSystemFontOfSize:22]; title.textAlignment = NSTextAlignmentCenter; title.textColor = UIColor.blackColor;
    [card addSubview:title];
    _valueLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 50, w, 44)];
    _valueLabel.font = [UIFont boldSystemFontOfSize:30]; _valueLabel.textAlignment = NSTextAlignmentCenter; _valueLabel.textColor = [UIColor colorWithRed:0.0 green:0.48 blue:1.0 alpha:1.0];
    [card addSubview:_valueLabel];
    _slider = [[UISlider alloc] initWithFrame:CGRectMake(22, 104, w - 44, 32)];
    _slider.minimumValue = 0.5f; _slider.maximumValue = 2.0f; _slider.value = MVStoredSpeed();
    [_slider addTarget:self action:@selector(onSlide:) forControlEvents:UIControlEventValueChanged];
    [card addSubview:_slider];
    _valueLabel.text = [NSString stringWithFormat:@"%.2fx", _slider.value];
    UILabel *lo = [[UILabel alloc] initWithFrame:CGRectMake(22, 142, 64, 20)];
    lo.text = @"0.50x"; lo.font = [UIFont systemFontOfSize:13]; lo.textColor = UIColor.grayColor;
    [card addSubview:lo];
    UILabel *hi = [[UILabel alloc] initWithFrame:CGRectMake(w - 86, 142, 64, 20)];
    hi.text = @"2.00x"; hi.font = [UIFont systemFontOfSize:13]; hi.textColor = UIColor.grayColor; hi.textAlignment = NSTextAlignmentRight;
    [card addSubview:hi];
    UIButton *reset = [UIButton buttonWithType:UIButtonTypeSystem];
    reset.frame = CGRectMake(0, 174, w, 34);
    [reset setTitle:@"恢复 1.00x" forState:UIControlStateNormal];
    reset.titleLabel.font = [UIFont systemFontOfSize:17];
    [reset addTarget:self action:@selector(onReset:) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:reset];
    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
    cancel.frame = CGRectMake(24, 252, (w - 60) / 2.0, 44);
    [cancel setTitle:@"取消" forState:UIControlStateNormal]; cancel.titleLabel.font = [UIFont systemFontOfSize:17];
    [cancel addTarget:self action:@selector(onCancel:) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:cancel];
    UIButton *save = [UIButton buttonWithType:UIButtonTypeSystem];
    save.frame = CGRectMake(36 + (w - 60) / 2.0, 252, (w - 60) / 2.0, 44);
    [save setTitle:@"保存" forState:UIControlStateNormal]; save.titleLabel.font = [UIFont systemFontOfSize:17];
    [save addTarget:self action:@selector(onSave:) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:save];
}
- (void)onSlide:(UISlider *)s { _valueLabel.text = [NSString stringWithFormat:@"%.2fx", s.value]; }
- (void)onReset:(id)s { _slider.value = 1.0f; _valueLabel.text = @"1.00x"; }
- (void)onCancel:(id)s { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)onSave:(id)s {
    [NSUserDefaults.standardUserDefaults setFloat:_slider.value forKey:kMVKeySpeed];
    [NSUserDefaults.standardUserDefaults synchronize];
    [self dismissViewControllerAnimated:YES completion:nil];
}
@end

typedef void (^MVTextSaveBlock)(NSString *text, NSString *token);
@interface MVTextPanel : UIViewController
@property (nonatomic, copy) NSString *panelTitle;
@property (nonatomic, copy) NSString *initialText;
@property (nonatomic, copy) NSString *initialToken;
@property (nonatomic, copy) MVTextSaveBlock onSave;
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) UITextField *tokenField;
@end
@implementation MVTextPanel
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
    BOOL hasToken = self.initialToken != nil;
    CGFloat w = MIN(360.0, self.view.bounds.size.width - 32.0);
    CGFloat h = MIN(hasToken ? 560.0 : 520.0, self.view.bounds.size.height - 40.0);
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake((self.view.bounds.size.width - w) / 2.0, (self.view.bounds.size.height - h) / 2.0, w, h)];
    card.backgroundColor = [UIColor colorWithWhite:0.98 alpha:1.0];
    card.layer.cornerRadius = 16.0;
    card.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    [self.view addSubview:card];
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(80, 14, w - 160, 32)];
    title.text = self.panelTitle; title.font = [UIFont boldSystemFontOfSize:21]; title.textAlignment = NSTextAlignmentCenter; title.textColor = UIColor.blackColor;
    [card addSubview:title];
    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
    cancel.frame = CGRectMake(14, 12, 64, 36); [cancel setTitle:@"取消" forState:UIControlStateNormal]; cancel.titleLabel.font = [UIFont systemFontOfSize:17];
    [cancel addTarget:self action:@selector(onCancel:) forControlEvents:UIControlEventTouchUpInside]; [card addSubview:cancel];
    UIButton *save = [UIButton buttonWithType:UIButtonTypeSystem];
    save.frame = CGRectMake(w - 78, 12, 64, 36); [save setTitle:@"保存" forState:UIControlStateNormal]; save.titleLabel.font = [UIFont systemFontOfSize:17];
    [save addTarget:self action:@selector(onSave:) forControlEvents:UIControlEventTouchUpInside]; [card addSubview:save];
    CGFloat tvY = 60.0;
    if (hasToken) {
        UILabel *tl = [[UILabel alloc] initWithFrame:CGRectMake(16, 56, w - 32, 22)];
        tl.text = @"DeepSeek Token"; tl.font = [UIFont boldSystemFontOfSize:15]; tl.textColor = UIColor.blackColor; [card addSubview:tl];
        self.tokenField = [[UITextField alloc] initWithFrame:CGRectMake(16, 80, w - 32, 38)];
        self.tokenField.borderStyle = UITextBorderStyleRoundedRect;
        self.tokenField.placeholder = @"输入 DeepSeek Token";
        self.tokenField.text = self.initialToken; self.tokenField.font = [UIFont systemFontOfSize:15];
        self.tokenField.autocapitalizationType = UITextAutocapitalizationTypeNone; self.tokenField.autocorrectionType = UITextAutocorrectionTypeNo;
        [card addSubview:self.tokenField];
        UILabel *pl = [[UILabel alloc] initWithFrame:CGRectMake(16, 128, w - 32, 22)];
        pl.text = @"人设"; pl.font = [UIFont boldSystemFontOfSize:15]; pl.textColor = UIColor.blackColor; [card addSubview:pl];
        tvY = 154.0;
    }
    self.textView = [[UITextView alloc] initWithFrame:CGRectMake(16, tvY, w - 32, h - tvY - 58.0)];
    self.textView.font = [UIFont systemFontOfSize:15];
    self.textView.backgroundColor = [UIColor colorWithWhite:0.94 alpha:1.0];
    self.textView.textColor = UIColor.blackColor; self.textView.layer.cornerRadius = 8.0;
    self.textView.textContainerInset = UIEdgeInsetsMake(8, 6, 8, 6);
    self.textView.text = self.initialText ?: @"";
    [card addSubview:self.textView];
}
- (void)onCancel:(id)s { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)onSave:(id)s {
    if (self.onSave) self.onSave(self.textView.text ?: @"", self.tokenField ? (self.tokenField.text ?: @"") : nil);
    [self dismissViewControllerAnimated:YES completion:nil];
}
@end

#pragma mark - 官方云端音色选择面板

@interface MVVoicePanel : UIViewController <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>
@property (nonatomic, strong) NSArray *groups;
@property (nonatomic, strong) NSArray *filtered;
@property (nonatomic, assign) NSInteger groupIndex;
@property (nonatomic, copy) NSString *searchText;
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, strong) UITextField *searchField;
@property (nonatomic, strong) UILabel *headerLabel;
@property (nonatomic, strong) UISegmentedControl *tabs;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UIView *card;
@end

@implementation MVVoicePanel
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
    CGFloat w = self.view.bounds.size.width - 16.0;
    CGFloat h = self.view.bounds.size.height - 40.0;
    self.card = [[UIView alloc] initWithFrame:CGRectMake(8.0, 20.0, w, h)];
    self.card.backgroundColor = [UIColor colorWithWhite:0.97 alpha:1.0];
    self.card.layer.cornerRadius = 16.0;
    self.card.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:self.card];

    UIButton *refresh = [UIButton buttonWithType:UIButtonTypeSystem];
    refresh.frame = CGRectMake(8, 8, 56, 34);
    [refresh setTitle:@"刷新" forState:UIControlStateNormal];
    refresh.titleLabel.font = [UIFont systemFontOfSize:16];
    [refresh addTarget:self action:@selector(onRefresh) forControlEvents:UIControlEventTouchUpInside];
    [self.card addSubview:refresh];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(70, 8, w - 140, 34)];
    title.text = @"选择音色";
    title.font = [UIFont boldSystemFontOfSize:20];
    title.textAlignment = NSTextAlignmentCenter;
    title.textColor = UIColor.blackColor;
    title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.card addSubview:title];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.frame = CGRectMake(w - 46, 6, 38, 38);
    [close setTitle:@"✕" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:20];
    [close setTitleColor:UIColor.grayColor forState:UIControlStateNormal];
    close.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [close addTarget:self action:@selector(onClose) forControlEvents:UIControlEventTouchUpInside];
    [self.card addSubview:close];

    self.searchField = [[UITextField alloc] initWithFrame:CGRectMake(12, 48, w - 24, 36)];
    self.searchField.backgroundColor = [UIColor colorWithWhite:0.90 alpha:1.0];
    self.searchField.layer.cornerRadius = 10.0;
    self.searchField.placeholder = @"搜索音色 / 分类";
    self.searchField.font = [UIFont systemFontOfSize:15];
    self.searchField.clearButtonMode = UITextFieldViewModeWhileEditing;
    self.searchField.returnKeyType = UIReturnKeySearch;
    self.searchField.delegate = self;
    self.searchField.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.searchField addTarget:self action:@selector(onSearchChanged) forControlEvents:UIControlEventEditingChanged];
    [self.card addSubview:self.searchField];

    self.headerLabel = [[UILabel alloc] initWithFrame:CGRectMake(14, 92, w - 28, 20)];
    self.headerLabel.font = [UIFont systemFontOfSize:12];
    self.headerLabel.textColor = UIColor.grayColor;
    self.headerLabel.text = @"正在加载官方音色…";
    self.headerLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.card addSubview:self.headerLabel];

    self.table = [[UITableView alloc] initWithFrame:CGRectMake(0, 118, w, h - 118 - 48) style:UITableViewStylePlain];
    self.table.backgroundColor = [UIColor clearColor];
    self.table.rowHeight = 60.0;
    self.table.dataSource = self;
    self.table.delegate = self;
    self.table.separatorInset = UIEdgeInsetsMake(0, 14, 0, 14);
    self.table.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];
    self.table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.card addSubview:self.table];

    self.tabs = [[UISegmentedControl alloc] initWithFrame:CGRectMake(12, h - 42, w - 24, 32)];
    self.tabs.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    [self.tabs addTarget:self action:@selector(onTabChanged) forControlEvents:UIControlEventValueChanged];
    [self.card addSubview:self.tabs];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.spinner.center = CGPointMake(w / 2.0, h / 2.0);
    self.spinner.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    [self.card addSubview:self.spinner];
    [self.spinner startAnimating];
    [self reloadGroups];
}
- (void)reloadGroups {
    [self.spinner startAnimating];
    self.headerLabel.text = @"正在加载官方音色…";
    __weak MVVoicePanel *weakSelf = self;
    [[MVSpeech shared] fetchVoiceGroupsWithCompletion:^(NSArray *groups, NSError *error) {
        [weakSelf.spinner stopAnimating];
        if (groups.count == 0) {
            // 云端音色服务不可用（如 403/断网）时，回退为系统本地中文音色列表，保证仍可选择音色、正常文字转语音
            NSMutableArray *localVoices = [NSMutableArray array];
            for (AVSpeechSynthesisVoice *lv in [[MVSpeech shared] chineseVoices]) {
                NSString *ident = lv.identifier ?: @"";
                if (ident.length == 0) continue;
                NSString *nm = lv.name.length ? lv.name : @"系统音色";
                NSString *lg = lv.language.length ? lv.language : @"zh-CN";
                [localVoices addObject:@{@"vid": [@"local:" stringByAppendingString:ident], @"name": nm,
                                         @"desc": [NSString stringWithFormat:@"系统本地音色 · %@", lg],
                                         @"available": @YES, @"local": @YES, @"identifier": ident}];
            }
            if (localVoices.count == 0) {
                weakSelf.headerLabel.text = [@"加载失败：" stringByAppendingString:error.localizedDescription ?: @"请检查网络"];
                return;
            }
            groups = @[@{@"name": @"系统音色（本地）", @"voices": localVoices}];
            weakSelf.groupIndex = 0;
        }
        weakSelf.groups = groups;
        [weakSelf.tabs removeAllSegments];
        NSInteger i = 0;
        for (NSDictionary *g in groups) {
            NSString *n = [g[@"name"] isKindOfClass:[NSString class]] ? g[@"name"] : @"音色";
            if ([n containsString:@"墨钥"]) n = [n stringByReplacingOccurrencesOfString:@"墨钥" withString:@"三剑客玩机"];
            [weakSelf.tabs insertSegmentWithTitle:n atIndex:i animated:NO];
            i++;
        }
        if (weakSelf.groupIndex >= (NSInteger)groups.count) weakSelf.groupIndex = 0;
        if (weakSelf.groupIndex < 0) weakSelf.groupIndex = 0;
        weakSelf.tabs.selectedSegmentIndex = weakSelf.groupIndex;
        [weakSelf applyFilter];
    }];
}
- (void)onRefresh { [self reloadGroups]; }
- (void)onClose { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)onTabChanged { self.groupIndex = self.tabs.selectedSegmentIndex; [self applyFilter]; }
- (void)onSearchChanged { self.searchText = self.searchField.text ?: @""; [self applyFilter]; }
- (BOOL)textFieldShouldReturn:(UITextField *)textField { [textField resignFirstResponder]; return YES; }
- (void)textFieldDidBeginEditing:(UITextField *)textField { self.table.contentInset = UIEdgeInsetsMake(0, 0, 260, 0); }
- (void)textFieldDidEndEditing:(UITextField *)textField { self.table.contentInset = UIEdgeInsetsZero; }
- (void)applyFilter {
    if (self.groups.count == 0) return;
    NSInteger idx = self.groupIndex;
    if (idx < 0 || idx >= (NSInteger)self.groups.count) idx = 0;
    NSDictionary *g = self.groups[idx];
    NSArray *voices = [g[@"voices"] isKindOfClass:[NSArray class]] ? g[@"voices"] : @[];
    NSString *q = [self.searchText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *v in voices) {
        if (![v isKindOfClass:[NSDictionary class]]) continue;
        NSString *name = [v[@"name"] isKindOfClass:[NSString class]] ? v[@"name"] : @"";
        NSString *desc = [v[@"desc"] isKindOfClass:[NSString class]] ? v[@"desc"] : @"";
        if (q.length > 0 && ![name.lowercaseString containsString:q] && ![desc.lowercaseString containsString:q]) continue;
        [out addObject:v];
    }
    self.filtered = out;
    NSString *gname = [g[@"name"] isKindOfClass:[NSString class]] ? g[@"name"] : @"音色";
    if ([gname containsString:@"墨钥"]) gname = [gname stringByReplacingOccurrencesOfString:@"墨钥" withString:@"三剑客玩机"];
    self.headerLabel.text = [NSString stringWithFormat:@"%@ · %lu 个 · 当前音色：%@", gname, (unsigned long)out.count, [[MVSpeech shared] currentVoiceName]];
    [self.table reloadData];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return (NSInteger)self.filtered.count; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"mvVoiceCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
    NSDictionary *v = self.filtered[(NSUInteger)indexPath.row];
    NSString *name = [v[@"name"] isKindOfClass:[NSString class]] ? v[@"name"] : @"未命名音色";
    NSString *desc = [v[@"desc"] isKindOfClass:[NSString class]] ? v[@"desc"] : @"";
    BOOL avail = [v[@"available"] isKindOfClass:[NSNumber class]] ? [v[@"available"] boolValue] : YES;
    cell.backgroundColor = [UIColor clearColor];
    cell.textLabel.text = name;
    cell.textLabel.font = [UIFont boldSystemFontOfSize:16];
    cell.textLabel.textColor = avail ? UIColor.blackColor : UIColor.grayColor;
    cell.detailTextLabel.text = avail ? desc : [NSString stringWithFormat:@"%@（暂不可用）", desc];
    cell.detailTextLabel.textColor = UIColor.grayColor;
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    NSString *vid = [v[@"vid"] isKindOfClass:[NSString class]] ? v[@"vid"] : @"";
    cell.accessoryType = [vid isEqualToString:[[MVSpeech shared] currentCloudVoiceID]] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *v = self.filtered[(NSUInteger)indexPath.row];
    BOOL avail = [v[@"available"] isKindOfClass:[NSNumber class]] ? [v[@"available"] boolValue] : YES;
    if (!avail) return;
    NSString *vid = [v[@"vid"] isKindOfClass:[NSString class]] ? v[@"vid"] : @"";
    NSString *name = [v[@"name"] isKindOfClass:[NSString class]] ? v[@"name"] : @"";
    NSString *desc = [v[@"desc"] isKindOfClass:[NSString class]] ? v[@"desc"] : @"";
    BOOL isLocal = [v[@"local"] boolValue] || [vid hasPrefix:@"local:"];
    if (isLocal) {
        NSString *ident = [vid hasPrefix:@"local:"] ? [vid substringFromIndex:6] : ([v[@"identifier"] isKindOfClass:[NSString class]] ? v[@"identifier"] : @"");
        if (ident.length == 0) return;
        [[MVSpeech shared] selectVoiceIdentifier:ident];
        NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
        [ud removeObjectForKey:@"com.moyao.cloud.voice.name"];
        [ud removeObjectForKey:@"com.moyao.cloud.voice.vid"];
        [ud synchronize];
        __weak MVVoicePanel *weakSelf = self;
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:name message:[NSString stringWithFormat:@"%@（当前为系统本地音色，云端音色服务恢复后可在刷新后切回）", desc] preferredStyle:UIAlertControllerStyleActionSheet];
        [sheet addAction:[UIAlertAction actionWithTitle:@"使用该音色" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [weakSelf dismissViewControllerAnimated:YES completion:nil];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"试听" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [[MVSpeech shared] speakLocalText:@"这是一段试听，音色效果就是这样。" rate:0.5f];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:sheet animated:YES completion:nil];
        return;
    }
    NSString *gname = @"";
    if (self.groupIndex >= 0 && self.groupIndex < (NSInteger)self.groups.count) {
        NSDictionary *g = self.groups[(NSUInteger)self.groupIndex];
        if ([g[@"name"] isKindOfClass:[NSString class]]) gname = g[@"name"];
    }
    if ([gname containsString:@"墨钥"]) gname = [gname stringByReplacingOccurrencesOfString:@"墨钥" withString:@"三剑客玩机"];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:name message:desc preferredStyle:UIAlertControllerStyleActionSheet];
    __weak MVVoicePanel *weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:@"选择并输入" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [[MVSpeech shared] selectCloudVoiceWithID:vid name:name desc:desc group:gname];
        [weakSelf dismissViewControllerAnimated:YES completion:^{
            Class oc = NSClassFromString(@"MVOverlay");
            id ov = [oc performSelector:@selector(shared)];
            [ov performSelector:@selector(onTap) withObject:nil afterDelay:0.4];
        }];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"试听" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [[MVSpeech shared] previewCloudVoiceWithID:vid];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"设定" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [[MVSpeech shared] selectCloudVoiceWithID:vid name:name desc:desc group:gname];
        [weakSelf applyFilter];
        [weakSelf dismissViewControllerAnimated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
}
@end

#pragma mark - 悬浮按钮
@interface MVOverlay : NSObject
@property (nonatomic, weak) UIButton *button;
@property (nonatomic, strong) NSArray<UIButton *> *quickButtons;
@property (nonatomic, assign) BOOL expanded;
@property (nonatomic, assign) CGFloat anchorY;
@property (nonatomic, assign) BOOL dockLeft;
+ (instancetype)shared;
- (void)attachIfNeeded;
@end
@implementation MVOverlay
+ (instancetype)shared { static MVOverlay *o; static dispatch_once_t once; dispatch_once(&once, ^{ o = [MVOverlay new]; }); return o; }
- (void)attachIfNeeded {
    UIWindow *win = MVKeyWindow(); if (!win) return;
    if (self.button && self.button.window == win) return;
    if (self.button) {
        NSLog(@"[SoulVoice] overlay reattach %@ -> %@", self.button.window, win);
        [self.button removeFromSuperview];
        self.button = nil;
        for (UIView *qb in self.quickButtons) [qb removeFromSuperview];
        self.quickButtons = nil;
        self.expanded = NO;
    }
    CGFloat w = win.bounds.size.width, h = win.bounds.size.height;
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.frame = CGRectMake(w - 46.0, h * 0.251, 56.0, 56.0);
    btn.layer.cornerRadius = 28.0;
    btn.backgroundColor = [UIColor colorWithRed:0.15 green:0.72 blue:0.38 alpha:0.96];
    btn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    btn.clipsToBounds = YES;
    UIView *e1 = [[UIView alloc] initWithFrame:CGRectMake(15, 23, 9, 9)];
    e1.backgroundColor = UIColor.whiteColor; e1.layer.cornerRadius = 4.5; e1.userInteractionEnabled = NO;
    UIView *e2 = [[UIView alloc] initWithFrame:CGRectMake(31, 23, 9, 9)];
    e2.backgroundColor = UIColor.whiteColor; e2.layer.cornerRadius = 4.5; e2.userInteractionEnabled = NO;
    [btn addSubview:e1]; [btn addSubview:e2];
    UITapGestureRecognizer *st = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onBubbleSingleTap)];
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onBubbleLongPress:)];
    lp.minimumPressDuration = 0.55;
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onBubblePan:)];
    pan.maximumNumberOfTouches = 1;
    [btn addGestureRecognizer:st]; [btn addGestureRecognizer:lp]; [btn addGestureRecognizer:pan];
    [win addSubview:btn]; self.button = btn; gMVHostWindow = win;
    [MVLicense setHostWindow:win];
    self.dockLeft = NO;
    self.expanded = NO;
    self.anchorY = h * 0.251;
    NSArray *titles = @[@"音色", @"语速", @"拼接", @"人设", @"状态"];
    NSArray *sels = @[@"onQuickVoice", @"onQuickSpeed", @"onQuickSplice", @"onQuickPersona", @"onQuickStatus"];
    NSMutableArray *arr = [NSMutableArray array];
    for (NSUInteger i = 0; i < titles.count; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(0, 0, 38.0, 38.0);
        b.layer.cornerRadius = 19.0;
        b.backgroundColor = [UIColor colorWithWhite:0.12 alpha:0.96];
        [b setTitle:titles[i] forState:UIControlStateNormal];
        [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont boldSystemFontOfSize:12.5];
        b.titleLabel.adjustsFontSizeToFitWidth = YES;
        b.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        b.hidden = YES; b.alpha = 0.0;
        [b addTarget:self action:NSSelectorFromString(sels[i]) forControlEvents:UIControlEventTouchUpInside];
        [win addSubview:b];
        [arr addObject:b];
    }
    self.quickButtons = arr;
    [self applyMenuLayoutAnimated:NO];
}
- (CGRect)dockedBubbleFrameForWidth:(CGFloat)w height:(CGFloat)h {
    CGFloat bx = self.dockLeft ? -28.0 : (w - 28.0);
    CGFloat by = self.anchorY;
    if (by < 44.0) by = 44.0;
    CGFloat maxY = h * 0.767 - 68.0;
    if (by > maxY) by = maxY;
    self.anchorY = by;
    return CGRectMake(bx, by, 56.0, 56.0);
}
- (CGRect)expandedBubbleFrameForWidth:(CGFloat)w height:(CGFloat)h {
    CGFloat bx = self.dockLeft ? -10.0 : (w - 46.0);
    CGFloat by = self.anchorY;
    if (by < 44.0) by = 44.0;
    // 展开后下方要容纳 5 个 38pt 按钮（中心间距 44pt，首项中心在气泡中心下 55pt）
    CGFloat maxY = h * 0.767 - 68.0;
    CGFloat fit = h - 294.0;
    if (fit < maxY) maxY = fit;
    if (by > maxY) by = maxY;
    self.anchorY = by;
    return CGRectMake(bx, by, 56.0, 56.0);
}
- (void)layoutQuickButtonsAround:(CGPoint)bc {
    // 5 个 38pt 小圆钮竖直排在气泡正下方：中心 (bc.x, bc.y + 55 + i*44)
    for (NSUInteger i = 0; i < self.quickButtons.count; i++) {
        UIButton *b = self.quickButtons[i];
        b.transform = CGAffineTransformIdentity;
        CGPoint c = CGPointMake(bc.x, bc.y + 55.0 + 44.0 * (CGFloat)i);
        b.frame = CGRectMake(c.x - 19.0, c.y - 19.0, 38.0, 38.0);
    }
}
- (void)applyMenuLayoutAnimated:(BOOL)animated {
    UIWindow *win = self.button.window ?: gMVHostWindow; if (!win) return;
    CGFloat w = win.bounds.size.width, h = win.bounds.size.height;
    CGRect dockFrame = [self dockedBubbleFrameForWidth:w height:h];
    CGRect expFrame = [self expandedBubbleFrameForWidth:w height:h];
    CGPoint expCenter = CGPointMake(CGRectGetMidX(expFrame), CGRectGetMidY(expFrame));
    BOOL exp = self.expanded;
    if (!animated) {
        self.button.transform = CGAffineTransformIdentity;
        self.button.frame = exp ? expFrame : dockFrame;
        [self layoutQuickButtonsAround:expCenter];
        for (UIButton *b in self.quickButtons) { b.alpha = exp ? 1.0 : 0.0; b.hidden = !exp; }
        return;
    }
    self.button.transform = CGAffineTransformIdentity;
    if (exp) {
        // 气泡从半隐藏状态滑入（半隐藏 → 完整显示），弹簧过渡
        [self.button.layer removeAllAnimations];
        [UIView animateWithDuration:0.38 delay:0 usingSpringWithDamping:0.72 initialSpringVelocity:0.4 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction animations:^{
            self.button.frame = expFrame;
        } completion:nil];
        // 小按钮沿气泡正下方依次弹出（轻微错峰）
        CGPoint origin = self.button.center;
        for (NSUInteger i = 0; i < self.quickButtons.count; i++) {
            UIButton *b = self.quickButtons[i];
            [b.layer removeAllAnimations];
            b.hidden = NO;
            b.transform = CGAffineTransformIdentity;
            b.center = origin;
            b.alpha = 0.0;
            b.transform = CGAffineTransformMakeScale(0.25, 0.25);
            CGPoint target = CGPointMake(expCenter.x, expCenter.y + 55.0 + 44.0 * (CGFloat)i);
            NSTimeInterval delay = 0.028 * (NSTimeInterval)i;
            [UIView animateWithDuration:0.42 delay:delay usingSpringWithDamping:0.66 initialSpringVelocity:0.6 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction animations:^{
                b.center = target;
                b.alpha = 1.0;
                b.transform = CGAffineTransformIdentity;
            } completion:nil];
        }
    } else {
        // 回收：快捷按钮弹簧收拢回气泡中心，气泡同时弹簧滑回边缘半隐藏
        [self.button.layer removeAllAnimations];
        [UIView animateWithDuration:0.34 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0.2 options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionAllowUserInteraction animations:^{
            self.button.frame = dockFrame;
        } completion:nil];
        [UIView animateWithDuration:0.28 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0.3 options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionAllowUserInteraction animations:^{
            for (UIButton *b in self.quickButtons) {
                [b.layer removeAllAnimations];
                b.center = expCenter;
                b.transform = CGAffineTransformMakeScale(0.18, 0.18);
                b.alpha = 0.0;
            }
        } completion:^(BOOL finished) {
            if (!self.expanded) {
                [self layoutQuickButtonsAround:expCenter];
                for (UIButton *b in self.quickButtons) { b.hidden = YES; b.transform = CGAffineTransformIdentity; }
                self.button.transform = CGAffineTransformIdentity;
                self.button.frame = dockFrame;
            }
        }];
    }
}
- (void)collapseThenPresent:(void (^)(void))present {
    if (self.expanded) {
        self.expanded = NO;
        [self applyMenuLayoutAnimated:YES];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), present);
    } else {
        present();
    }
}
- (void)onQuickVoice { [self collapseThenPresent:^{ [self presentVoicePicker]; }]; }
- (void)onQuickSpeed { [self collapseThenPresent:^{ [self presentSpeedPanel]; }]; }
- (void)onQuickSplice { [self collapseThenPresent:^{ [self presentSplicePanel]; }]; }
- (void)onQuickPersona { [self collapseThenPresent:^{ [self presentPersonaPanel]; }]; }
- (void)onQuickStatus { [self collapseThenPresent:^{ [self presentStatusPanel]; }]; }
- (void)onBubbleSingleTap { [self toggleExpanded]; }
- (void)onBubbleLongPress:(UILongPressGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) [self onTap];
}
- (void)onBubblePan:(UIPanGestureRecognizer *)g {
    UIWindow *win = self.button.window ?: gMVHostWindow; if (!win) return;
    if (g.state == UIGestureRecognizerStateBegan) {
        if (self.expanded) {
            self.expanded = NO;
            for (UIButton *b in self.quickButtons) { b.hidden = YES; b.alpha = 0.0; b.transform = CGAffineTransformIdentity; }
        }
        [self.button.layer removeAllAnimations];
        [UIView animateWithDuration:0.16 animations:^{
            self.button.transform = CGAffineTransformMakeScale(1.06, 1.06);
        }];
    } else if (g.state == UIGestureRecognizerStateChanged) {
        CGPoint t = [g translationInView:win];
        CGPoint c = CGPointMake(self.button.center.x + t.x, self.button.center.y + t.y);
        CGFloat w = win.bounds.size.width, h = win.bounds.size.height;
        if (c.x < 18.0) c.x = 18.0;
        if (c.x > w - 18.0) c.x = w - 18.0;
        if (c.y < 58.0) c.y = 58.0;
        if (c.y > h * 0.767 - 40.0) c.y = h * 0.767 - 40.0;
        self.button.center = c;
        [g setTranslation:CGPointZero inView:win];
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled || g.state == UIGestureRecognizerStateFailed) {
        CGFloat w = win.bounds.size.width, h = win.bounds.size.height;
        CGPoint c = self.button.center;
        CGPoint v = [g velocityInView:win];
        if (fabs(v.x) > 260.0) self.dockLeft = (v.x < 0);
        else self.dockLeft = (c.x < w / 2.0);
        self.anchorY = c.y - 28.0;
        CGFloat maxY = h * 0.767 - 68.0;
        if (self.anchorY < 44.0) self.anchorY = 44.0;
        if (self.anchorY > maxY) self.anchorY = maxY;
        // 吸附到最近一侧并半隐藏
        CGPoint targetCenter = CGPointMake(self.dockLeft ? 0.0 : w, self.anchorY + 28.0);
        // 隐藏的快捷按钮同步到新位置
        CGRect expFrame = [self expandedBubbleFrameForWidth:w height:h];
        [self layoutQuickButtonsAround:CGPointMake(CGRectGetMidX(expFrame), CGRectGetMidY(expFrame))];
        for (UIButton *b in self.quickButtons) { b.hidden = YES; b.alpha = 0.0; }
        CGFloat iv = v.x / 1000.0;
        if (iv > 2.0) iv = 2.0;
        if (iv < -2.0) iv = -2.0;
        [self.button.layer removeAllAnimations];
        [UIView animateWithDuration:0.5 delay:0 usingSpringWithDamping:0.84 initialSpringVelocity:iv options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction animations:^{
            self.button.center = targetCenter;
            self.button.transform = CGAffineTransformIdentity;
        } completion:nil];
    }
}
- (void)toggleExpanded {
    self.expanded = !self.expanded;
    [self applyMenuLayoutAnimated:YES];
}
- (void)presentPluginMenu {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"插件菜单" message:nil preferredStyle:UIAlertControllerStyleAlert];
    __weak MVOverlay *weakSelf = self;
    [ac addAction:[UIAlertAction actionWithTitle:@"修改触发文字" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [weakSelf presentTriggerEditor]; });
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"激活 / 更换卡密" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[MVLicense shared] presentActivationAlertWithMessage:@"请输入卡密进行激活或更换（更换后本机将绑定新卡密，原卡密仍占用本机绑定）" prefill:[[MVLicense shared] cardCode]];
        });
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"清除历史" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [weakSelf clearHistory];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    [MVTopVC() presentViewController:ac animated:YES completion:nil];
}
- (void)presentVoicePicker {
    MVVoicePanel *p = [MVVoicePanel new];
    p.modalPresentationStyle = UIModalPresentationOverFullScreen;
    [MVTopVC() presentViewController:p animated:YES completion:nil];
}
- (void)presentSpeedPanel {
    MVSpeedPanel *p = [MVSpeedPanel new];
    p.modalPresentationStyle = UIModalPresentationOverFullScreen;
    [MVTopVC() presentViewController:p animated:YES completion:nil];
}
- (void)presentSplicePanel {
    MVTextPanel *p = [MVTextPanel new];
    p.panelTitle = @"拼接文本";
    NSString *saved = [NSUserDefaults.standardUserDefaults objectForKey:kMVKeySplice];
    p.initialText = saved ?: MVDefaultSpliceText();
    p.initialToken = nil;
    p.onSave = ^(NSString *text, NSString *token) {
        [NSUserDefaults.standardUserDefaults setObject:text forKey:kMVKeySplice];
        [NSUserDefaults.standardUserDefaults synchronize];
    };
    p.modalPresentationStyle = UIModalPresentationOverFullScreen;
    [MVTopVC() presentViewController:p animated:YES completion:nil];
}
- (void)presentPersonaPanel {
    MVTextPanel *p = [MVTextPanel new];
    p.panelTitle = @"人设";
    NSString *savedText = [NSUserDefaults.standardUserDefaults objectForKey:kMVKeyPersona];
    NSString *savedToken = [NSUserDefaults.standardUserDefaults objectForKey:kMVKeyToken];
    p.initialText = savedText ?: MVDefaultPersona();
    p.initialToken = savedToken ?: @"";
    p.onSave = ^(NSString *text, NSString *token) {
        [NSUserDefaults.standardUserDefaults setObject:text forKey:kMVKeyPersona];
        [NSUserDefaults.standardUserDefaults setObject:(token ?: @"") forKey:kMVKeyToken];
        [NSUserDefaults.standardUserDefaults synchronize];
    };
    p.modalPresentationStyle = UIModalPresentationOverFullScreen;
    [MVTopVC() presentViewController:p animated:YES completion:nil];
}
- (void)clearHistory {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *tmp = NSTemporaryDirectory();
    NSArray *items = [fm contentsOfDirectoryAtPath:tmp error:nil];
    for (NSString *f in items) if ([f hasPrefix:@"movoice-"]) [fm removeItemAtPath:[tmp stringByAppendingPathComponent:f] error:nil];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:kMVArmed];
    [NSUserDefaults.standardUserDefaults synchronize];
    [self toast:@"已清除历史语音缓存"];
}
- (void)presentTriggerEditor {
    NSString *prefix = [NSUserDefaults.standardUserDefaults stringForKey:kMVKeyPrefix] ?: @"yy";
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"修改触发文字" message:@"设置聊天中使用的触发前缀" preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.text = prefix; tf.placeholder = @"默认 yy"; }];
    __weak MVOverlay *weakSelf = self;
    [ac addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *s = [ac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (s.length == 0) s = @"yy";
        [NSUserDefaults.standardUserDefaults setObject:s forKey:kMVKeyPrefix];
        [NSUserDefaults.standardUserDefaults synchronize];
        [weakSelf toast:[NSString stringWithFormat:@"触发文字已保存：%@", s]];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [MVTopVC() presentViewController:ac animated:YES completion:nil];
}
- (void)presentStatusPanel {
    NSString *vname = [[MVSpeech shared] currentVoiceName] ?: @"默认";
    NSString *prefix = [NSUserDefaults.standardUserDefaults stringForKey:kMVKeyPrefix] ?: @"yy";
    NSString *token = [NSUserDefaults.standardUserDefaults objectForKey:kMVKeyToken] ?: @"";
    NSString *persona = [NSUserDefaults.standardUserDefaults objectForKey:kMVKeyPersona] ?: MVDefaultPersona();
    NSString *licStatus = [[MVLicense shared] statusText];
    NSString *msg = [NSString stringWithFormat:@"当前音色：%@\n语速：%.2fx\n触发文字：%@\nDeepSeek Token：%@\n人设：%lu 字\n卡密：%@\n联系方式土豆🥔：haikou9", vname, MVStoredSpeed(), prefix, token.length ? @"已填写" : @"未填写", (unsigned long)persona.length, licStatus];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"状态" message:msg preferredStyle:UIAlertControllerStyleAlert];
    __weak MVOverlay *weakSelf = self;
    [ac addAction:[UIAlertAction actionWithTitle:@"修改触发文字" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [weakSelf presentTriggerEditor]; });
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"激活 / 更换卡密" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[MVLicense shared] presentActivationAlertWithMessage:@"请输入卡密进行激活或更换（更换后本机将绑定新卡密，原卡密仍占用本机绑定）" prefill:[[MVLicense shared] cardCode]];
        });
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"清除历史" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [weakSelf clearHistory];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    [MVTopVC() presentViewController:ac animated:YES completion:nil];
}
- (void)toast:(NSString *)msg {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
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
        if (![[MVLicense shared] gateOrPromptWithFallback:nil]) return;
        [[MVSpeech shared] prepareM4AForText:text rate:0.5f completion:^(NSURL *url, NSError *err) {
            if (!url) { [weakSelf toast:err.localizedDescription ?: @"合成失败"]; return; }
            [NSUserDefaults.standardUserDefaults setObject:url.path forKey:kMVArmed];
            [NSUserDefaults.standardUserDefaults synchronize];
            [weakSelf toast:@"已就绪：现在去聊天页录一条语音并发送，发出的会是你输入的文字。"];
        }];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"音色" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [weakSelf presentVoicePicker]; });
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"语速" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [weakSelf presentSpeedPanel]; });
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"人设" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [weakSelf presentPersonaPanel]; });
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"状态" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [weakSelf presentStatusPanel]; });
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [MVTopVC() presentViewController:ac animated:YES completion:nil];
}
@end

%hook AVAudioRecorder
- (id)initWithURL:(NSURL *)url settings:(NSDictionary *)settings error:(NSError **)outError {
    id r = %orig;
    if (r) {
        NSString *ext = url.pathExtension.lowercaseString ?: @"";
        NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
        if (ext.length) [d setObject:ext forKey:@"com.moyao.nativefmt.ext"];
        id sr = settings[AVSampleRateKey]; if (sr) [d setDouble:[sr doubleValue] forKey:@"com.moyao.nativefmt.rate"];
        id ch = settings[AVNumberOfChannelsKey]; if (ch) [d setInteger:[ch integerValue] forKey:@"com.moyao.nativefmt.channels"];
        id br = settings[AVEncoderBitRateKey]; if (br) [d setInteger:[br integerValue] forKey:@"com.moyao.nativefmt.bitrate"];
        [d synchronize];
        NSLog(@"[SoulVoice] AVAudioRecorder init url=%@ ext=%@ settings=%@", url.lastPathComponent, ext, settings);
    }
    return r;
}
%end

#pragma mark - 触发词自动转语音发送（SOPrivateChatViewController）

static NSMutableDictionary<NSString *, NSValue *> *gOrigTrigMap;
static IMP MVTrigOrig(SEL cmd) {
    NSValue *v = gOrigTrigMap[NSStringFromSelector(cmd)];
    return v ? (IMP)v.pointerValue : NULL;
}
static NSString *MVTrigPrefix(void) {
    NSString *p = [NSUserDefaults.standardUserDefaults stringForKey:kMVKeyPrefix];
    if (![p isKindOfClass:[NSString class]] || p.length == 0) p = @"11";
    return p;
}
static NSString *MVStripTriggerText(NSString *text) {
    if (![text isKindOfClass:[NSString class]]) return nil;
    NSString *prefix = MVTrigPrefix();
    if (prefix.length == 0 || ![text hasPrefix:prefix]) return nil;
    NSString *body = [text substringFromIndex:prefix.length];
    body = [body stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return body.length ? body : nil;
}
static double MVTrigDurationMs(NSString *path) {
    AudioFileID af = NULL;
    if (AudioFileOpenURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], kAudioFileReadPermission, 0, &af) == noErr && af) {
        UInt64 packets = 0; UInt32 psz = sizeof(packets);
        AudioStreamBasicDescription f = {0}; UInt32 fsz = sizeof(f);
        if (AudioFileGetProperty(af, kAudioFilePropertyAudioDataPacketCount, &psz, &packets) == noErr &&
            AudioFileGetProperty(af, kAudioFilePropertyDataFormat, &fsz, &f) == noErr &&
            f.mSampleRate > 0 && f.mFramesPerPacket > 0 && packets > 0) {
            AudioFileClose(af);
            return (double)packets * f.mFramesPerPacket / f.mSampleRate * 1000.0;
        }
        AudioFileClose(af);
    }
    AVURLAsset *a = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:path] options:nil];
    double d = CMTimeGetSeconds(a.duration);
    return (d > 0 && d < 3600) ? d * 1000.0 : 1000.0;
}
static void MVSendTriggeredVoice(id vc, NSString *body, void (^fallback)(void)) {
    NSLog(@"[SoulVoice] trigger matched text=%@ vc=%@", body, NSStringFromClass([vc class]));
    if (![[MVLicense shared] gateOrPromptWithFallback:fallback]) {
        NSLog(@"[SoulVoice] trigger blocked: license inactive, fallback to plain text");
        if (fallback) dispatch_async(dispatch_get_main_queue(), fallback);
        return;
    }
    [[MVSpeech shared] prepareNativeVoiceForText:body rate:0.5f completion:^(NSURL *url, NSError *err) {
        if (!url) {
            NSLog(@"[SoulVoice] trigger TTS failed: %@", err.localizedDescription);
            if (fallback) dispatch_async(dispatch_get_main_queue(), fallback);
            return;
        }
        long long dur = (long long)llround(MVTrigDurationMs(url.path) / 1000.0);
        if (dur < 1) dur = 1;
        dispatch_async(dispatch_get_main_queue(), ^{
            SEL sendSel = NSSelectorFromString(@"sendAudioMessageByLocalUrl:duration:audioText:");
            if ([vc respondsToSelector:sendSel]) {
                NSLog(@"[SoulVoice] trigger voice send path=%@ dur=%llds audioText=%@", url.path, dur, body);
                ((void (*)(id, SEL, id, long long, id))objc_msgSend)(vc, sendSel, url.path, dur, body);
            } else {
                NSLog(@"[SoulVoice] sendAudioMessageByLocalUrl not available on %@", NSStringFromClass([vc class]));
                if (fallback) fallback();
            }
        });
    }];
}
static id MVTrig_text1(id self, SEL _cmd, id text) {
    NSString *body = MVStripTriggerText(text);
    if (body) {
        void (^fb)(void) = ^{ IMP o = MVTrigOrig(_cmd); if (o) ((id (*)(id, SEL, id))o)(self, _cmd, text); };
        MVSendTriggeredVoice(self, body, fb);
        return nil;
    }
    IMP o = MVTrigOrig(_cmd);
    return o ? ((id (*)(id, SEL, id))o)(self, _cmd, text) : nil;
}
static id MVTrig_text4(id self, SEL _cmd, id text, id checkText, BOOL keyb, id extMap) {
    NSString *body = MVStripTriggerText(text);
    if (body) {
        void (^fb)(void) = ^{ IMP o = MVTrigOrig(_cmd); if (o) ((id (*)(id, SEL, id, id, BOOL, id))o)(self, _cmd, text, checkText, keyb, extMap); };
        MVSendTriggeredVoice(self, body, fb);
        return nil;
    }
    IMP o = MVTrigOrig(_cmd);
    return o ? ((id (*)(id, SEL, id, id, BOOL, id))o)(self, _cmd, text, checkText, keyb, extMap) : nil;
}
static id MVTrig_text5b(id self, SEL _cmd, id text, id checkText, BOOL keyb, id extMap, id block) {
    NSString *body = MVStripTriggerText(text);
    if (body) {
        void (^fb)(void) = ^{ IMP o = MVTrigOrig(_cmd); if (o) ((id (*)(id, SEL, id, id, BOOL, id, id))o)(self, _cmd, text, checkText, keyb, extMap, block); };
        MVSendTriggeredVoice(self, body, fb);
        return nil;
    }
    IMP o = MVTrigOrig(_cmd);
    return o ? ((id (*)(id, SEL, id, id, BOOL, id, id))o)(self, _cmd, text, checkText, keyb, extMap, block) : nil;
}
static id MVTrig_textSens(id self, SEL _cmd, id text, long long senstive, id to, BOOL keyb, id extMap) {
    NSString *body = MVStripTriggerText(text);
    if (body) {
        void (^fb)(void) = ^{ IMP o = MVTrigOrig(_cmd); if (o) ((id (*)(id, SEL, id, long long, id, BOOL, id))o)(self, _cmd, text, senstive, to, keyb, extMap); };
        MVSendTriggeredVoice(self, body, fb);
        return nil;
    }
    IMP o = MVTrigOrig(_cmd);
    return o ? ((id (*)(id, SEL, id, long long, id, BOOL, id))o)(self, _cmd, text, senstive, to, keyb, extMap) : nil;
}
static void MVInstallTriggerHooks(void) {
    gOrigTrigMap = [NSMutableDictionary dictionary];
    Class cls = NSClassFromString(@"SOPrivateChatViewController");
    if (!cls) { NSLog(@"[SoulVoice] trigger: SOPrivateChatViewController not found"); return; }
    struct { const char *sel; IMP fn; } items[] = {
        {"sendText:", (IMP)MVTrig_text1},
        {"sendTextIMMessage:", (IMP)MVTrig_text1},
        {"sendTextIMMessage:checkText:isKeyBoardInput:extMap:", (IMP)MVTrig_text4},
        {"sendTextIMMessage:checkText:isKeyBoardInput:extMap:acceptedBlock:", (IMP)MVTrig_text5b},
        {"sendTextMessage:senstive:to:isKeyBoardInput:extMap:", (IMP)MVTrig_textSens},
    };
    for (unsigned i = 0; i < sizeof(items)/sizeof(items[0]); i++) {
        SEL s = sel_registerName(items[i].sel);
        Method m = class_getInstanceMethod(cls, s);
        if (!m) { NSLog(@"[SoulVoice] trigger hook not found: %s", items[i].sel); continue; }
        const char *enc = method_getTypeEncoding(m);
        IMP old = method_setImplementation(m, items[i].fn);
        gOrigTrigMap[NSStringFromSelector(s)] = [NSValue valueWithPointer:(void *)old];
        NSLog(@"[SoulVoice] trigger hook %s enc=%s installed", items[i].sel, enc ?: "?");
    }
}

%hook UIViewController
- (void)viewDidAppear:(BOOL)animated { %orig; dispatch_async(dispatch_get_main_queue(), ^{ [[MVOverlay shared] attachIfNeeded]; }); }
%end

%ctor {
    NSLog(@"[SoulVoice] loaded in %@", NSBundle.mainBundle.bundleIdentifier);
    [NSUserDefaults.standardUserDefaults registerDefaults:@{kMVKeyPrefix: @"11"}];
    // 重活放到启动完成之后，避免 scene-create watchdog（CPU 时间 3.3s 上限）
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MVInstallHooks();
        MVInstallTriggerHooks();
        NSLog(@"[SoulVoice] hooks installed (deferred)");
    });
}

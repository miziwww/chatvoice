#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <time.h>
#include <stdlib.h>
#import "MVLicense.h"

// 三剑客玩机 · 陌陌语音卡密授权层（0.2.0）
// 不再拦截整个陌陌 App。陌陌保持正常使用；仅对陌陌语音插件（MoAudio）的功能做授权：
//   1) 触发词：未激活/过期时 MoAudio 的触发前缀被临时替换为不可匹配的哨兵，不会转语音（按普通文字发送）；
//      同时我们的发送钩子检测到用户输入了真实触发前缀时弹出卡密激活窗口；
//   2) 悬浮球/语音面板：未激活/过期时点击悬浮球只弹激活窗口，不打开语音面板。
// 激活成功后自动恢复触发前缀与全部语音功能。

// ---------------------------------------------------------------- MoAudio 运行时定位
typedef NSString *(*MAPrefixFn)(void);
static MAPrefixFn gMoPrefixFn = NULL;
static char *gMoBase = NULL;
static ptrdiff_t gPrefixSlot = 0;
static NSString *gRealPrefix = nil;
static NSString *gSentinel = nil;
#ifdef __cplusplus
extern "C" {
#endif
extern void objc_storeStrong(id __strong *location, id obj);
#ifdef __cplusplus
}
#endif

static inline id MVSlotGet(char *base, ptrdiff_t off) {
    void *addr = (void *)(base + off);
    return (__bridge id)(*(void **)addr);
}

static inline void MVSlotSet(char *base, ptrdiff_t off, id obj) {
    objc_storeStrong((__strong id *)(void *)(base + off), obj);
}
static BOOL gLastActive = NO;
static time_t gLastPrompt = 0;
static time_t gLastVerify = 0;
static int gScanTicks = 0;

static void *MVFindMoAudioHandle(void) {
    // 1) 直接按常见路径找已加载的 dylib
    const char *cands[] = {
        "/Library/MobileSubstrate/DynamicLibraries/FLmomoapilite.dylib",
        "/var/jb/Library/MobileSubstrate/DynamicLibraries/FLmomoapilite.dylib",
        "/var/containers/Bundle/tweaksupport/Library/MobileSubstrate/DynamicLibraries/FLmomoapilite.dylib",
        "/Library/MobileSubstrate/DynamicLibraries/momoapilite.dylib",
        "/var/jb/Library/MobileSubstrate/DynamicLibraries/momoapilite.dylib",
    };
    for (size_t i = 0; i < sizeof(cands) / sizeof(cands[0]); i++) {
        void *h = dlopen(cands[i], RTLD_LAZY | RTLD_NOLOAD);
        if (h) return h;
    }
    // 2) 枚举已加载镜像
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *name = _dyld_get_image_name(i);
        if (name && strstr(name, "momoapilite")) {
            void *h = dlopen(name, RTLD_LAZY | RTLD_NOLOAD);
            if (h) return h;
        }
    }
    return NULL;
}

static void MVGuardInitMoPrefix(void) {
    if (gPrefixSlot) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gSentinel = [NSString stringWithFormat:@"\u200bSJK\u2064%08x", (unsigned)arc4random()];
    });
    void *handle = MVFindMoAudioHandle();
    void *sym = NULL;
    if (handle) sym = dlsym(handle, "_MATriggerPrefix");
    if (!sym) sym = dlsym(RTLD_DEFAULT, "_MATriggerPrefix");
    if (!sym) return;
    Dl_info info;
    if (!dladdr(sym, &info) || !info.dli_fbase) return;
    gMoBase = (char *)info.dli_fbase;
    gMoPrefixFn = (MAPrefixFn)sym;
    NSString *cur = gMoPrefixFn ? gMoPrefixFn() : nil;
    if ([cur isKindOfClass:[NSString class]] && cur.length) gRealPrefix = [cur copy];
    // 不同打包方案（rootful / rootless / roothide）的 MoAudio 数据段偏移不同，运行时按值匹配
    const ptrdiff_t cands[] = { 0xc3de8, 0xc1f78, 0xc1f98 };
    for (size_t i = 0; i < sizeof(cands) / sizeof(cands[0]); i++) {
        @try {
            id val = MVSlotGet(gMoBase, cands[i]);
            if (val == cur || (val && [val isKindOfClass:[NSString class]] && cur && [val isEqualToString:cur])) {
                gPrefixSlot = cands[i];
                break;
            }
        } @catch (__unused NSException *e) { }
    }
    if (!gPrefixSlot) {
        for (size_t i = 0; i < sizeof(cands) / sizeof(cands[0]); i++) {
            @try {
                id val = MVSlotGet(gMoBase, cands[i]);
                if (val && [val isKindOfClass:[NSString class]]) { gPrefixSlot = cands[i]; break; }
            } @catch (__unused NSException *e) { }
        }
    }
    NSLog(@"[MomoLicense] MoAudio base=%p slot=0x%lx prefix=%@", gMoBase, (long)gPrefixSlot, gRealPrefix);
}

// ---------------------------------------------------------------- 授权提示
static void MVGuardPrompt(void) {
    time_t now = time(NULL);
    if (now - gLastPrompt < 2) return;
    gLastPrompt = now;
    MVLicense *lic = [MVLicense shared];
    NSString *msg;
    if ([lic isActive]) return;
    if (lic.cardCode.length > 0) {
        msg = [NSString stringWithFormat:@"卡密已过期或已失效（%@），请输入新卡密激活。\n一卡一机 · 首次激活开始计时 · 触发词暂时按普通文字发送。\n联系方式 QQ：909211005", lic.cardCode];
    } else {
        msg = @"尚未激活卡密：触发词暂时按普通文字发送，悬浮球语音面板暂不可用。\n请输入卡密激活后使用陌陌语音。一卡一机 · 首次激活开始计时。\n联系方式 QQ：909211005";
    }
    [lic presentActivationAlertWithMessage:msg prefill:lic.cardCode];
}

// ---------------------------------------------------------------- 状态同步（前缀哨兵 + 校验）
static void MVGuardSyncState(BOOL allowVerify) {
    MVGuardInitMoPrefix();
    MVLicense *lic = [MVLicense shared];
    BOOL active = [lic isActive];
    if (gPrefixSlot && gMoBase) {
        @try {
            id cur = MVSlotGet(gMoBase, gPrefixSlot);
            if (!active) {
                if ([cur isKindOfClass:[NSString class]] && ((NSString *)cur).length && cur != gSentinel) {
                    if (gRealPrefix.length == 0) gRealPrefix = [cur copy];
                }
                if (gRealPrefix.length > 0 && cur != gSentinel) {
                    // 用 ARC 的强引用语义替换 MoAudio 的触发前缀全局缓存
                    MVSlotSet(gMoBase, gPrefixSlot, gSentinel);
                    NSLog(@"[MomoLicense] trigger prefix -> sentinel (inactive)");
                }
            } else {
                if (cur != gSentinel && [cur isKindOfClass:[NSString class]] && ((NSString *)cur).length) {
                    gRealPrefix = [cur copy];
                } else if (gRealPrefix.length > 0 && cur != gRealPrefix) {
                    MVSlotSet(gMoBase, gPrefixSlot, gRealPrefix);
                    NSLog(@"[MomoLicense] trigger prefix restored (%@)", gRealPrefix);
                }
            }
        } @catch (__unused NSException *e) { }
    }
    gLastActive = active;
    if (allowVerify && active) {
        time_t now = time(NULL);
        if (now - gLastVerify > 120) {
            gLastVerify = now;
            [lic refreshWithCompletion:^(BOOL ok, NSString *message) {
                if (!ok) {
                    NSLog(@"[MomoLicense] verify failed: %@", message);
                    dispatch_async(dispatch_get_main_queue(), ^{ MVGuardSyncState(NO); });
                }
            }];
        }
    }
}

// ---------------------------------------------------------------- Momo 发送方法守卫（与 MoAudio 钩子顺序无关）
static NSMutableDictionary *gOrigByMethod = nil; // NSValue(Method) -> NSValue(IMP)
static NSMutableDictionary *gHookedMethods = nil; // NSValue(Method) -> @YES

static IMP MVOrigFor(id self, SEL _cmd) {
    Method m = class_getInstanceMethod(object_getClass(self), _cmd);
    if (!m) return NULL;
    NSValue *v = gOrigByMethod[[NSValue valueWithPointer:m]];
    return v ? (IMP)[v pointerValue] : NULL;
}

static id MVGuard_HandleSend(id self, SEL _cmd, id arg) {
    MVGuardSyncState(NO);
    MVLicense *lic = [MVLicense shared];
    BOOL active = [lic isActive];
    if (!active && [arg isKindOfClass:[NSString class]]) {
        NSString *text = (NSString *)arg;
        NSString *prefix = gRealPrefix;
        if (prefix.length > 0 && [text hasPrefix:prefix]) {
            NSLog(@"[MomoLicense] trigger blocked, prompt activation");
            MVGuardPrompt();
        }
    }
    IMP orig = MVOrigFor(self, _cmd);
    if (!orig) return nil;
    return ((id (*)(id, SEL, id))orig)(self, _cmd, arg);
}

static id MVGuard_sendContent(id self, SEL _cmd, id arg) { return MVGuard_HandleSend(self, _cmd, arg); }
static id MVGuard_sendText(id self, SEL _cmd, id arg) { return MVGuard_HandleSend(self, _cmd, arg); }

// ---------------------------------------------------------------- MoAudio 面板入口守卫
typedef void (*MVVoidIMP)(id, SEL);
typedef id (*MVId1IMP)(id, SEL, id);

static void MVGuard_NoArgGate(id self, SEL _cmd) {
    MVGuardSyncState(NO);
    if (![[MVLicense shared] isActive]) { MVGuardPrompt(); return; }
    Method m = class_getInstanceMethod(object_getClass(self), _cmd);
    NSValue *v = m ? gOrigByMethod[[NSValue valueWithPointer:m]] : nil;
    if (v) ((MVVoidIMP)[v pointerValue])(self, _cmd);
}

static id MVGuard_OneArgGate(id self, SEL _cmd, id arg) {
    MVGuardSyncState(NO);
    if (![[MVLicense shared] isActive]) { MVGuardPrompt(); return nil; }
    Method m = class_getInstanceMethod(object_getClass(self), _cmd);
    NSValue *v = m ? gOrigByMethod[[NSValue valueWithPointer:m]] : nil;
    return v ? ((MVId1IMP)[v pointerValue])(self, _cmd, arg) : nil;
}

static void MVInstallMethod(Class cls, const char *selName, IMP repl) {
    if (!cls) return;
    SEL sel = sel_registerName(selName);
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    NSValue *key = [NSValue valueWithPointer:m];
    if (gHookedMethods[key]) return;
    IMP old = method_setImplementation(m, repl);
    gHookedMethods[key] = @YES;
    gOrigByMethod[key] = [NSValue valueWithPointer:(void *)old];
    NSLog(@"[MomoLicense] gated %s.%s", class_getName(cls), selName);
}

static void MVGuardInstallHooks(BOOL includeScan) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gOrigByMethod = [NSMutableDictionary dictionary];
        gHookedMethods = [NSMutableDictionary dictionary];
    });
    // 1) MoAudio 自己的 UI 入口（悬浮球 / 语音面板）
    Class boot = objc_getClass("MAMomoAPIBootstrap");
    if (boot) {
        MVInstallMethod(boot, "onButtonTap", (IMP)MVGuard_NoArgGate);
        MVInstallMethod(boot, "presentSingleAudioFlowFrom:", (IMP)MVGuard_OneArgGate);
        MVInstallMethod(boot, "presentListGroupAudioFlowFrom:", (IMP)MVGuard_OneArgGate);
        MVInstallMethod(boot, "presentSingleImagePathFlowFrom:", (IMP)MVGuard_OneArgGate);
        MVInstallMethod(boot, "presentListGroupImagePathFlowFrom:", (IMP)MVGuard_OneArgGate);
        MVInstallMethod(boot, "presentRelayVideoFlowFrom:", (IMP)MVGuard_OneArgGate);
        MVInstallMethod(boot, "presentGroupTextFlowFrom:", (IMP)MVGuard_OneArgGate);
    }
    Class launcher = objc_getClass("MALauncher");
    if (launcher) {
        MVInstallMethod(launcher, "toggle", (IMP)MVGuard_NoArgGate);
        MVInstallMethod(launcher, "select:", (IMP)MVGuard_OneArgGate);
    }
    // 2) Momo 的发送方法：与 MoAudio 的发送钩子同台，顺序无关（哨兵前缀保证 MoAudio 不会误触发）
    if (includeScan) {
        int count = objc_getClassList(NULL, 0);
        if (count > 0) {
            Class *classes = (Class *)malloc(sizeof(Class) * count);
            count = objc_getClassList(classes, count);
            SEL selContent = sel_registerName("chatInputBarSendContent:");
            SEL selText = sel_registerName("sendTextChatText:");
            for (int i = 0; i < count; i++) {
                Class cls = classes[i];
                Method m1 = class_getInstanceMethod(cls, selContent);
                if (m1) {
                    NSValue *key = [NSValue valueWithPointer:m1];
                    if (!gHookedMethods[key]) {
                        IMP old = method_setImplementation(m1, (IMP)MVGuard_sendContent);
                        if (old != (IMP)MVGuard_sendContent) {
                            gHookedMethods[key] = @YES;
                            gOrigByMethod[key] = [NSValue valueWithPointer:(void *)old];
                        }
                    }
                }
                Method m2 = class_getInstanceMethod(cls, selText);
                if (m2) {
                    NSValue *key = [NSValue valueWithPointer:m2];
                    if (!gHookedMethods[key]) {
                        IMP old = method_setImplementation(m2, (IMP)MVGuard_sendText);
                        if (old != (IMP)MVGuard_sendText) {
                            gHookedMethods[key] = @YES;
                            gOrigByMethod[key] = [NSValue valueWithPointer:(void *)old];
                        }
                    }
                }
            }
            free(classes);
        }
    }
}

static void MVGuardTimerTick(void) {
    BOOL active = [[MVLicense shared] isActive];
    MVGuardSyncState(active);
    MVGuardInstallHooks(gScanTicks < 40);
    gScanTicks++;
}

%ctor {
    NSLog(@"[MomoLicense] loaded in %@ (0.2.0 light gate)", NSBundle.mainBundle.bundleIdentifier);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MVGuardSyncState(YES);
        MVGuardInstallHooks(YES);
        gScanTicks = 1;
        [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *timer) {
            MVGuardTimerTick();
        }];
    });
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            MVGuardSyncState(YES);
            MVGuardInstallHooks(YES);
        });
    }];
}

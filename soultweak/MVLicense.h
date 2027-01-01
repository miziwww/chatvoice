#import <Foundation/Foundation.h>
@class UIWindow;

NS_ASSUME_NONNULL_BEGIN

/// 三剑客玩机 · 卡密授权客户端
/// 服务器：https://aimi888.cc （可用 NSUserDefaults 键 com.moyao.license.base 覆盖，便于测试）
@interface MVLicense : NSObject

+ (instancetype)shared;

/// 由插件 Overlay 设置宿主窗口，保证弹窗与状态面板同一呈现者（可交互）
+ (void)setHostWindow:(UIWindow *)window;

/// 本地缓存是否处于有效授权状态（未过期且已激活）
- (BOOL)isActive;

/// 当前卡密（已保存的）
- (NSString *)cardCode;

/// 状态面板显示用：已激活 · 到期 2027-02-01 / 已激活 · 永久 / 未激活 / 已过期
- (NSString *)statusText;

/// 激活（异步，completion 在主线程回调）
- (void)activateWithCard:(NSString *)cardRaw completion:(void (^ _Nullable)(BOOL ok, NSString *message))completion;

/// 后台校验（异步，completion 在主线程回调）。网络失败时保持本地状态（active 传 YES）。
- (void)refreshWithCompletion:(void (^ _Nullable)(BOOL active, NSString * _Nullable message))completion;

/// 触发语音/准备发送前的授权闸门：
/// - 本地有效：立即返回 YES（同时后台校验，若失效会清除缓存并弹提示），调用方继续合成语音；
/// - 无效/过期：弹出激活输入框，返回 NO，调用方应回退为发送原始文字。
- (BOOL)gateOrPromptWithFallback:(void (^ _Nullable)(void))fallback;

/// 主动弹出激活窗口（更换卡密/未激活提示）
- (void)presentActivationAlertWithMessage:(nullable NSString *)message prefill:(nullable NSString *)prefill;

/// 弹提示（主线程安全）
+ (void)presentNotice:(NSString *)title message:(NSString *)message;

/// 清除本地授权缓存（保留设备 ID）
- (void)clearCache;

@end

NS_ASSUME_NONNULL_END

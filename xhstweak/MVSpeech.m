#import "MVSpeech.h"
#import <AVFoundation/AVFoundation.h>

@implementation MVSpeech
+ (instancetype)shared {
    static MVSpeech *instance; static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [MVSpeech new]; });
    return instance;
}
- (NSArray<AVSpeechSynthesisVoice *> *)chineseVoices {
    NSMutableArray *a = [NSMutableArray array];
    for (AVSpeechSynthesisVoice *v in [AVSpeechSynthesisVoice speechVoices]) if ([v.language hasPrefix:@"zh"]) [a addObject:v];
    return a;
}
- (AVSpeechSynthesisVoice *)currentVoice {
    NSString *ident = [NSUserDefaults.standardUserDefaults stringForKey:@"com.moyao.voice.id"];
    for (AVSpeechSynthesisVoice *v in [self chineseVoices]) if ([v.identifier isEqualToString:ident]) return v;
    return [AVSpeechSynthesisVoice voiceWithLanguage:@"zh-CN"];
}
- (NSString *)cycleVoice {
    NSArray *vs = [self chineseVoices]; if (!vs.count) return @"无可用中文音色";
    AVSpeechSynthesisVoice *cur = [self currentVoice]; NSUInteger i = 0;
    for (NSUInteger k = 0; k < vs.count; k++) {
        AVSpeechSynthesisVoice *vk = (AVSpeechSynthesisVoice *)vs[k];
        if ([vk.identifier isEqualToString:cur.identifier]) { i = k; break; }
    }
    AVSpeechSynthesisVoice *nxt = vs[(i + 1) % vs.count];
    [NSUserDefaults.standardUserDefaults setObject:nxt.identifier forKey:@"com.moyao.voice.id"];
    [NSUserDefaults.standardUserDefaults synchronize];
    return [NSString stringWithFormat:@"%@ (%@)", nxt.name, nxt.language];
}
- (void)selectVoiceIdentifier:(NSString *)identifier {
    if (![identifier isKindOfClass:[NSString class]] || identifier.length == 0) return;
    [NSUserDefaults.standardUserDefaults setObject:identifier forKey:@"com.moyao.voice.id"];
    [NSUserDefaults.standardUserDefaults synchronize];
}
- (NSString *)currentVoiceName {
    AVSpeechSynthesisVoice *v = [self currentVoice];
    return v.name.length ? v.name : @"默认音色";
}
- (AVSpeechUtterance *)utteranceForText:(NSString *)text rate:(float)rate {
    AVSpeechUtterance *u = [AVSpeechUtterance speechUtteranceWithString:text];
    u.voice = [self currentVoice];
    float mult = 1.0f;
    id sp = [NSUserDefaults.standardUserDefaults objectForKey:@"com.moyao.voice.speed"];
    if ([sp respondsToSelector:@selector(floatValue)]) mult = [sp floatValue];
    if (mult < 0.5f) mult = 0.5f;
    if (mult > 2.0f) mult = 2.0f;
    float base = AVSpeechUtteranceDefaultSpeechRate;
    float r = base * mult;
    if (r < 0.05f) r = 0.05f;
    if (r > AVSpeechUtteranceMaximumSpeechRate) r = AVSpeechUtteranceMaximumSpeechRate;
    u.rate = r;
    u.pitchMultiplier = 1.0f; u.volume = 1.0f;
    return u;
}
- (void)speakText:(NSString *)text rate:(float)rate {
    NSString *clean = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (clean.length == 0) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        static AVSpeechSynthesizer *synth; static dispatch_once_t once;
        dispatch_once(&once, ^{ synth = [AVSpeechSynthesizer new]; });
        [synth stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
        [synth speakUtterance:[self utteranceForText:clean rate:rate]];
    });
}
- (void)prepareText:(NSString *)text rate:(float)rate completion:(void (^)(NSURL *, NSError *))completion {
    NSString *clean = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (clean.length == 0) { if (completion) completion(nil, [NSError errorWithDomain:@"MoVoice" code:1 userInfo:@{NSLocalizedDescriptionKey: @"没有可合成的文字"}]); return; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"movoice-%@.caf", NSUUID.UUID.UUIDString]]];
        NSError *err = nil;
        BOOL ok = [self synthesizeText:clean rate:rate toURL:url error:&err];
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(ok ? url : nil, err); });
    });
}
- (BOOL)synthesizeText:(NSString *)text rate:(float)rate toURL:(NSURL *)url error:(NSError **)error {
    AVSpeechSynthesizer *synth = [[AVSpeechSynthesizer alloc] init];
    __block AVAudioFile *file = nil; __block NSError *fileErr = nil; __block BOOL finished = NO;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [synth writeUtterance:[self utteranceForText:text rate:rate] toBufferCallback:^(AVAudioBuffer *buffer) {
        if (finished) return;
        if (buffer == nil) { finished = YES; dispatch_semaphore_signal(sem); return; }
        if (![buffer isKindOfClass:[AVAudioPCMBuffer class]]) return;
        AVAudioPCMBuffer *pcm = (AVAudioPCMBuffer *)buffer;
        if (pcm.frameLength == 0) { finished = YES; dispatch_semaphore_signal(sem); return; }
        if (file == nil) {
            AVAudioFormat *fmt = pcm.format;
            file = [[AVAudioFile alloc] initForWriting:url settings:fmt.settings commonFormat:fmt.commonFormat interleaved:fmt.isInterleaved error:&fileErr];
        }
        if (file) [file writeFromBuffer:pcm error:&fileErr];
    }];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30 * NSEC_PER_SEC)));
    if (!finished) { if (error) *error = [NSError errorWithDomain:@"MoVoice" code:2 userInfo:@{NSLocalizedDescriptionKey: @"语音合成超时"}]; return NO; }
    file = nil;
    if (fileErr) { if (error) *error = fileErr; return NO; }
    return [[NSFileManager defaultManager] fileExistsAtPath:url.path];
}
- (BOOL)replaceRecordingAtURL:(NSURL *)recordingURL settings:(NSDictionary *)settings fromCaf:(NSURL *)cafURL error:(NSError **)error {
    if (!recordingURL || !cafURL) return NO;
    unsigned int formatID = [settings[AVFormatIDKey] unsignedIntValue];
    if (formatID == kAudioFormatMPEG4AAC) {
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:cafURL options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}];
        AVAssetExportSession *ex = [[AVAssetExportSession alloc] initWithAsset:asset presetName:AVAssetExportPresetAppleM4A];
        if (!ex) { if (error) *error = [NSError errorWithDomain:@"MoVoice" code:10 userInfo:@{NSLocalizedDescriptionKey: @"无法创建音频导出器"}]; return NO; }
        ex.outputURL = recordingURL; ex.outputFileType = AVFileTypeAppleM4A; ex.shouldOptimizeForNetworkUse = NO;
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        [ex exportAsynchronouslyWithCompletionHandler:^{ dispatch_semaphore_signal(sem); }];
        dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30 * NSEC_PER_SEC)));
        if (ex.status != AVAssetExportSessionStatusCompleted) { if (error) *error = ex.error ?: [NSError errorWithDomain:@"MoVoice" code:11 userInfo:@{NSLocalizedDescriptionKey: @"m4a 导出失败"}]; return NO; }
        return YES;
    }
    NSError *e = nil;
    AVAudioFile *src = [[AVAudioFile alloc] initForReading:cafURL error:&e];
    if (!src) { if (error) *error = e; return NO; }
    AVAudioFormat *fmt = src.processingFormat;
    AVAudioFile *dst = [[AVAudioFile alloc] initForWriting:recordingURL settings:fmt.settings commonFormat:fmt.commonFormat interleaved:fmt.isInterleaved error:&e];
    if (!dst) { if (error) *error = e; return NO; }
    AVAudioPCMBuffer *buf = [[AVAudioPCMBuffer alloc] initWithPCMFormat:fmt frameCapacity:4096];
    while (YES) { buf.frameLength = 0; if (![src readIntoBuffer:buf error:&e] || buf.frameLength == 0) break; [dst writeFromBuffer:buf error:&e]; if (e) break; }
    dst = nil;
    if (e) { if (error) *error = e; return NO; }
    return YES;
}
- (void)prepareM4AForText:(NSString *)text rate:(float)rate completion:(void (^)(NSURL *, NSError *))completion {
    [self prepareText:text rate:rate completion:^(NSURL *cafURL, NSError *error) {
        if (!cafURL) { if (completion) completion(nil, error); return; }
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSURL *m4a = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"movoice-%@.m4a", NSUUID.UUID.UUIDString]]];
            NSError *err = nil;
            BOOL ok = [self replaceRecordingAtURL:m4a settings:@{AVFormatIDKey: @(kAudioFormatMPEG4AAC)} fromCaf:cafURL error:&err];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(ok ? m4a : nil, err); });
        });
    }];
}
@end

#import "MVSpeech.h"
#import <AudioToolbox/AudioToolbox.h>

static NSString *const kMVCloudDefaultVid = @"BIN1_V1baaYmk9riuONNHjRppNyBq7pzJVxvz";
static NSString *const kMVCloudDefaultName = @"白月光2";
static NSString *const kMVCloudBase = @"https://moaiios.vip";
static NSString *const kMVCloudVidKey = @"com.moyao.cloud.voice.vid";
static NSString *const kMVCloudNameKey = @"com.moyao.cloud.voice.name";
static NSString *const kMVCloudDescKey = @"com.moyao.cloud.voice.desc";
static NSString *const kMVCloudGroupKey = @"com.moyao.cloud.voice.group";
static AVAudioPlayer *gMVPlayer = nil;
static NSTimeInterval gMVCloudDownUntil = 0; // 云端语音服务失败后 5 分钟内直接走系统本地 TTS

static float MVReadSpeed(void) {
    id sp = [NSUserDefaults.standardUserDefaults objectForKey:@"com.moyao.voice.speed"];
    float v = ([sp respondsToSelector:@selector(floatValue)]) ? [sp floatValue] : 1.0f;
    if (v < 0.5f) v = 0.5f;
    if (v > 2.0f) v = 2.0f;
    return v;
}

static NSString *MVVoiceCachePath(void) {
    static NSString *p; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *dir = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
        p = [dir stringByAppendingPathComponent:@"movoice-voices.json"];
    });
    return p;
}

static NSMutableURLRequest *MVMakeCloudRequest(NSString *url, NSString *method, NSData *body) {
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url] cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30.0];
    req.HTTPMethod = method;
    [req setValue:@"MoAudio/1.0.15" forHTTPHeaderField:@"User-Agent"];
    [req setValue:@"1.0.15" forHTTPHeaderField:@"X-Plugin-Version"];
    [req setValue:@"iphoneos-arm64" forHTTPHeaderField:@"X-Plugin-Arch"];
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    if (body) { [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"]; req.HTTPBody = body; }
    return req;
}

static NSData *MVHTTPRequest(NSURLRequest *req, NSError **error) {
    __block NSData *res = nil; __block NSError *err = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *e) {
        res = data; err = e; dispatch_semaphore_signal(sem);
    }];
    [task resume];
    long timedOut = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(35.0 * NSEC_PER_SEC)));
    if (timedOut != 0) {
        [task cancel];
        err = [NSError errorWithDomain:@"MoVoiceCloud" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"云端语音请求超时"}];
        res = nil;
    }
    if (error) *error = err;
    return res;
}

static NSError *MVCloudError(NSString *msg) {
    return [NSError errorWithDomain:@"MoVoiceCloud" code:-2 userInfo:@{NSLocalizedDescriptionKey: (msg.length ? msg : @"云端语音失败")}];
}

@interface MVSpeech ()
- (void)prepareLocalM4AForText:(NSString *)text rate:(float)rate completion:(void (^)(NSURL * _Nullable m4aURL, NSError * _Nullable error))completion;
- (void)speakLocalText:(NSString *)text rate:(float)rate;
- (NSURL *)cloudAudioFileForText:(NSString *)text error:(NSError **)error;
- (BOOL)exportM4AFromURL:(NSURL *)src toURL:(NSURL *)dst error:(NSError **)error;
@end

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
- (NSString *)currentCloudVoiceID {
    NSString *v = [NSUserDefaults.standardUserDefaults stringForKey:kMVCloudVidKey];
    return v.length ? v : kMVCloudDefaultVid;
}
- (NSString *)currentVoiceName {
    NSString *n = [NSUserDefaults.standardUserDefaults stringForKey:kMVCloudNameKey];
    if (n.length) return n;
    NSString *local = [self currentVoice].name;
    return local.length ? local : kMVCloudDefaultName;
}
- (void)selectCloudVoiceWithID:(NSString *)vid name:(NSString *)name desc:(NSString *)desc group:(NSString *)group {
    if (![vid isKindOfClass:[NSString class]] || vid.length == 0) return;
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setObject:vid forKey:kMVCloudVidKey];
    [d setObject:(name ?: @"") forKey:kMVCloudNameKey];
    [d setObject:(desc ?: @"") forKey:kMVCloudDescKey];
    [d setObject:(group ?: @"") forKey:kMVCloudGroupKey];
    [d synchronize];
}
- (void)selectVoiceIdentifier:(NSString *)identifier {
    if (![identifier isKindOfClass:[NSString class]] || identifier.length == 0) return;
    [NSUserDefaults.standardUserDefaults setObject:identifier forKey:@"com.moyao.voice.id"];
    [NSUserDefaults.standardUserDefaults synchronize];
}
- (NSString *)cycleVoice {
    NSArray *vs = [self chineseVoices]; if (!vs.count) return @"无可用中文音色";
    AVSpeechSynthesisVoice *cur = [self currentVoice]; NSUInteger i = 0;
    for (NSUInteger k = 0; k < vs.count; k++) {
        AVSpeechSynthesisVoice *vk = (AVSpeechSynthesisVoice *)vs[k];
        if ([vk.identifier isEqualToString:cur.identifier]) { i = k; break; }
    }
    AVSpeechSynthesisVoice *nxt = vs[(i + 1) % vs.count];
    [self selectVoiceIdentifier:nxt.identifier];
    return [NSString stringWithFormat:@"%@ (%@)", nxt.name, nxt.language];
}

#pragma mark - 云端音色列表 / 试听
- (void)fetchVoiceGroupsWithCompletion:(void (^)(NSArray *, NSError *))completion {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *err = nil;
        NSData *data = MVHTTPRequest(MVMakeCloudRequest([kMVCloudBase stringByAppendingString:@"/api/plugin/voices"], @"GET", nil), &err);
        NSArray *groups = nil;
        if (data.length) {
            id j = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
            if ([j isKindOfClass:[NSDictionary class]]) {
                id gs = ((NSDictionary *)j)[@"groups"];
                if ([gs isKindOfClass:[NSArray class]]) groups = gs;
            }
            if (groups.count) [data writeToFile:MVVoiceCachePath() atomically:YES];
        }
        if (!groups.count) {
            NSData *cached = [NSData dataWithContentsOfFile:MVVoiceCachePath()];
            if (cached.length) {
                id j = [NSJSONSerialization JSONObjectWithData:cached options:0 error:nil];
                if ([j isKindOfClass:[NSDictionary class]]) {
                    id gs = ((NSDictionary *)j)[@"groups"];
                    if ([gs isKindOfClass:[NSArray class]]) { groups = gs; err = nil; }
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(groups, groups.count ? nil : (err ?: MVCloudError(@"无法加载音色列表"))); });
    });
}

- (void)previewCloudVoiceWithID:(NSString *)vid {
    if (vid.length == 0) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *err = nil;
        NSData *bd = [NSJSONSerialization dataWithJSONObject:@{@"voice_id": vid} options:0 error:&err];
        NSData *data = MVHTTPRequest(MVMakeCloudRequest([kMVCloudBase stringByAppendingString:@"/api/plugin/preview"], @"POST", bd), &err);
        if (data.length == 0) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
            NSError *pe = nil;
            AVAudioPlayer *p = [[AVAudioPlayer alloc] initWithData:data error:&pe];
            if (!p) return;
            [gMVPlayer stop];
            gMVPlayer = p;
            [gMVPlayer prepareToPlay];
            [gMVPlayer play];
        });
    });
}

#pragma mark - 云端 TTS 任务
- (NSURL *)cloudAudioFileForText:(NSString *)text error:(NSError **)outErr {
    NSError *err = nil;
    float speed = MVReadSpeed();
    NSDictionary *body = @{@"voice_id": [self currentCloudVoiceID], @"text": text ?: @"", @"speed": @(speed), @"format": @"opus", @"mode": @"send", @"request_id": NSUUID.UUID.UUIDString};
    NSData *bd = [NSJSONSerialization dataWithJSONObject:body options:0 error:&err];
    NSData *data = MVHTTPRequest(MVMakeCloudRequest([kMVCloudBase stringByAppendingString:@"/api/plugin/tts"], @"POST", bd), &err);
    if (data.length == 0) { if (outErr) *outErr = err ?: MVCloudError(@"无法连接语音服务"); return nil; }
    id j = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
    if (![j isKindOfClass:[NSDictionary class]]) { if (outErr) *outErr = MVCloudError(@"语音服务返回异常"); return nil; }
    NSDictionary *root = (NSDictionary *)j;
    if (![root[@"ok"] boolValue]) { if (outErr) *outErr = MVCloudError(root[@"message"] ?: root[@"msg"] ?: @"云端合成失败"); return nil; }
    NSDictionary *jd = root[@"data"];
    NSString *jobID = ([jd isKindOfClass:[NSDictionary class]]) ? jd[@"job_id"] : nil;
    if (![jobID isKindOfClass:[NSString class]] || jobID.length == 0) { if (outErr) *outErr = MVCloudError(@"语音任务缺少 job_id"); return nil; }
    NSString *audioURLString = nil;
    for (int i = 0; i < 45; i++) {
        NSData *pd = MVHTTPRequest(MVMakeCloudRequest([NSString stringWithFormat:@"%@/api/plugin/tts/jobs/%@", kMVCloudBase, jobID], @"GET", nil), &err);
        if (pd.length == 0) { if (outErr) *outErr = err ?: MVCloudError(@"查询语音任务失败"); return nil; }
        id pj = [NSJSONSerialization JSONObjectWithData:pd options:0 error:&err];
        if (![pj isKindOfClass:[NSDictionary class]]) { if (outErr) *outErr = MVCloudError(@"语音任务响应异常"); return nil; }
        NSDictionary *pr = (NSDictionary *)pj;
        if (![pr[@"ok"] boolValue]) { if (outErr) *outErr = MVCloudError(pr[@"message"] ?: pr[@"msg"] ?: @"云端合成失败"); return nil; }
        NSDictionary *d = ([pr[@"data"] isKindOfClass:[NSDictionary class]]) ? pr[@"data"] : @{};
        NSString *status = [d[@"status"] isKindOfClass:[NSString class]] ? d[@"status"] : @"";
        if ([status isEqualToString:@"succeeded"]) {
            NSDictionary *pa = [d[@"preview_audio"] isKindOfClass:[NSDictionary class]] ? d[@"preview_audio"] : nil;
            NSDictionary *au = [d[@"audio"] isKindOfClass:[NSDictionary class]] ? d[@"audio"] : nil;
            audioURLString = ([pa[@"url"] isKindOfClass:[NSString class]]) ? pa[@"url"] : ([au[@"url"] isKindOfClass:[NSString class]] ? au[@"url"] : nil);
            break;
        }
        if ([status isEqualToString:@"failed"] || [status isEqualToString:@"error"]) { if (outErr) *outErr = MVCloudError(d[@"error"] ?: @"云端合成失败"); return nil; }
        [NSThread sleepForTimeInterval:0.75];
    }
    if (audioURLString.length == 0) { if (outErr) *outErr = MVCloudError(@"语音合成超时"); return nil; }
    NSString *full = [audioURLString hasPrefix:@"/"] ? [kMVCloudBase stringByAppendingString:audioURLString] : audioURLString;
    NSData *audio = MVHTTPRequest(MVMakeCloudRequest(full, @"GET", nil), &err);
    if (audio.length == 0) { if (outErr) *outErr = err ?: MVCloudError(@"下载语音失败"); return nil; }
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"tmp_%@.mp3", NSUUID.UUID.UUIDString]];
    if (![audio writeToFile:path atomically:YES]) { if (outErr) *outErr = MVCloudError(@"写入语音缓存失败"); return nil; }
    return [NSURL fileURLWithPath:path];
}

- (BOOL)exportM4AFromURL:(NSURL *)src toURL:(NSURL *)dst error:(NSError **)error {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:src options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}];
    AVAssetExportSession *ex = [[AVAssetExportSession alloc] initWithAsset:asset presetName:AVAssetExportPresetAppleM4A];
    if (!ex) { if (error) *error = MVCloudError(@"无法创建音频导出器"); return NO; }
    ex.outputURL = dst; ex.outputFileType = AVFileTypeAppleM4A; ex.shouldOptimizeForNetworkUse = NO;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [ex exportAsynchronouslyWithCompletionHandler:^{ dispatch_semaphore_signal(sem); }];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30.0 * NSEC_PER_SEC)));
    if (ex.status != AVAssetExportSessionStatusCompleted) { if (error) *error = ex.error ?: MVCloudError(@"m4a 导出失败"); return NO; }
    return [[NSFileManager defaultManager] fileExistsAtPath:dst.path];
}

- (void)prepareCloudM4AForText:(NSString *)text rate:(float)rate completion:(void (^)(NSURL *, NSError *))completion {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *err = nil;
        NSURL *mp3 = [self cloudAudioFileForText:text error:&err];
        if (!mp3) { gMVCloudDownUntil = [[NSDate date] timeIntervalSince1970] + 300.0; dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(nil, err); }); return; }
        NSURL *m4a = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"tmp_%@.m4a", NSUUID.UUID.UUIDString]]];
        NSError *e = nil;
        BOOL ok = [self exportM4AFromURL:mp3 toURL:m4a error:&e];
        [[NSFileManager defaultManager] removeItemAtURL:mp3 error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(ok ? m4a : nil, e); });
    });
}

- (void)speakCloudText:(NSString *)text completion:(void (^)(BOOL ok, NSError *err))completion {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *err = nil;
        NSURL *file = [self cloudAudioFileForText:text error:&err];
        if (!file) { gMVCloudDownUntil = [[NSDate date] timeIntervalSince1970] + 300.0; dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(NO, err); }); return; }
        NSData *data = [NSData dataWithContentsOfURL:file options:0 error:&err];
        if (data.length == 0) { dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(NO, err); }); return; }
        dispatch_async(dispatch_get_main_queue(), ^{
            [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
            NSError *pe = nil;
            AVAudioPlayer *p = [[AVAudioPlayer alloc] initWithData:data error:&pe];
            if (!p) { if (completion) completion(NO, pe); return; }
            [gMVPlayer stop]; gMVPlayer = p; [gMVPlayer prepareToPlay]; [gMVPlayer play];
            if (completion) completion(YES, nil);
        });
    });
}

#pragma mark - 本地系统音色（离线兜底）
- (AVSpeechUtterance *)utteranceForText:(NSString *)text rate:(float)rate {
    AVSpeechUtterance *u = [AVSpeechUtterance speechUtteranceWithString:text];
    u.voice = [self currentVoice];
    float mult = MVReadSpeed();
    float base = AVSpeechUtteranceDefaultSpeechRate;
    float r = base * mult;
    if (r < 0.05f) r = 0.05f;
    if (r > AVSpeechUtteranceMaximumSpeechRate) r = AVSpeechUtteranceMaximumSpeechRate;
    u.rate = r;
    u.pitchMultiplier = 1.0f; u.volume = 1.0f;
    return u;
}
- (void)speakLocalText:(NSString *)text rate:(float)rate {
    NSString *clean = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (clean.length == 0) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        static AVSpeechSynthesizer *synth; static dispatch_once_t once;
        dispatch_once(&once, ^{ synth = [AVSpeechSynthesizer new]; });
        [synth stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
        [synth speakUtterance:[self utteranceForText:clean rate:rate]];
    });
}
- (void)speakText:(NSString *)text rate:(float)rate {
    NSString *clean = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (clean.length == 0) return;
    if ([[NSDate date] timeIntervalSince1970] < gMVCloudDownUntil) { [self speakLocalText:clean rate:rate]; return; }
    [self speakCloudText:clean completion:^(BOOL ok, NSError *err) {
        if (!ok) [self speakLocalText:clean rate:rate];
    }];
}

- (void)prepareText:(NSString *)text rate:(float)rate completion:(void (^)(NSURL *, NSError *))completion {
    NSString *clean = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (clean.length == 0) { if (completion) completion(nil, [NSError errorWithDomain:@"MoVoice" code:1 userInfo:@{NSLocalizedDescriptionKey: @"没有可合成的文字"}]); return; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"tmp_%@.caf", NSUUID.UUID.UUIDString]]];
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
        return [self exportM4AFromURL:cafURL toURL:recordingURL error:error];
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
- (void)prepareLocalM4AForText:(NSString *)text rate:(float)rate completion:(void (^)(NSURL *, NSError *))completion {
    [self prepareText:text rate:rate completion:^(NSURL *cafURL, NSError *error) {
        if (!cafURL) { if (completion) completion(nil, error); return; }
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSURL *m4a = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"tmp_%@.m4a", NSUUID.UUID.UUIDString]]];
            NSError *err = nil;
            BOOL ok = [self exportM4AFromURL:cafURL toURL:m4a error:&err];
            [[NSFileManager defaultManager] removeItemAtURL:cafURL error:nil];
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(ok ? m4a : nil, err); });
        });
    }];
}
- (void)prepareM4AForText:(NSString *)text rate:(float)rate completion:(void (^)(NSURL *, NSError *))completion {
    NSString *clean = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (clean.length == 0) { if (completion) completion(nil, MVCloudError(@"没有可合成的文字")); return; }
    if ([[NSDate date] timeIntervalSince1970] < gMVCloudDownUntil) {
        [self prepareLocalM4AForText:clean rate:rate completion:completion];
        return;
    }
    [self prepareCloudM4AForText:clean rate:rate completion:^(NSURL *url, NSError *err) {
        if (url) { if (completion) completion(url, nil); return; }
        [self prepareLocalM4AForText:clean rate:rate completion:completion];
    }];
}

#pragma mark - 原生录音格式伪装：按捕获到的 Soul 原生 AVAudioRecorder 参数转码 TTS
- (BOOL)encodeAACToNativeFormatFromURL:(NSURL *)srcURL toURL:(NSURL *)dstURL fileType:(AudioFileTypeID)fileType sampleRate:(double)sampleRate channels:(UInt32)channels bitRate:(UInt32)bitRate error:(NSError **)error {
    ExtAudioFileRef srcRef = NULL;
    OSStatus st = ExtAudioFileOpenURL((__bridge CFURLRef)srcURL, &srcRef);
    if (st != noErr || srcRef == NULL) { if (error) *error = MVCloudError([NSString stringWithFormat:@"打开TTS音频失败(%d)", (int)st]); return NO; }
    if (channels < 1) channels = 1; if (channels > 2) channels = 2;
    if (sampleRate < 8000 || sampleRate > 48000) sampleRate = 44100.0;
    UInt32 bytesPerFrame = 2 * channels;
    AudioStreamBasicDescription pcm = {0};
    pcm.mSampleRate = sampleRate;
    pcm.mFormatID = kAudioFormatLinearPCM;
    pcm.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked;
    pcm.mBitsPerChannel = 16;
    pcm.mChannelsPerFrame = channels;
    pcm.mFramesPerPacket = 1;
    pcm.mBytesPerFrame = bytesPerFrame;
    pcm.mBytesPerPacket = bytesPerFrame;
    st = ExtAudioFileSetProperty(srcRef, kExtAudioFileProperty_ClientDataFormat, sizeof(pcm), &pcm);
    if (st != noErr) { ExtAudioFileDispose(srcRef); if (error) *error = MVCloudError(@"解码TTS音频失败"); return NO; }

    AudioStreamBasicDescription aac = {0};
    aac.mSampleRate = sampleRate;
    aac.mFormatID = kAudioFormatMPEG4AAC;
    aac.mFormatFlags = 0;
    aac.mChannelsPerFrame = channels;
    aac.mBitsPerChannel = 0;
    aac.mFramesPerPacket = 1024;
    aac.mBytesPerFrame = 0;
    aac.mBytesPerPacket = 0;
    ExtAudioFileRef dstRef = NULL;
    [[NSFileManager defaultManager] removeItemAtURL:dstURL error:nil];
    st = ExtAudioFileCreateWithURL((__bridge CFURLRef)dstURL, fileType, &aac, NULL, kAudioFileFlags_EraseFile, &dstRef);
    if (st != noErr || dstRef == NULL) { ExtAudioFileDispose(srcRef); if (error) *error = MVCloudError([NSString stringWithFormat:@"创建AAC编码失败(%d)", (int)st]); return NO; }
    st = ExtAudioFileSetProperty(dstRef, kExtAudioFileProperty_ClientDataFormat, sizeof(pcm), &pcm);
    if (st != noErr) { ExtAudioFileDispose(srcRef); ExtAudioFileDispose(dstRef); if (error) *error = MVCloudError(@"设置AAC输入格式失败"); return NO; }

    AudioConverterRef conv = NULL; UInt32 convSize = sizeof(conv);
    if (ExtAudioFileGetProperty(dstRef, kExtAudioFileProperty_AudioConverter, &convSize, &conv) == noErr && conv != NULL) {
        UInt32 br = bitRate > 0 ? bitRate : 64000;
        OSStatus bst = AudioConverterSetProperty(conv, kAudioConverterEncodeBitRate, sizeof(br), &br);
        NSLog(@"[SoulVoice] set aac bitrate=%u status=%d", (unsigned)br, (int)bst);
    } else {
        NSLog(@"[SoulVoice] aac converter unavailable, keep default bitrate");
    }

    const UInt32 kChunk = 1024;
    void *buf = calloc(1, kChunk * bytesPerFrame);
    AudioBufferList abl; memset(&abl, 0, sizeof(abl));
    abl.mNumberBuffers = 1;
    abl.mBuffers[0].mNumberChannels = channels;
    abl.mBuffers[0].mData = buf;
    BOOL ok = YES; OSStatus failSt = noErr; unsigned long long totalFrames = 0;
    while (YES) {
        UInt32 n = kChunk;
        abl.mBuffers[0].mDataByteSize = kChunk * bytesPerFrame;
        st = ExtAudioFileRead(srcRef, &n, &abl);
        if (st != noErr) { ok = NO; failSt = st; break; }
        if (n == 0) break;
        totalFrames += n;
        st = ExtAudioFileWrite(dstRef, n, &abl);
        if (st != noErr) { ok = NO; failSt = st; break; }
    }
    free(buf);
    ExtAudioFileDispose(srcRef);
    ExtAudioFileDispose(dstRef);
    if (!ok) { [[NSFileManager defaultManager] removeItemAtURL:dstURL error:nil]; if (error) *error = MVCloudError([NSString stringWithFormat:@"AAC编码失败(%d)", (int)failSt]); return NO; }
    unsigned long long sz = [[NSFileManager defaultManager] attributesOfItemAtPath:dstURL.path error:nil].fileSize;
    double sec = totalFrames / sampleRate;
    NSLog(@"[SoulVoice] native-format aac encoded bytes=%llu frames=%llu dur=%.3fs rate=%.0f channels=%u nominalBitrate=%u actualBitrate=%.1fkbps", sz, totalFrames, sec, sampleRate, (unsigned)channels, (unsigned)bitRate, sec > 0 ? (sz * 8.0 / sec / 1000.0) : 0.0);
    if (sz < 100 || totalFrames == 0) { [[NSFileManager defaultManager] removeItemAtURL:dstURL error:nil]; if (error) *error = MVCloudError(@"AAC编码输出为空"); return NO; }
    return YES;
}

- (void)prepareNativeVoiceForText:(NSString *)text rate:(float)rate completion:(void (^)(NSURL *, NSError *))completion {
    NSString *clean = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (clean.length == 0) { if (completion) completion(nil, MVCloudError(@"没有可合成的文字")); return; }
    [self prepareM4AForText:clean rate:rate completion:^(NSURL *m4aURL, NSError *err) {
        if (!m4aURL) { if (completion) completion(nil, err); return; }
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
            NSString *ext = [d stringForKey:@"com.moyao.nativefmt.ext"];
            double nrate = [d doubleForKey:@"com.moyao.nativefmt.rate"];
            NSInteger nch = [d integerForKey:@"com.moyao.nativefmt.channels"];
            NSInteger nbr = [d integerForKey:@"com.moyao.nativefmt.bitrate"];
            long long ms = (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
            AudioFileTypeID ft = 0;
            if ([ext isEqualToString:@"m4a"]) ft = kAudioFileMPEG4Type;
            else if ([ext isEqualToString:@"aac"]) ft = kAudioFileAAC_ADTSType;
            else if ([ext isEqualToString:@"caf"]) ft = kAudioFileCAFType;
            if (ft != 0 && nrate >= 8000 && nrate <= 48000) {
                NSString *name = [NSString stringWithFormat:@"audio_%lld.%@", ms, ext];
                NSURL *dst = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
                NSError *e = nil;
                UInt32 channels = nch == 2 ? 2 : 1;
                UInt32 br = nbr > 0 ? (UInt32)nbr : 64000;
                BOOL ok = [self encodeAACToNativeFormatFromURL:m4aURL toURL:dst fileType:ft sampleRate:nrate channels:channels bitRate:br error:&e];
                if (ok) {
                    [[NSFileManager defaultManager] removeItemAtURL:m4aURL error:nil];
                    dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(dst, nil); });
                    return;
                }
                NSLog(@"[SoulVoice] native-format encode failed: %@; fallback to m4a", e.localizedDescription);
            } else {
                NSLog(@"[SoulVoice] no native recorder profile captured yet, fallback to m4a");
            }
            dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(m4aURL, nil); });
        });
    }];
}

@end

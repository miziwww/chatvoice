#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface MVSpeech : NSObject
+ (instancetype)shared;
- (void)speakText:(NSString *)text rate:(float)rate;
- (void)speakLocalText:(NSString *)text rate:(float)rate;
- (NSArray<AVSpeechSynthesisVoice *> *)chineseVoices;
- (AVSpeechSynthesisVoice *)currentVoice;
- (NSString *)cycleVoice;
- (void)selectVoiceIdentifier:(NSString *)identifier;
- (NSString *)currentVoiceName;
- (void)selectCloudVoiceWithID:(NSString *)vid name:(NSString *)name desc:(NSString *)desc group:(NSString *)group;
- (NSString *)currentCloudVoiceID;
- (void)fetchVoiceGroupsWithCompletion:(void (^)(NSArray * _Nullable groups, NSError * _Nullable error))completion;
- (void)previewCloudVoiceWithID:(NSString *)vid;
- (void)prepareText:(NSString *)text rate:(float)rate completion:(void (^)(NSURL * _Nullable cafURL, NSError * _Nullable error))completion;
- (void)prepareM4AForText:(NSString *)text rate:(float)rate completion:(void (^)(NSURL * _Nullable m4aURL, NSError * _Nullable error))completion;
- (void)prepareNativeVoiceForText:(NSString *)text rate:(float)rate completion:(void (^)(NSURL * _Nullable audioURL, NSError * _Nullable error))completion;
- (BOOL)replaceRecordingAtURL:(NSURL *)recordingURL settings:(NSDictionary * _Nullable)settings fromCaf:(NSURL *)cafURL error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END

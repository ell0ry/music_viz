@import Foundation;

NS_ASSUME_NONNULL_BEGIN

@interface MediaRemoteBridge : NSObject

+ (BOOL)loadFramework;
+ (void)getNowPlayingInfoWithCompletion:(void (^)(NSDictionary * _Nullable info))completion;
+ (void)registerForNotifications;
+ (void)unregisterForNotifications;
+ (NSString *)diagnosticStatus;

@end

NS_ASSUME_NONNULL_END

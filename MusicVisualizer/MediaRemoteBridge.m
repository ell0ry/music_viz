#import "MediaRemoteBridge.h"
#import <dlfcn.h>

typedef void (*MRMediaRemoteGetNowPlayingInfoFunction)(dispatch_queue_t queue, void (^completion)(NSDictionary *info));
typedef void (*MRMediaRemoteRegisterFunction)(dispatch_queue_t queue);
typedef void (*MRMediaRemoteUnregisterFunction)(void);

static void *_handle = NULL;
static MRMediaRemoteGetNowPlayingInfoFunction _getNowPlayingInfo = NULL;
static MRMediaRemoteRegisterFunction _registerForNotifications = NULL;
static MRMediaRemoteUnregisterFunction _unregisterForNotifications = NULL;

@implementation MediaRemoteBridge

+ (BOOL)loadFramework {
    if (_handle) return YES;

    _handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    if (!_handle) {
        NSLog(@"[MediaRemoteBridge] dlopen failed: %s", dlerror());
        return NO;
    }

    _getNowPlayingInfo = (MRMediaRemoteGetNowPlayingInfoFunction)dlsym(_handle, "MRMediaRemoteGetNowPlayingInfo");
    _registerForNotifications = (MRMediaRemoteRegisterFunction)dlsym(_handle, "MRMediaRemoteRegisterForNowPlayingNotifications");
    _unregisterForNotifications = (MRMediaRemoteUnregisterFunction)dlsym(_handle, "MRMediaRemoteUnregisterForNowPlayingNotifications");

    NSLog(@"[MediaRemoteBridge] loaded — getNowPlayingInfo:%@ register:%@ unregister:%@",
          _getNowPlayingInfo ? @"YES" : @"NO",
          _registerForNotifications ? @"YES" : @"NO",
          _unregisterForNotifications ? @"YES" : @"NO");

    return YES;
}

+ (void)getNowPlayingInfoWithCompletion:(void (^)(NSDictionary * _Nullable))completion {
    if (_getNowPlayingInfo) {
        _getNowPlayingInfo(dispatch_get_main_queue(), ^(NSDictionary *info) {
            NSLog(@"[MediaRemoteBridge] callback — info class: %@, count: %lu, keys: %@",
                  NSStringFromClass([info class]),
                  (unsigned long)info.count,
                  info.allKeys);
            completion(info);
        });
    } else {
        NSLog(@"[MediaRemoteBridge] getNowPlayingInfo function pointer is NULL");
        completion(nil);
    }
}

+ (void)registerForNotifications {
    if (_registerForNotifications) {
        _registerForNotifications(dispatch_get_main_queue());
        NSLog(@"[MediaRemoteBridge] registered for notifications");
    }
}

+ (void)unregisterForNotifications {
    if (_unregisterForNotifications) {
        _unregisterForNotifications();
    }
}

+ (NSString *)diagnosticStatus {
    NSMutableString *status = [NSMutableString string];
    [status appendFormat:@"handle:%@ ", _handle ? @"YES" : @"NO"];
    [status appendFormat:@"getNowPlayingInfo:%@ ", _getNowPlayingInfo ? @"YES" : @"NO"];
    [status appendFormat:@"register:%@ ", _registerForNotifications ? @"YES" : @"NO"];
    [status appendFormat:@"unregister:%@", _unregisterForNotifications ? @"YES" : @"NO"];
    return status;
}

@end

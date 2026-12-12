#import "PlaudeAudioTap.h"

NSError * _Nullable PlaudeInstallAudioTap(AVAudioNode *node, AVAudioNodeBus bus,
                                           AVAudioFrameCount bufferSize, AVAudioFormat * _Nullable format,
                                           AVAudioNodeTapBlock receive) {
    @try {
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270000
        if (@available(macOS 27.0, *)) {
            NSError *error = nil;
            if ([node installTapOnBus:bus bufferSize:bufferSize format:format error:&error block:receive]) {
                return nil;
            }
            return error ?: [NSError errorWithDomain:@"Plaude.AudioTap" code:1 userInfo:nil];
        }
#endif
        [node installTapOnBus:bus bufferSize:bufferSize format:format block:receive];
        return nil;
    } @catch (NSException *exception) {
        NSDictionary *details = exception.reason ? @{NSLocalizedFailureReasonErrorKey: exception.reason} : nil;
        return [NSError errorWithDomain:@"Plaude.AudioTap" code:2 userInfo:details];
    }
}

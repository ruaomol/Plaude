#import <AVFAudio/AVFAudio.h>

NS_ASSUME_NONNULL_BEGIN

/// Returns nil when AVFAudio installed the tap successfully.
NSError * _Nullable PlaudeInstallAudioTap(AVAudioNode *node, AVAudioNodeBus bus,
                                           AVAudioFrameCount bufferSize, AVAudioFormat * _Nullable format,
                                           AVAudioNodeTapBlock receive);

NS_ASSUME_NONNULL_END

#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Asks for a photo. Returns why not, if the camera won't take it as asked; nil once it's on its way.
/// iOS refuses by throwing an Objective-C exception, which Swift can't catch: left alone, it closes the app.
NSString *_Nullable LatentRequestPhoto(AVCapturePhotoOutput *output, AVCapturePhotoSettings *settings, id<AVCapturePhotoCaptureDelegate> delegate);

NS_ASSUME_NONNULL_END

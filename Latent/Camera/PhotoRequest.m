#import "PhotoRequest.h"

NSString *LatentRequestPhoto(AVCapturePhotoOutput *output, AVCapturePhotoSettings *settings, id<AVCapturePhotoCaptureDelegate> delegate) {
    @try {
        [output capturePhotoWithSettings:settings delegate:delegate];
        return nil;
    } @catch (NSException *refusal) {
        return refusal.reason ?: refusal.name;
    }
}

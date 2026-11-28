//
//  VCVideoPreviewView.h
//  NPQ VirtualCam App — Video preview using AVPlayerLayer
//
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface VCVideoPreviewView : UIView

/// Set the player item to preview. Nil clears the preview.
@property (nonatomic, strong, nullable) AVPlayerItem *playerItem;

/// Current player (read-only)
@property (nonatomic, readonly, nullable) AVPlayer *player;

/// Current player layer (read-only)
@property (nonatomic, readonly, nullable) AVPlayerLayer *playerLayer;

@end

NS_ASSUME_NONNULL_END
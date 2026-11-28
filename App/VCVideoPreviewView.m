//
//  VCVideoPreviewView.m
//  NPQ VirtualCam App — Video preview implementation
//
#import "VCVideoPreviewView.h"
#import <AVFoundation/AVFoundation.h>

@interface VCVideoPreviewView ()

@property (nonatomic, strong) AVPlayer *player;
@property (nonatomic, strong) AVPlayerLayer *playerLayer;
@property (nonatomic, assign) BOOL playerLayerAdded;

@end

@implementation VCVideoPreviewView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;

    _player = [AVPlayer new];
    _playerLayer = [AVPlayerLayer playerLayerWithPlayer:_player];
    _playerLayer.videoGravity = AVLayerVideoGravityResizeAspect; // Fit by default
    _playerLayerAdded = NO;

    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _playerLayer.frame = self.bounds;
}

- (void)setPlayerItem:(AVPlayerItem *)playerItem {
    [_player replaceCurrentItemWithPlayerItem:playerItem];

    if (playerItem && !_playerLayerAdded) {
        [self.layer addSublayer:_playerLayer];
        _playerLayerAdded = YES;
        _playerLayer.frame = self.bounds;
    } else if (!playerItem && _playerLayerAdded) {
        [_playerLayer removeFromSuperlayer];
        _playerLayerAdded = NO;
    }
}

- (AVPlayer *)player {
    return _player;
}

- (AVPlayerLayer *)playerLayer {
    return _playerLayer;
}

- (void)setVideoGravity:(AVLayerVideoGravity)gravity {
    _playerLayer.videoGravity = gravity;
}

@end
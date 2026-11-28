//
//  VCMainViewController.m
//  NPQ VirtualCam App — Main control UI implementation
//
#import "VCMainViewController.h"
#import "VCVideoPreviewView.h"
#import "VCUtils.h"
#import "VCLogger.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <PhotosUI/PhotosUI.h>
#import <MobileCoreServices/MobileCoreServices.h>

#define kConfigKeyGlobalEnabled    @"GlobalEnabled"
#define kConfigKeyVideoPath        @"VideoPath"
#define kConfigKeyRotateDegrees    @"RotateDegrees"
#define kConfigKeyMirror           @"Mirror"
#define kConfigKeyFillMode         @"FillMode"
#define kConfigKeyTargetFPS        @"TargetFPS"
#define kConfigKeyLoop             @"Loop"
#define kConfigKeyAudioEnabled     @"AudioEnabled"

@interface VCMainViewController ()

@property (nonatomic, strong) VCVideoPreviewView *previewView;
@property (nonatomic, strong) UISwitch *enabledSwitch;
@property (nonatomic, strong) UILabel *videoPathLabel;
@property (nonatomic, strong) UIButton *selectVideoButton;
@property (nonatomic, strong) UIButton *clearVideoButton;
@property (nonatomic, strong) UISegmentedControl *rotateSegment;
@property (nonatomic, strong) UISwitch *mirrorSwitch;
@property (nonatomic, strong) UISegmentedControl *fillModeSegment;
@property (nonatomic, strong) UISegmentedControl *fpsSegment;
@property (nonatomic, strong) UISwitch *loopSwitch;
@property (nonatomic, strong) UISwitch *audioSwitch;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UILabel *engineStatsLabel;
@property (nonatomic, strong) UIActivityIndicatorView *loadingIndicator;

@property (nonatomic, assign) BOOL isLoadingVideo;
@property (nonatomic, strong) dispatch_source_t statsTimer;

@end

@implementation VCMainViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"NPQ VirtualCam";
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    [self setupUI];
    [self loadConfig];
    [self startStatsTimer];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self stopStatsTimer];
}

- (void)dealloc {
    [self stopStatsTimer];
}

// ---------------------------------------------------------------------------
// UI Setup
// ---------------------------------------------------------------------------

- (void)setupUI {
    UIScrollView *scrollView = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    scrollView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    scrollView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    [self.view addSubview:scrollView];

    UIView *contentView = [[UIView alloc] init];
    contentView.translatesAutoresizingMaskIntoConstraints = NO;
    [scrollView addSubview:contentView];

    NSLayoutConstraint *contentWidth = [contentView.widthAnchor constraintEqualToAnchor:scrollView.widthAnchor];
    contentWidth.priority = UILayoutPriorityRequired - 1;
    [contentWidth setActive:YES];

    [NSLayoutConstraint activate:@[
        contentView.topAnchor.constraintEqualToAnchor:scrollView.topAnchor,
        contentView.leadingAnchor.constraintEqualToAnchor:scrollView.leadingAnchor,
        contentView.trailingAnchor.constraintEqualToAnchor:scrollView.trailingAnchor,
        contentView.bottomAnchor.constraintEqualToAnchor:scrollView.bottomAnchor,
        contentView.widthAnchor.constraintEqualToAnchor:scrollView.widthAnchor
    ]];

    // --- Preview Section ---
    UIView *previewSection = [self createSectionHeader:@"Camera Preview"];
    self.previewView = [[VCVideoPreviewView alloc] init];
    self.previewView.translatesAutoresizingMaskIntoConstraints = NO;
    self.previewView.backgroundColor = [UIColor systemGray6Color];
    self.previewView.layer.cornerRadius = 12;
    self.previewView.clipsToBounds = YES;

    self.loadingIndicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.loadingIndicator.translatesAutoresizingMaskIntoConstraints = NO;
    self.loadingIndicator.hidesWhenStopped = YES;
    [self.previewView addSubview:self.loadingIndicator];

    [NSLayoutConstraint activate:@[
        self.loadingIndicator.centerXAnchor.constraintEqualToAnchor:self.previewView.centerXAnchor,
        self.loadingIndicator.centerYAnchor.constraintEqualToAnchor:self.previewView.centerYAnchor
    ]];

    // --- Controls Section ---
    UIView *controlsSection = [self createSectionHeader:@"Controls"];

    // Global Enable
    self.enabledSwitch = [self createSwitchWithTitle:@"Enable Virtual Camera"
                                             action:@selector(enabledSwitchChanged:)];
    self.enabledSwitch.onTintColor = [UIColor systemBlueColor];

    // Video Selection
    UIView *videoRow = [self createRowView];
    self.videoPathLabel = [self createLabelWithText:@"No video selected" color:[UIColor secondaryLabelColor]];
    self.videoPathLabel.numberOfLines = 2;
    self.videoPathLabel.font = [UIFont systemFontOfSize:14];

    self.selectVideoButton = [self createButtonWithTitle:@"Select Video" action:@selector(selectVideoTapped:)];
    self.clearVideoButton = [self createButtonWithTitle:@"Clear" action:@selector(clearVideoTapped:)];
    self.clearVideoButton.isHidden = YES;

    [videoRow addSubview:self.videoPathLabel];
    [videoRow addSubview:self.selectVideoButton];
    [videoRow addSubview:self.clearVideoButton];

    [NSLayoutConstraint activate:@[
        self.videoPathLabel.topAnchor.constraintEqualToAnchor:videoRow.topAnchor, constant:8],
        self.videoPathLabel.leadingAnchor.constraintEqualToAnchor:videoRow.leadingAnchor, constant:16],
        self.videoPathLabel.trailingAnchor.constraintEqualToAnchor:self.selectVideoButton.leadingAnchor, constant:-8],

        self.selectVideoButton.topAnchor.constraintEqualToAnchor:videoRow.topAnchor, constant:8],
        self.selectVideoButton.trailingAnchor.constraintEqualToAnchor:videoRow.trailingAnchor, constant:-16],
        self.selectVideoButton.widthAnchor.constraintEqualToConstant:100],
        self.selectVideoButton.heightAnchor.constraintEqualToConstant:36],

        self.clearVideoButton.topAnchor.constraintEqualToAnchor:self.selectVideoButton.bottomAnchor, constant:8],
        self.clearVideoButton.trailingAnchor.constraintEqualToAnchor:videoRow.trailingAnchor, constant:-16],
        self.clearVideoButton.widthAnchor.constraintEqualToConstant:100],
        self.clearVideoButton.heightAnchor.constraintEqualToConstant:36],
        self.clearVideoButton.bottomAnchor.constraintEqualToAnchor:videoRow.bottomAnchor, constant:-8]
    ];

    // Rotation
    self.rotateSegment = [self createSegmentedControlWithItems:@[@"0°", @"90°", @"180°", @"270°"]
                                                       action:@selector(rotateSegmentChanged:)];
    self.rotateSegment.selectedSegmentIndex = 0;

    // Mirror
    self.mirrorSwitch = [self createSwitchWithTitle:@"Mirror Horizontally"
                                             action:@selector(mirrorSwitchChanged:)];

    // Fill Mode
    self.fillModeSegment = [self createSegmentedControlWithItems:@[@"Fit (Aspect Fit)", @"Fill (Aspect Fill)"]
                                                          action:@selector(fillModeSegmentChanged:)];
    self.fillModeSegment.selectedSegmentIndex = 0;

    // FPS
    self.fpsSegment = [self createSegmentedControlWithItems:@[@"24", @"25", @"30", @"60"]
                                                     action:@selector(fpsSegmentChanged:)];
    self.fpsSegment.selectedSegmentIndex = 2; // 30 FPS default

    // Loop
    self.loopSwitch = [self createSwitchWithTitle:@"Loop Video"
                                           action:@selector(loopSwitchChanged:)];

    // Audio (placeholder - not implemented in engine yet)
    self.audioSwitch = [self createSwitchWithTitle:@"Audio Passthrough (not implemented)"
                                           action:@selector(audioSwitchChanged:)];
    self.audioSwitch.enabled = NO;

    // --- Status Section ---
    UIView *statusSection = [self createSectionHeader:@"Status"];
    self.statusLabel = [self createLabelWithText:@"Initializing..." color:[UIColor labelColor]];
    self.statusLabel.font = [UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular];
    self.statusLabel.numberOfLines = 0;

    self.engineStatsLabel = [self createLabelWithText:@"Engine: idle" color:[UIColor secondaryLabelColor]];
    self.engineStatsLabel.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
    self.engineStatsLabel.numberOfLines = 0;

    // --- Stack all views ---
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
        previewSection,
        self.previewView,
        controlsSection,
        self.enabledSwitch,
        videoRow,
        [self createLabeledRow:@"Rotation", self.rotateSegment],
        self.mirrorSwitch,
        [self createLabeledRow:@"Fill Mode", self.fillModeSegment],
        [self createLabeledRow:@"Target FPS", self.fpsSegment],
        self.loopSwitch,
        self.audioSwitch,
        statusSection,
        self.statusLabel,
        self.engineStatsLabel
    ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 16;
    stack.alignment = UIStackViewAlignmentFill;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.setCustomSpacing(24, afterView: previewSection);
    stack.setCustomSpacing(24, afterView: controlsSection);
    stack.setCustomSpacing(24, afterView: statusSection);

    [contentView addSubview:stack];

    [NSLayoutConstraint activate:@[
        stack.topAnchor.constraintEqualToAnchor:contentView.topAnchor, constant:20],
        stack.leadingAnchor.constraintEqualToAnchor:contentView.leadingAnchor, constant:16],
        stack.trailingAnchor.constraintEqualToAnchor:contentView.trailingAnchor, constant:-16],
        stack.bottomAnchor.constraintEqualToAnchor:contentView.bottomAnchor, constant:-20],

        self.previewView.heightAnchor.constraintEqualToAnchor:self.previewView.widthAnchor, multiplier:9.0/16.0],
        self.previewView.heightAnchor.constraintGreaterThanOrEqualToConstant:200]
    ];
}

// ---------------------------------------------------------------------------
// UI Helper Methods
// ---------------------------------------------------------------------------

- (UIView *)createSectionHeader:(NSString *)title {
    UILabel *label = [[UILabel alloc] init];
    label.text = title;
    label.font = [UIFont systemFontOfSize:20 weight:UIFontWeightSemibold];
    label.textColor = [UIColor labelColor];
    return label;
}

- (UIView *)createRowView {
    UIView *v = [[UIView alloc] init];
    v.translatesAutoresizingMaskIntoConstraints = NO;
    return v;
}

- (UIView *)createLabeledRow:(NSString *)labelText control:(UIView *)control {
    UIView *container = [[UIView alloc] init];
    container.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *label = [[UILabel alloc] init];
    label.text = labelText;
    label.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
    label.translatesAutoresizingMaskIntoConstraints = NO;

    control.translatesAutoresizingMaskIntoConstraints = NO;

    [container addSubview:label];
    [container addSubview:control];

    [NSLayoutConstraint activate:@[
        container.heightAnchor.constraintEqualToConstant:44],
        label.leadingAnchor.constraintEqualToAnchor:container.leadingAnchor],
        label.centerYAnchor.constraintEqualToAnchor:container.centerYAnchor],
        control.trailingAnchor.constraintEqualToAnchor:container.trailingAnchor],
        control.centerYAnchor.constraintEqualToAnchor:container.centerYAnchor]
    ];

    return container;
}

- (UILabel *)createLabelWithText:(NSString *)text color:(UIColor *)color {
    UILabel *l = [[UILabel alloc] init];
    l.text = text;
    l.textColor = color;
    l.translatesAutoresizingMaskIntoConstraints = NO;
    return l;
}

- (UISwitch *)createSwitchWithTitle:(NSString *)title action:(SEL)action {
    UIView *container = [[UIView alloc] init];
    container.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *label = [[UILabel alloc] init];
    label.text = title;
    label.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
    label.translatesAutoresizingMaskIntoConstraints = NO;

    UISwitch *sw = [[UISwitch alloc] init];
    sw.translatesAutoresizingMaskIntoConstraints = NO;
    [sw addTarget:self action:action forControlEvents:UIControlEventValueChanged];

    [container addSubview:label];
    [container addSubview:sw];

    [NSLayoutConstraint activate:@[
        container.heightAnchor.constraintEqualToConstant:44],
        label.leadingAnchor.constraintEqualToAnchor:container.leadingAnchor],
        label.centerYAnchor.constraintEqualToAnchor:container.centerYAnchor],
        sw.trailingAnchor.constraintEqualToAnchor:container.trailingAnchor],
        sw.centerYAnchor.constraintEqualToAnchor:container.centerYAnchor]
    ];

    // Store switch in container's tag for retrieval
    objc_setAssociatedObject(container, "switch", sw, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    return sw;
}

- (UIButton *)createButtonWithTitle:(NSString *)title action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    btn.setTitle(title, forState:UIControlStateNormal);
    btn.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    btn.layer.cornerRadius = 8;
    btn.clipsToBounds = YES;
    return btn;
}

- (UISegmentedControl *)createSegmentedControlWithItems:(NSArray *)items action:(SEL)action {
    UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:items];
    seg.translatesAutoresizingMaskIntoConstraints = NO;
    [seg addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    seg.heightAnchor.constraintEqualToConstant:36).active = YES;
    return seg;
}

// ---------------------------------------------------------------------------
// Config Load/Save
// ---------------------------------------------------------------------------

- (void)loadConfig {
    NSDictionary *config = VCLoadConfig();
    if (!config) config = @{};

    BOOL enabled = [config[kConfigKeyGlobalEnabled] boolValue];
    NSString *videoPath = config[kConfigKeyVideoPath];
    NSInteger rotate = [config[kConfigKeyRotateDegrees] integerValue];
    BOOL mirror = [config[kConfigKeyMirror] boolValue];
    NSInteger fillMode = [config[kConfigKeyFillMode] integerValue];
    NSInteger fps = [config[kConfigKeyTargetFPS] integerValue];
    BOOL loop = [config[kConfigKeyLoop] boolValue];
    BOOL audio = [config[kConfigKeyAudioEnabled] boolValue];

    self.enabledSwitch.on = enabled;
    self.rotateSegment.selectedSegmentIndex = [self rotateToIndex:rotate];
    self.mirrorSwitch.on = mirror;
    self.fillModeSegment.selectedSegmentIndex = fillMode;
    self.fpsSegment.selectedSegmentIndex = [self fpsToIndex:fps];
    self.loopSwitch.on = loop;
    self.audioSwitch.on = audio;

    if (videoPath && videoPath.length > 0) {
        self.videoPathLabel.text = [NSString stringWithFormat:@"%@", [NSURL fileURLWithPath:videoPath].lastPathComponent];
        self.clearVideoButton.isHidden = NO;
        [self loadVideoPreview:videoPath];
    } else {
        self.videoPathLabel.text = @"No video selected";
        self.clearVideoButton.isHidden = YES;
    }

    [self updateStatus];
}

- (void)saveConfig {
    NSMutableDictionary *config = [NSMutableDictionary dictionaryWithContentsOfFile:VCConfigFilePath()];
    if (!config) config = [NSMutableDictionary dictionary];

    config[kConfigKeyGlobalEnabled] = @(self.enabledSwitch.on);
    config[kConfigKeyRotateDegrees] = @([self indexToRotate:self.rotateSegment.selectedSegmentIndex]);
    config[kConfigKeyMirror] = @(self.mirrorSwitch.on);
    config[kConfigKeyFillMode] = @(self.fillModeSegment.selectedSegmentIndex);
    config[kConfigKeyTargetFPS] = @([self indexToFPS:self.fpsSegment.selectedSegmentIndex]);
    config[kConfigKeyLoop] = @(self.loopSwitch.on);
    config[kConfigKeyAudioEnabled] = @(self.audioSwitch.on);

    // VideoPath is set separately when video is selected/cleared

    BOOL ok = VCWriteConfig(config);
    if (ok) {
        [self postConfigChangedNotification];
    }
    [self updateStatus];
}

- (void)saveVideoPath:(NSString * _Nullable)path {
    NSMutableDictionary *config = [NSMutableDictionary dictionaryWithContentsOfFile:VCConfigFilePath()];
    if (!config) config = [NSMutableDictionary dictionary];

    if (path) {
        config[kConfigKeyVideoPath] = path;
    } else {
        [config removeObjectForKey:kConfigKeyVideoPath];
    }

    BOOL ok = VCWriteConfig(config);
    if (ok) {
        [self postConfigChangedNotification];
    }
}

- (void)postConfigChangedNotification {
    // Post Darwin notification to alert injected tweak
    notify_post("com.npq.virtualcam.config.changed");
}

// ---------------------------------------------------------------------------
// Action Handlers
// ---------------------------------------------------------------------------

- (void)enabledSwitchChanged:(UISwitch *)sender {
    [self saveConfig];
}

- (void)selectVideoTapped:(UIButton *)sender {
    if (@available(iOS 14, *)) {
        var config = PHPickerConfiguration.new;
        config.filter = PHPickerFilter.videos;
        config.selectionLimit = 1;
        var picker = PHPickerViewController(configuration: config);
        picker.delegate = self;
        [self presentViewController:picker animated:YES completion:nil];
    } else {
        // Fallback for iOS 13: document picker
        UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[(NSString *)kUTTypeMovie, (NSString *)kUTTypeMPEG4]
                                                                                                inMode:UIDocumentPickerModeImport];
        picker.delegate = self;
        picker.allowsMultipleSelection = NO;
        [self presentViewController:picker animated:YES completion:nil];
    }
}

- (void)clearVideoTapped:(UIButton *)sender {
    self.videoPathLabel.text = @"No video selected";
    self.clearVideoButton.isHidden = YES;
    self.previewView.playerItem = nil;
    [self saveVideoPath:nil];
    [self updateStatus];
}

- (void)rotateSegmentChanged:(UISegmentedControl *)sender {
    [self saveConfig];
}

- (void)mirrorSwitchChanged:(UISwitch *)sender {
    [self saveConfig];
}

- (void)fillModeSegmentChanged:(UISegmentedControl *)sender {
    [self saveConfig];
}

- (void)fpsSegmentChanged:(UISegmentedControl *)sender {
    [self saveConfig];
}

- (void)loopSwitchChanged:(UISwitch *)sender {
    [self saveConfig];
}

- (void)audioSwitchChanged:(UISwitch *)sender {
    [self saveConfig];
}

// ---------------------------------------------------------------------------
// PHPickerViewControllerDelegate (iOS 14+)
// ---------------------------------------------------------------------------

- (void)picker:(PHPickerViewController *)picker didFinishPickingResults:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];

    if (results.count == 0) return;

    PHPickerResult *result = results.firstObject;
    if ([result.itemProvider canLoadObjectOfClass:[NSURL class]]) {
        [self.loadingIndicator startAnimating];
        self.isLoadingVideo = YES;
        [self updateStatus];

        [result.itemProvider loadFileRepresentationForTypeIdentifier:(NSString *)kUTTypeMovie
                                                          completionHandler:^(NSURL * _Nullable url, NSError * _Nullable error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                self.loadingIndicator.stopAnimating();
                self.isLoadingVideo = NO;

                if (error || !url) {
                    VCLogError(@"Failed to load video: %@", error);
                    [self showAlert:@"Error" message:error.localizedDescription];
                    [self updateStatus];
                    return;
                }

                // Copy to app's shared directory for persistence
                NSString *destPath = VCCopyVideoToSharedDirectory(url);
                if (!destPath) {
                    [self showAlert:@"Error" message:@"Failed to copy video to shared directory"];
                    [self updateStatus];
                    return;
                }

                self.videoPathLabel.text = [url lastPathComponent];
                self.clearVideoButton.hidden = NO;
                [self loadVideoPreview:destPath];
                [self saveVideoPath:destPath];
                [self updateStatus];
            });
        }];
    }
}

// ---------------------------------------------------------------------------
// UIDocumentPickerDelegate (iOS 13 fallback)
// ---------------------------------------------------------------------------

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (urls.count == 0) return;

    NSURL *url = urls.firstObject;
    [self.loadingIndicator startAnimating];
    self.isLoadingVideo = YES;
    [self updateStatus];

    // Start accessing security-scoped resource
    BOOL success = [url startAccessingSecurityScopedResource];
    if (!success) {
        VCLogWarn(@"Could not start accessing security-scoped resource");
    }

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSString *destPath = VCCopyVideoToSharedDirectory(url);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (success) [url stopAccessingSecurityScopedResource];

            self.loadingIndicator.stopAnimating();
            self.isLoadingVideo = NO;

            if (!destPath) {
                [self showAlert:@"Error" message:@"Failed to copy video to shared directory"];
                [self updateStatus];
                return;
            }

            self.videoPathLabel.text = [url lastPathComponent];
            self.clearVideoButton.hidden = NO;
            [self loadVideoPreview:destPath];
            [self saveVideoPath:destPath];
            [self updateStatus];
        });
    });
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    // User cancelled
}

// ---------------------------------------------------------------------------
// Video Preview
// ---------------------------------------------------------------------------

- (void)loadVideoPreview:(NSString *)path {
    NSURL *url = [NSURL fileURLWithPath:path];
    AVPlayerItem *item = [AVPlayerItem playerItemWithURL:url];
    self.previewView.playerItem = item;

    // Seek to middle for a representative frame
    CMTime duration = item.asset.duration;
    if (CMTIME_IS_VALID(duration) && duration.value > 0) {
        CMTime seekTime = CMTimeMakeWithSeconds(CMTimeGetSeconds(duration) / 2.0, duration.timescale);
        [item seekToTime:seekTime];
    }
}

// ---------------------------------------------------------------------------
// Stats Timer
// ---------------------------------------------------------------------------

- (void)startStatsTimer {
    self.statsTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(self.statsTimer,
                               DISPATCH_TIME_NOW,
                               1000000000ULL, // 1 second
                               100000000ULL); // 100ms leeway
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(self.statsTimer, ^{
        __strong typeof(self) strongSelf = weakSelf;
        if (strongSelf) {
            [strongSelf updateEngineStats];
        }
    });
    dispatch_resume(self.statsTimer);
}

- (void)stopStatsTimer {
    if (self.statsTimer) {
        dispatch_source_cancel(self.statsTimer);
        self.statsTimer = nil;
    }
}

- (void)updateEngineStats {
    // The engine runs in injected processes, not in this app.
    // We can't directly query it. Show config status instead.
    NSDictionary *config = VCLoadConfig();
    BOOL enabled = [config[kConfigKeyGlobalEnabled] boolValue];
    NSString *videoPath = config[kConfigKeyVideoPath];
    NSInteger fps = [config[kConfigKeyTargetFPS] integerValue];

    if (enabled && videoPath && videoPath.length > 0) {
        self.engineStatsLabel.text = [NSString stringWithFormat:
            @"Config: ON | Video: %@ | Target FPS: %ld",
            [NSURL fileURLWithPath:videoPath].lastPathComponent,
            (long)fps];
        self.engineStatsLabel.textColor = [UIColor systemGreenColor];
    } else if (enabled) {
        self.engineStatsLabel.text = @"Config: ON | Video: NOT SELECTED";
        self.engineStatsLabel.textColor = [UIColor systemOrangeColor];
    } else {
        self.engineStatsLabel.text = @"Config: OFF";
        self.engineStatsLabel.textColor = [UIColor systemRedColor];
    }
}

// ---------------------------------------------------------------------------
// Status Update
// ---------------------------------------------------------------------------

- (void)updateStatus {
    NSDictionary *config = VCLoadConfig();
    BOOL enabled = [config[kConfigKeyGlobalEnabled] boolValue];
    NSString *videoPath = config[kConfigKeyVideoPath];

    if (self.isLoadingVideo) {
        self.statusLabel.text = @"Loading video...";
        self.statusLabel.textColor = [UIColor systemBlueColor];
    } else if (!enabled) {
        self.statusLabel.text = @"Virtual Camera: DISABLED\nEnable switch above to activate.";
        self.statusLabel.textColor = [UIColor systemRedColor];
    } else if (!videoPath || videoPath.length == 0) {
        self.statusLabel.text = @"Virtual Camera: ENABLED\nNo video selected — tap 'Select Video'.";
        self.statusLabel.textColor = [UIColor systemOrangeColor];
    } else {
        self.statusLabel.text = [NSString stringWithFormat:
            @"Virtual Camera: ACTIVE\nVideo: %@\nInject into Camera app or any app using AVFoundation.",
            [NSURL fileURLWithPath:videoPath].lastPathComponent];
        self.statusLabel.textColor = [UIColor systemGreenColor];
    }
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

- (NSInteger)rotateToIndex:(NSInteger)degrees {
    switch (degrees) {
        case 90: return 1;
        case 180: return 2;
        case 270: return 3;
        default: return 0;
    }
}

- (NSInteger)indexToRotate:(NSInteger)index {
    switch (index) {
        case 1: return 90;
        case 2: return 180;
        case 3: return 270;
        default: return 0;
    }
}

- (NSInteger)fpsToIndex:(NSInteger)fps {
    switch (fps) {
        case 24: return 0;
        case 25: return 1;
        case 30: return 2;
        case 60: return 3;
        default: return 2;
    }
}

- (NSInteger)indexToFPS:(NSInteger)index {
    switch (index) {
        case 0: return 24;
        case 1: return 25;
        case 2: return 30;
        case 3: return 60;
        default: return 30;
    }
}

- (void)showAlert:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
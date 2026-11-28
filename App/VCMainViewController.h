//
//  VCMainViewController.h
//  NPQ VirtualCam App — Main control UI
//
#import <UIKit/UIKit.h>
#import <PhotosUI/PhotosUI.h>

NS_ASSUME_NONNULL_BEGIN

@interface VCMainViewController : UIViewController <PHPickerViewControllerDelegate,
                                                      UIDocumentPickerDelegate,
                                                      UINavigationControllerDelegate>

@end

NS_ASSUME_NONNULL_END
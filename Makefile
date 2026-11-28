ARCHS = arm64 arm64e
TARGET := iphone:clang:latest:16.0

# ---------------------------------------------------------------------------
# NPQ VirtualCam - Rootless (roothide, /var/jb) Theos build
#
# Two products from one project:
#   1. NPQVirtualCam.dylib   injected tweak (Substrate/Substitute/ElleKit
#                            filter format, see Tweak/NPQVirtualCam.plist)
#   2. NPQVirtualCamApp.app  standalone settings app -> /var/jb/Applications
#
# Both targets compile the SAME Core/ + Engine/ sources, so the media engine
# and the IPC layer are identical on both sides of the sandbox boundary.
#
# Build:  make package THEOS_PACKAGE_SCHEME=rootless
# With THEOS_PACKAGE_SCHEME=rootless theos sets THEOS_PACKAGE_INSTALL_PREFIX
# to /var/jb, therefore every path below (and inside layout/) is rooted at
# /var/jb automatically:
#   layout/Library/...  -> /var/jb/Library/...
#   /Applications       -> /var/jb/Applications
#   layout/var/...      -> /var/jb/var/...
# ---------------------------------------------------------------------------

include $(THEOS)/makefiles/common.mk

# ===========================================================================
# 1. THE TWEAK
# ===========================================================================
TWEAK_NAME = NPQVirtualCam

NPQVirtualCam_FILES = \
	Tweak/Tweak.xm \
	Tweak/VCDelegateProxy.m \
	Tweak/VCPhotoCaptureProxy.m \
	Core/VCUtils.m \
	Core/VCLogger.m \
	Core/VCIPCManager.m \
	Engine/VCVideoDecoder.m \
	Engine/VCSampleBufferFactory.m \
	Engine/VCFrameSource.m \
	Engine/VCFrameScheduler.m

NPQVirtualCam_CFLAGS = \
	-fobjc-arc \
	-Wno-deprecated-declarations \
	-Wno-nullability-completeness \
	-DNPQ_VCAM_TWEAK=1 \
	-ICore \
	-IEngine

NPQVirtualCam_FRAMEWORKS = \
	Foundation \
	UIKit \
	AVFoundation \
	CoreMedia \
	CoreVideo \
	CoreGraphics \
	MobileCoreServices \
	UniformTypeIdentifiers

include $(THEOS_MAKE_PATH)/tweak.mk

# ===========================================================================
# 2. THE CONTROL APP
# ===========================================================================
APPLICATION_NAME = NPQVirtualCamApp

NPQVirtualCamApp_FILES = \
	App/main.m \
	App/AppDelegate.m \
	App/VCMainViewController.m \
	App/VCVideoPreviewView.m \
	Core/VCUtils.m \
	Core/VCLogger.m \
	Core/VCIPCManager.m \
	Engine/VCVideoDecoder.m \
	Engine/VCSampleBufferFactory.m \
	Engine/VCFrameSource.m \
	Engine/VCFrameScheduler.m

NPQVirtualCamApp_CFLAGS = \
	-fobjc-arc \
	-Wno-deprecated-declarations \
	-Wno-nullability-completeness \
	-DNPQ_VCAM_APP=1 \
	-ICore \
	-IEngine

NPQVirtualCamApp_FRAMEWORKS = \
	Foundation \
	UIKit \
	AVFoundation \
	AVKit \
	CoreMedia \
	CoreVideo \
	CoreGraphics \
	Photos \
	PhotosUI \
	MobileCoreServices \
	UniformTypeIdentifiers

NPQVirtualCamApp_INFO_PLIST = layout/Applications/NPQVirtualCamApp.app/Info.plist
NPQVirtualCamApp_CODESIGN_FLAGS = -Sentitlements.plist
NPQVirtualCamApp_INSTALL_PATH = /Applications
NPQVirtualCamEntitlements = entitlements.plist

include $(THEOS_MAKE_PATH)/application.mk

after-package::
	@echo "==> Rootless .deb ready in ./packages/"
	@ls -1 packages/*.deb 2>/dev/null || true

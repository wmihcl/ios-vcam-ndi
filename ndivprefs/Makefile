#
# PreferenceBundle for the Settings app section (NDI source discovery/selection).
# Built for arm64 + arm64e because the Settings app runs as arm64e on A12+.
#
ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:14.0

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = NDIVCamPrefs
NDIVCamPrefs_INSTALL_PATH = /Library/PreferenceBundles

NDIVCamPrefs_FILES = NDIVRootListController.mm NDIVStreamStatusCell.mm ../ndi/NDIVBridge.m ../ndi/NDIVService.mm
NDIVCamPrefs_CFLAGS = -fobjc-arc -Wno-unused-function -I$(THEOS_PROJECT_DIR)/ndi
NDIVCamPrefs_CXXFLAGS = -fobjc-arc -std=c++17 -I$(THEOS_PROJECT_DIR)/ndi
NDIVCamPrefs_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore
NDIVCamPrefs_PRIVATE_FRAMEWORKS = Preferences

include $(THEOS_MAKE_PATH)/bundle.mk

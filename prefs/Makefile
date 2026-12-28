include $(THEOS)/makefiles/common.mk

ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:14.0

BUNDLE_NAME = VirtualCamPro

VirtualCamPro_FILES = VCPRootListController.m
VirtualCamPro_FRAMEWORKS = UIKit Foundation
VirtualCamPro_PRIVATE_FRAMEWORKS = Preferences
VirtualCamPro_INSTALL_PATH = /Library/PreferenceBundles
VirtualCamPro_CFLAGS = -fobjc-arc
VirtualCamPro_LDFLAGS = -Wl,-no_dead_strip_inits_and_terms

include $(THEOS_MAKE_PATH)/bundle.mk

# AVFCameraSupport — virtual camera for AVFoundation, now with an NDI source.
#
# Frames come from one of two places:
#   * NDI: the ndivcamrecv daemon (daemon/) receives the NDI stream and publishes
#     it into a shared-memory bridge; Tweak.x copies the newest slot (ndi/NDIVBridge.m).
#   * HTTP: the original AVAssetStreamAdapter (RTSP / HLS / MJPEG), unchanged.
#
# Build one package per scheme:
#   make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless   (default, /var/jb)
#   make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide   (needs roothide/theos)

THEOS_PACKAGE_SCHEME ?= rootless

# mediaserverd is arm64e on A12+ devices, so the tweak must be fat (arm64 + arm64e).
# The NDI SDK static library only ships an arm64 slice, so all NDI code lives in the
# separate daemon subproject (arm64 executable, theos builds its own ARCHS).
TARGET = iphone:clang:latest:14.0
ARCHS = arm64 arm64e

export ARCHS
export TARGET
export THEOS_PACKAGE_SCHEME

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = AVFCameraSupport

AVFCameraSupport_FILES = Tweak.x AVAssetStreamAdapter.m AntiDetection.x RuntimeProtection.x ndi/NDIVBridge.m
AVFCameraSupport_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -O3 -fvisibility=hidden -ffunction-sections -fdata-sections -I$(THEOS_PROJECT_DIR)/ndi
AVFCameraSupport_FRAMEWORKS = UIKit AVFoundation CoreMedia CoreVideo QuartzCore CoreGraphics CoreImage Foundation CoreLocation ImageIO MobileCoreServices Accelerate
AVFCameraSupport_LDFLAGS = -undefined dynamic_lookup -Wl,-dead_strip
AVFCameraSupport_INSTALL_PATH = /Library/MobileSubstrate/DynamicLibraries

SUBPROJECTS += prefs ndivprefs daemon

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/aggregate.mk

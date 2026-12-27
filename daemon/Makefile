# NDI receiver daemon: arm64 only (libndi_ios.a ships no arm64e slice).
ARCHS = arm64
TARGET = iphone:clang:latest:14.0

include $(THEOS)/makefiles/common.mk

TOOL_NAME = ndivcamrecv
ndivcamrecv_FILES = main.mm ../ndi/NDIVBridge.m objc_ios15_compat.S
ndivcamrecv_CFLAGS = -fobjc-arc -I$(THEOS_PROJECT_DIR)/sdk/ndi/include -I$(THEOS_PROJECT_DIR)/ndi -Wno-deprecated-declarations
ndivcamrecv_CXXFLAGS = -fobjc-arc -std=c++17 -I$(THEOS_PROJECT_DIR)/sdk/ndi/include -I$(THEOS_PROJECT_DIR)/ndi -Wno-deprecated-declarations
ndivcamrecv_LDFLAGS = -L$(THEOS_PROJECT_DIR)/sdk/ndi/lib -lndi_ios -lz -lc++ -Wl,-w
ndivcamrecv_FRAMEWORKS = Foundation CoreMedia CoreVideo CoreImage CoreGraphics QuartzCore Accelerate AudioToolbox VideoToolbox Security ImageIO
ndivcamrecv_INSTALL_PATH = /usr/libexec

# launchd runs this binary as a plain daemon; without these entitlements it is
# SIGKILLed (exit 137) on start and gets EPERM on the shared files.
ndivcamrecv_CODESIGN_FLAGS = -S$(THEOS_PROJECT_DIR)/daemon/entitlements.plist

include $(THEOS_MAKE_PATH)/tool.mk

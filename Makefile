TARGET := iphone:clang:latest:14.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = FreeFire

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = ffesp
ffesp_FILES = Tweak.xm
ffesp_CFLAGS = -fobjc-arc -std=c++17 -Wno-unused-function -Wno-unused-variable -Wno-unused-but-set-variable -Wno-unused-parameter
ffesp_FRAMEWORKS = UIKit QuartzCore CoreGraphics AudioToolbox
ffesp_LDFLAGS = -undefined dynamic_lookup

include $(THEOS_MAKE_PATH)/tweak.mk

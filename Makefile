TARGET := iphone:clang:latest:14.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = FFEsp
FFEsp_FILES = Tweak.xm
FFEsp_CFLAGS = -fobjc-arc -std=c++17 -O2
FFEsp_FRAMEWORKS = UIKit QuartzCore Foundation

include $(THEOS)/makefiles/tweak.mk

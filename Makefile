# Build with Theos on macOS.
# Result: ark2native.dylib, put it in the game .app folder.

ARCHS = arm64
TARGET = iphone:clang:latest:12.0

ifeq ($(THEOS), )
	export THEOS=/var/mobile/theos
endif

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = ark2native
ark2native_FILES = Tweak.mm
ark2native_CFLAGS = -fobjc-arc -fvisibility=hidden
ark2native_CCFLAGS = -fobjc-arc -fvisibility=hidden -std=c++11
ark2native_FRAMEWORKS = Foundation JavaScriptCore

include $(THEOS_MAKE_PATH)/tweak.mk

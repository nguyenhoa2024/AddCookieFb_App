export THEOS_PACKAGE_SCHEME = rootless
TARGET := iphone:clang:latest:14.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = Facebook

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = FBRegSniff
FBRegSniff_FILES = Tweak.xm
FBRegSniff_FRAMEWORKS = Foundation DeviceCheck
FBRegSniff_CFLAGS = -fobjc-arc -Os -fvisibility=hidden
FBRegSniff_LDFLAGS = -Wl,-x

include $(THEOS)/makefiles/tweak.mk

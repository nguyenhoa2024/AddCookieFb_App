export THEOS_PACKAGE_SCHEME = rootless
TARGET := iphone:clang:latest:14.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = Facebook

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = FBIntSniff
FBIntSniff_FILES = Tweak.xm
FBIntSniff_FRAMEWORKS = Foundation
FBIntSniff_CFLAGS = -fobjc-arc -Os -fvisibility=hidden
FBIntSniff_LDFLAGS = -Wl,-x

include $(THEOS)/makefiles/tweak.mk

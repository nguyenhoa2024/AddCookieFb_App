export THEOS_PACKAGE_SCHEME = rootless
TARGET := iphone:clang:latest:14.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = MobileSafari Facebook

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = SafariCookie
SafariCookie_FILES = Tweak.xm
SafariCookie_FRAMEWORKS = Foundation UIKit WebKit
SafariCookie_CFLAGS = -fobjc-arc -Os -fvisibility=hidden
SafariCookie_LDFLAGS = -Wl,-x

include $(THEOS)/makefiles/tweak.mk

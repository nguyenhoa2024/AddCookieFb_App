# Build dylib cho ban TIPA (nojb). Chi can .dylib de azule nhet vao IPA Facebook.
# Khong dong .deb, khong can ellekit (ca 2 tweak chi %ctor, khong %hook).
# Ra: .theos/obj/rootless/FBTokenLoginTipa.dylib  (fat arm64 + arm64e)
export THEOS_PACKAGE_SCHEME = rootless
TARGET := iphone:clang:latest:14.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = Facebook

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = FBTokenLoginTipa
FBTokenLoginTipa_FILES = FBTokenLogin.xm
FBTokenLoginTipa_FRAMEWORKS = Foundation Security UIKit
FBTokenLoginTipa_CFLAGS = -fobjc-arc -Os -fvisibility=hidden
FBTokenLoginTipa_LDFLAGS = -Wl,-x

include $(THEOS)/makefiles/tweak.mk

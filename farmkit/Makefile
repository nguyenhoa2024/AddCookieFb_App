TARGET := iphone:clang:latest:14.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = FBFarmKit
FBFarmKit_FILES = main.m
FBFarmKit_FRAMEWORKS = UIKit Foundation Security AVFoundation
FBFarmKit_CFLAGS = -fobjc-arc

include $(THEOS)/makefiles/application.mk

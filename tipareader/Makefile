TARGET := iphone:clang:latest:14.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = FBTokenReader
FBTokenReader_FILES = main.m
FBTokenReader_FRAMEWORKS = UIKit Foundation Security AVFoundation
FBTokenReader_CFLAGS = -fobjc-arc

include $(THEOS)/makefiles/application.mk

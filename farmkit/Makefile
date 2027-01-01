TARGET := iphone:clang:latest:14.0
# CHI arm64: app arm64e-only (bên-thứ-ba) văng ngay khi mở trên TrollStore (ABI arm64e ko ổn định).
# arm64 chạy trên mọi máy A7-A17. ĐỪNG thêm arm64e lại.
ARCHS = arm64

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = FBFarmKit
FBFarmKit_FILES = main.m
FBFarmKit_FRAMEWORKS = UIKit Foundation Security AVFoundation UserNotifications BackgroundTasks
FBFarmKit_CFLAGS = -fobjc-arc

include $(THEOS)/makefiles/application.mk

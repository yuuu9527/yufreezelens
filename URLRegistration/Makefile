DEBUG = 0
FINALPACKAGE = 1
ARCHS = arm64 arm64e
include ../YuFreezeLensBuild.mk
include $(THEOS)/makefiles/common.mk
APPLICATION_NAME = YuFreezeLensRegistration
YuFreezeLensRegistration_FILES = main.m
YuFreezeLensRegistration_CFLAGS = -fobjc-arc -Wall -Werror -I../Sources
YuFreezeLensRegistration_FRAMEWORKS = UIKit Foundation
YuFreezeLensRegistration_RESOURCE_FILES = Info.plist
include $(THEOS_MAKE_PATH)/application.mk

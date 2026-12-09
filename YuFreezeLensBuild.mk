DEBUG ?= 0
FINALPACKAGE ?= 1
ARCHS = arm64 arm64e

TARGET = iphone:clang:16.5:15.0
ifneq ($(THEOS_PACKAGE_SCHEME),roothide)
$(error YuFreezeLens is built only for Roothide)
endif

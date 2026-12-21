TARGET := iphone:clang:16.5:15.0
ARCHS := arm64 arm64e

THEOS_PACKAGE_SCHEME := roothide

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = KeyboardToolsPrefs
KeyboardToolsPrefs_FILES = KBTRootListController.m
KeyboardToolsPrefs_FRAMEWORKS = UIKit
KeyboardToolsPrefs_PRIVATE_FRAMEWORKS = Preferences
KeyboardToolsPrefs_INSTALL_PATH = /Library/PreferenceBundles
KeyboardToolsPrefs_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/bundle.mk

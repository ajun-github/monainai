TARGET := iphone:clang:16.5:15.0
ARCHS := arm64 arm64e
INSTALL_TARGET_PROCESSES := SpringBoard

# RootHide (roothide) jailbreak package
THEOS_PACKAGE_SCHEME := roothide
export THEOS_PACKAGE_SCHEME

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = KeyboardTools
KeyboardTools_FILES = Tweak.x KBKeyboardToolbar.m KBPreferences.m
KeyboardTools_FRAMEWORKS = UIKit Foundation
KeyboardTools_CFLAGS = -fobjc-arc

SUBPROJECTS += prefs

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/aggregate.mk

TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = FLXhsVoice
FLXhsVoice_FILES = Tweak.xm MVSpeech.m MVLicense.m
FLXhsVoice_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-error=arc-retain-cycles -Wno-unused-function -Wno-error=unused-function -DMV_APP_KEY=xhs
FLXhsVoice_FRAMEWORKS = UIKit AVFoundation CoreMedia AudioToolbox

include $(THEOS_MAKE_PATH)/tweak.mk

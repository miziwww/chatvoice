TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = FLWanjiLicense
FLWanjiLicense_FILES = WanjiGate.xm MVLicense.m
FLWanjiLicense_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-error=arc-retain-cycles -Wno-unused-function -Wno-error=unused-function -DMV_APP_KEY=wanji
FLWanjiLicense_FRAMEWORKS = UIKit

include $(THEOS_MAKE_PATH)/tweak.mk

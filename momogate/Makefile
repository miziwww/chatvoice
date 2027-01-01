TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = FLMomoLicense
FLMomoLicense_FILES = MomoGate.xm MVLicense.m
FLMomoLicense_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-error=arc-retain-cycles -Wno-unused-function -Wno-error=unused-function -DMV_APP_KEY=momo
FLMomoLicense_FRAMEWORKS = UIKit

include $(THEOS_MAKE_PATH)/tweak.mk

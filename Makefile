TARGET := iphone:clang:latest:14.0
ARCHS := arm64

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = OCRTranslator

OCRTranslator_FILES = Tweak.xm
OCRTranslator_CFLAGS = -fobjc-arc
OCRTranslator_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore Vision

include $(THEOS_MAKE_PATH)/tweak.mk

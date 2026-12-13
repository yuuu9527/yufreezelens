DEBUG = 0
FINALPACKAGE = 1

ARCHS = arm64 arm64e

# Share the SDK and deployment targets with the PreferenceBundle.
include YuFreezeLensBuild.mk
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = YuFreezeLens YuFreezeLensURL
YuFreezeLens_FILES = Hooks/YuFreezeLensMain.xm Sources/YuFreezeLensBroker.m Sources/YuFreezeLensViewController.m Sources/YuFreezeLensGlassView.m Sources/YuFreezeLensCommand.m
YuFreezeLens_CFLAGS = -fobjc-arc -Wall -Werror -I./Headers -I./Sources
YuFreezeLens_FRAMEWORKS = UIKit Foundation CoreFoundation QuartzCore Metal MetalKit
YuFreezeLens_LIBRARIES = substrate

# A tiny URL bridge covers callers of URL APIs, including Shortcuts. It does not contain the image UI.
YuFreezeLensURL_FILES = Hooks/YuFreezeLensURL.xm Sources/YuFreezeLensCommand.m
YuFreezeLensURL_CFLAGS = -fobjc-arc -Wall -Werror -I./Sources
YuFreezeLensURL_FRAMEWORKS = UIKit Foundation CoreFoundation
YuFreezeLensURL_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS = URLRegistration
include $(THEOS_MAKE_PATH)/aggregate.mk



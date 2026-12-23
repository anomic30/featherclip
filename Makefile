APP     := build/Featherclip.app
BIN     := $(APP)/Contents/MacOS
VERSION := $(shell /usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)
DMG     := build/Featherclip-$(VERSION).dmg
FLAGS   := -std=c++20 -Os -flto -fno-exceptions -fno-rtti -Wall -Wextra -Wno-unused-parameter \
           -arch arm64 -arch x86_64 -mmacosx-version-min=13.0 -Wl,-dead_strip

$(APP): $(wildcard src/*) $(wildcard assets/*) Info.plist Makefile
	rm -rf $(APP) && mkdir -p $(BIN) $(APP)/Contents/Resources
	cp Info.plist $(APP)/Contents/
	cp assets/AppIcon.icns assets/MenuIcon*.png $(APP)/Contents/Resources/
	clang++ $(FLAGS) src/watcher.cpp -framework Carbon -framework ImageIO -o $(BIN)/Featherclip
	clang++ $(FLAGS) -fobjc-arc src/picker.mm -framework Cocoa -framework ImageIO \
	  -framework ServiceManagement -o $(BIN)/FeatherclipPicker
	clang++ $(FLAGS) -fobjc-arc src/menu.mm -framework Cocoa -o $(BIN)/FeatherclipMenu
	strip -x $(BIN)/*
	codesign -f -s - $(BIN)/FeatherclipPicker $(BIN)/FeatherclipMenu
	codesign -f -s - $(APP)

dmg: $(APP)
	rm -rf build/dmg $(DMG) && mkdir -p build/dmg
	cp -R $(APP) build/dmg/ && ln -s /Applications build/dmg/Applications
	hdiutil create -quiet -volname Featherclip -srcfolder build/dmg -format UDZO $(DMG)
	rm -rf build/dmg
	@echo $(DMG)

clean:
	rm -rf build
.PHONY: dmg clean

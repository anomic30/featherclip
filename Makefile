APP   := build/Featherclip.app
BIN   := $(APP)/Contents/MacOS
FLAGS := -std=c++20 -Os -flto -fno-exceptions -fno-rtti -Wall -Wextra -Wno-unused-parameter \
         -mmacosx-version-min=13.0 -Wl,-dead_strip

$(APP): src/watcher.cpp src/picker.mm src/store.h Info.plist Makefile
	rm -rf $(APP) && mkdir -p $(BIN)
	cp Info.plist $(APP)/Contents/
	clang++ $(FLAGS) src/watcher.cpp -framework Carbon -o $(BIN)/Featherclip
	clang++ $(FLAGS) -fobjc-arc src/picker.mm -framework Cocoa -framework ImageIO \
	  -framework ServiceManagement -o $(BIN)/FeatherclipPicker
	strip -x $(BIN)/*
	codesign -f -s - $(BIN)/FeatherclipPicker
	codesign -f -s - $(APP)

clean:
	rm -rf build
.PHONY: clean

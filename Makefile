.PHONY: build release run clean

build:
	swift build
	mkdir -p build/Lector.app/Contents/MacOS
	mkdir -p build/Lector.app/Contents/Resources
	cp .build/debug/Lector build/Lector.app/Contents/MacOS/Lector
	cp Info.plist build/Lector.app/Contents/Info.plist

release:
	swift build -c release
	mkdir -p build/Lector.app/Contents/MacOS
	mkdir -p build/Lector.app/Contents/Resources
	cp .build/release/Lector build/Lector.app/Contents/MacOS/Lector
	cp Info.plist build/Lector.app/Contents/Info.plist

run: build
	open build/Lector.app

clean:
	swift package clean
	rm -rf build/

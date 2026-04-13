.PHONY: build release run clean

build:
	swift build
	codesign --force --sign "Apple Development: Queau Jocelin (4H899MYBZC)" --identifier com.joce.lector .build/debug/Lector
	mkdir -p build/Lector.app/Contents/MacOS
	mkdir -p build/Lector.app/Contents/Resources
	ln -f .build/debug/Lector build/Lector.app/Contents/MacOS/Lector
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

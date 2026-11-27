PREFIX ?= $(HOME)/.local

.PHONY: build app run-app dmg test install uninstall clean

build:
	swift build -c release

app: build
	./scripts/build-app.sh

run-app: app
	open "dist/Mouse Keeper.app"

dmg: build
	./scripts/build-dmg.sh

test: build
	bash tests/smoke.sh

install:
	PREFIX="$(PREFIX)" ./install.sh

uninstall:
	PREFIX="$(PREFIX)" ./install.sh --uninstall

clean:
	swift package clean
	rm -rf build dist

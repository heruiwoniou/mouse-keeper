PREFIX ?= $(HOME)/.local

.PHONY: build app run-app dmg test test-ci install uninstall clean

build:
	swift build -c release

app: build
	./scripts/build-app.sh

run-app: app
	open "dist/Mouse Keeper.app"

dmg: build
	./scripts/build-dmg.sh

test: build
	MOUSE_KEEPER_TEST_NUDGE=1 bash tests/smoke.sh

test-ci: build
	MOUSE_KEEPER_TEST_NUDGE=0 bash tests/smoke.sh

install:
	PREFIX="$(PREFIX)" ./install.sh

uninstall:
	PREFIX="$(PREFIX)" ./install.sh --uninstall

clean:
	swift package clean
	rm -rf build dist

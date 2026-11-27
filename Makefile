PREFIX ?= $(HOME)/.local

.PHONY: build test install uninstall clean

build:
	swift build -c release

test: build
	bash tests/smoke.sh

install:
	PREFIX="$(PREFIX)" ./install.sh

uninstall:
	PREFIX="$(PREFIX)" ./install.sh --uninstall

clean:
	swift package clean

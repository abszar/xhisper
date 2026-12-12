# Makefile for xhisper

CC = gcc
CFLAGS = -O2 -Wall -Wextra
PREFIX = /usr/local
BINDIR = $(PREFIX)/bin
UNAME := $(shell uname)

ifeq ($(UNAME),Darwin)
# macOS: the native parts live in one Swift app, Xhisper.app (see macos/).
APP = build/Xhisper.app
APP_BIN = $(APP)/Contents/MacOS/Xhisper
APP_SOURCES = $(wildcard macos/*.swift)
# MediaRemote (pause-media) must run inside Apple-signed perl, so it is a
# separate library the app hands to /usr/bin/perl. See macos/media/.
MEDIA_SOURCES = macos/media/XhisperMedia.swift
MEDIA_LIB = $(APP)/Contents/Frameworks/libXhisperMedia.dylib
LOGIC_SOURCES = macos/Runtime.swift macos/Config.swift macos/LevelMeter.swift macos/HistoryStore.swift macos/HistoryLayout.swift macos/StatsStore.swift macos/StatsSummary.swift macos/StatsFormat.swift macos/PillLayout.swift macos/PillPocket.swift macos/IconPalette.swift macos/HotkeyLogic.swift macos/MenuBarLogic.swift macos/FocusLogic.swift
SWIFTFLAGS = -O -swift-version 5 -target $(shell uname -m)-apple-macos13.0
# A stable signature keeps the Accessibility / Input Monitoring grants across
# rebuilds; ad-hoc (-) changes identity each time. See macos/make-cert.sh.
SIGN_ID := $(shell security find-identity -v -p codesigning 2>/dev/null | grep -q '"xhisper Code Signing"' && echo 'xhisper Code Signing' || echo -)
INSTALL_USER ?= $(or $(SUDO_USER),$(shell stat -f %Su /dev/console))
INSTALL_HOME = $(shell dscl . -read /Users/$(INSTALL_USER) NFSHomeDirectory | awk '{print $$2}')
AGENT = io.github.abszar.xhisper.hotkey
# The menu bar button (Xhisper menubar), its own process and agent.
MENUBAR_AGENT = io.github.abszar.xhisper.menubar
APPLICATIONS = $(DESTDIR)/Applications

all: $(APP_BIN)

$(APP_BIN): $(APP_SOURCES) $(MEDIA_SOURCES) macos/Info.plist
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Frameworks
	cp macos/Info.plist $(APP)/Contents/Info.plist
	swiftc $(SWIFTFLAGS) -emit-library -module-name XhisperMedia $(MEDIA_SOURCES) -o $(MEDIA_LIB)
	codesign --force --sign "$(SIGN_ID)" $(MEDIA_LIB)
	swiftc $(SWIFTFLAGS) $(APP_SOURCES) -o $(APP_BIN)
	codesign --force --sign "$(SIGN_ID)" --identifier io.github.abszar.xhisper $(APP)

build/selftest: $(LOGIC_SOURCES) macos/tests/main.swift
	mkdir -p build
	swiftc -swift-version 5 $(LOGIC_SOURCES) macos/tests/main.swift -o build/selftest

check: build/selftest
	build/selftest
	@if [ -d tests ]; then python3 -m unittest discover -s tests -v; fi

# Never builds: under sudo that would ad-hoc sign as root (TCC grants dropped,
# root-owned build/). Build first as your user with plain `make`.
install:
	@if [ ! -f $(APP_BIN) ] || [ -n "$$(find $(APP_SOURCES) $(MEDIA_SOURCES) macos/Info.plist -newer $(APP_BIN) 2>/dev/null)" ]; then \
	  echo "Run 'make' as your user first (signing needs your keychain)"; exit 1; fi
	install -d $(DESTDIR)$(BINDIR)
	install -m 755 xhisper.sh $(DESTDIR)$(BINDIR)/xhisper
	install -m 755 xhisper-learn $(DESTDIR)$(BINDIR)/xhisper-learn
	-launchctl bootout gui/$$(id -u $(INSTALL_USER))/$(AGENT) 2>/dev/null
	-launchctl bootout gui/$$(id -u $(INSTALL_USER))/$(MENUBAR_AGENT) 2>/dev/null
	rm -rf $(APPLICATIONS)/Xhisper.app
	ditto $(APP) $(APPLICATIONS)/Xhisper.app
	for sub in notify history hotkey; do \
	  printf '#!/bin/sh\nexec /Applications/Xhisper.app/Contents/MacOS/Xhisper %s "$$@"\n' $$sub > $(DESTDIR)$(BINDIR)/xhisper-$$sub; \
	  chmod 755 $(DESTDIR)$(BINDIR)/xhisper-$$sub; \
	done
	install -d -o $(INSTALL_USER) $(INSTALL_HOME)/Library/LaunchAgents
	install -m 644 -o $(INSTALL_USER) macos/$(AGENT).plist $(INSTALL_HOME)/Library/LaunchAgents/$(AGENT).plist
	install -m 644 -o $(INSTALL_USER) macos/$(MENUBAR_AGENT).plist $(INSTALL_HOME)/Library/LaunchAgents/$(MENUBAR_AGENT).plist
	launchctl bootstrap gui/$$(id -u $(INSTALL_USER)) $(INSTALL_HOME)/Library/LaunchAgents/$(AGENT).plist
	launchctl bootstrap gui/$$(id -u $(INSTALL_USER)) $(INSTALL_HOME)/Library/LaunchAgents/$(MENUBAR_AGENT).plist

uninstall:
	-launchctl bootout gui/$$(id -u $(INSTALL_USER))/$(AGENT) 2>/dev/null
	-launchctl bootout gui/$$(id -u $(INSTALL_USER))/$(MENUBAR_AGENT) 2>/dev/null
	rm -f $(INSTALL_HOME)/Library/LaunchAgents/$(AGENT).plist $(INSTALL_HOME)/Library/LaunchAgents/$(MENUBAR_AGENT).plist
	rm -rf $(APPLICATIONS)/Xhisper.app
	rm -f $(DESTDIR)$(BINDIR)/xhisper $(DESTDIR)$(BINDIR)/xhisper-learn
	rm -f $(DESTDIR)$(BINDIR)/xhisper-notify $(DESTDIR)$(BINDIR)/xhisper-history $(DESTDIR)$(BINDIR)/xhisper-hotkey

else
all: xhispertool test

xhispertool: xhispertool.c
	$(CC) $(CFLAGS) xhispertool.c -o xhispertool
	ln -sf xhispertool xhispertoold

test: test.c
	$(CC) $(CFLAGS) test.c -o test

check:
	@if [ -d tests ]; then python3 -m unittest discover -s tests -v; fi

install: xhispertool xhisper.sh xhisper-notify xhisper-hotkey xhisper-tray xhisper-history xhisper-learn
	install -d $(DESTDIR)$(BINDIR)
	install -m 755 xhispertool $(DESTDIR)$(BINDIR)/xhispertool
	ln -sf xhispertool $(DESTDIR)$(BINDIR)/xhispertoold
	install -m 755 xhisper.sh $(DESTDIR)$(BINDIR)/xhisper
	install -m 755 xhisper-notify $(DESTDIR)$(BINDIR)/xhisper-notify
	install -m 755 xhisper-hotkey $(DESTDIR)$(BINDIR)/xhisper-hotkey
	install -m 755 xhisper-tray $(DESTDIR)$(BINDIR)/xhisper-tray
	install -m 755 xhisper-history $(DESTDIR)$(BINDIR)/xhisper-history
	install -m 755 xhisper-learn $(DESTDIR)$(BINDIR)/xhisper-learn

uninstall:
	rm -f $(DESTDIR)$(BINDIR)/xhisper
	rm -f $(DESTDIR)$(BINDIR)/xhispertool
	rm -f $(DESTDIR)$(BINDIR)/xhispertoold
	rm -f $(DESTDIR)$(BINDIR)/xhisper-notify
	rm -f $(DESTDIR)$(BINDIR)/xhisper-hotkey
	rm -f $(DESTDIR)$(BINDIR)/xhisper-tray
	rm -f $(DESTDIR)$(BINDIR)/xhisper-history
	rm -f $(DESTDIR)$(BINDIR)/xhisper-learn
endif

clean:
	rm -f xhispertool xhispertoold test
	rm -rf build

.PHONY: all install uninstall clean check

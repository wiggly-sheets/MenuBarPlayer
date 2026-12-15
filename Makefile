# MenuBarPlayer — build interface.
#
# `make` prints the list of targets. Every target is phony.

APP_NAME     = MenuBarPlayer
BUNDLE_ID    = com.zm.menubarplayer
BUILD_DIR    = build
DIST_DIR     = dist
RELEASE_DIR  = release
# /Applications, not ~/Applications: on macOS 27 an app launched outside
# /Applications can get menu bar items with no height, and Thaw then
# cannot place them.
INSTALL_DIR ?= /Applications
VERSION      := $(shell cat VERSION 2>/dev/null || echo 0.0.0)
APP_ARM_PATH   = $(DIST_DIR)/$(APP_NAME)-arm64.app
APP_INTEL_PATH = $(DIST_DIR)/$(APP_NAME)-x86_64.app
APP_UNIV_PATH  = $(DIST_DIR)/$(APP_NAME)-universal.app
DMG_ARM        = $(RELEASE_DIR)/MenuBarPlayer-$(VERSION)-arm64.dmg
DMG_INTEL      = $(RELEASE_DIR)/MenuBarPlayer-$(VERSION)-x86_64.dmg
CHECKSUMS      = $(RELEASE_DIR)/checksums.txt
DMG_STAGE_ARM   = dmgstage-arm64
DMG_STAGE_INTEL = dmgstage-x86_64

HOST_ARCH := $(shell uname -m)
ifeq ($(HOST_ARCH),arm64)
HOST_APP_TARGET = app-arm
HOST_APP_PATH   = $(APP_ARM_PATH)
else
HOST_APP_TARGET = app-intel
HOST_APP_PATH   = $(APP_INTEL_PATH)
endif

# $(1) bundle suffix (arm64|x86_64|universal), $(2) path to the executable
define make_bundle
	@rm -rf "$(DIST_DIR)/$(APP_NAME)-$(1).app"
	@mkdir -p "$(DIST_DIR)/$(APP_NAME)-$(1).app/Contents/MacOS" "$(DIST_DIR)/$(APP_NAME)-$(1).app/Contents/Resources"
	@cp "$(2)" "$(DIST_DIR)/$(APP_NAME)-$(1).app/Contents/MacOS/$(APP_NAME)"
	@cp MenuBarPlayer/Info.plist "$(DIST_DIR)/$(APP_NAME)-$(1).app/Contents/Info.plist"
	@if [ -f Resources/AppIcon.icns ]; then cp Resources/AppIcon.icns "$(DIST_DIR)/$(APP_NAME)-$(1).app/Contents/Resources/AppIcon.icns"; /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$(DIST_DIR)/$(APP_NAME)-$(1).app/Contents/Info.plist" 2>/dev/null || /usr/libexec/PlistBuddy -c "Set :CFBundleIconFile AppIcon" "$(DIST_DIR)/$(APP_NAME)-$(1).app/Contents/Info.plist"; fi
	@/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(VERSION)" "$(DIST_DIR)/$(APP_NAME)-$(1).app/Contents/Info.plist"
	@digits=$$(printf '%s' '$(VERSION)' | tr -cd '0-9'); /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $${digits}0" "$(DIST_DIR)/$(APP_NAME)-$(1).app/Contents/Info.plist"
	@cmake -S Vendor/mediaremote-adapter -B $(BUILD_DIR)/mediaremote-adapter -DCMAKE_BUILD_TYPE=Release >/dev/null && cmake --build $(BUILD_DIR)/mediaremote-adapter -j >/dev/null
	@cp -R $(BUILD_DIR)/mediaremote-adapter/MediaRemoteAdapter.framework "$(DIST_DIR)/$(APP_NAME)-$(1).app/Contents/Resources/"
	@cp Vendor/mediaremote-adapter/bin/mediaremote-adapter.pl "$(DIST_DIR)/$(APP_NAME)-$(1).app/Contents/Resources/"
	@cp $(BUILD_DIR)/mediaremote-adapter/MediaRemoteAdapterTestClient "$(DIST_DIR)/$(APP_NAME)-$(1).app/Contents/Resources/"
	@cp -R Vendor/beefweb/foo_beefweb.component "$(DIST_DIR)/$(APP_NAME)-$(1).app/Contents/Resources/"
	@cp Vendor/beefweb/LICENSE "$(DIST_DIR)/$(APP_NAME)-$(1).app/Contents/Resources/Beefweb-LICENSE.txt"
	@codesign --force --sign - --identifier $(BUNDLE_ID) "$(DIST_DIR)/$(APP_NAME)-$(1).app"
	@echo "Built $(DIST_DIR)/$(APP_NAME)-$(1).app"
endef

# $(1) staging directory, $(2) output image, $(3) application bundle
define create_dmg
	@command -v create-dmg >/dev/null || { echo "error: create-dmg is required; run brew install create-dmg."; exit 1; }
	@rm -rf "$(1)" "$(2)"
	@mkdir -p "$(1)" "$(dir $(2))"
	@cp -R "$(3)" "$(1)/$(APP_NAME).app"
	create-dmg --no-internet-enable --volname "MenuBarPlayer" \
		--window-pos 200 120 --window-size 660 400 --icon-size 100 \
		--icon "$(APP_NAME).app" 180 200 --app-drop-link 480 200 \
		"$(2)" "$(1)/$(APP_NAME).app" || { echo "create-dmg failed; falling back to diskutil image create."; rm -f "$(2)"; diskutil image create from "$(1)" "$(2)" --format UDZO --volumeName "MenuBarPlayer"; }
	@rm -rf "$(1)"
	@echo "Created $(2)"
endef

ifeq ($(origin VERSION),command line)
RELEASE_VERSION := $(strip $(VERSION))
else
RELEASE_VERSION := $(strip $(RELEASE))
endif

.PHONY: help build test verify app app-arm app-intel app-universal dmg dmg-arm dmg-intel \
	release-artifacts release-notes release install run icon clean

.DEFAULT_GOAL := help

help:
	@printf '%s\n' \
		'MenuBarPlayer — build targets.' \
		'' \
		'  help                 List every target (default).' \
		'  build                Build the Debug executable.' \
		'  test                 Run the changelog check and the unit tests.' \
		'  verify               Check both built apps: version, architecture, icon, signature.' \
		'  app                  Build the arm64 and x86_64 Release app bundles.' \
		'  app-arm              Build the Apple silicon (arm64) bundle.' \
		'  app-intel            Build the Intel (x86_64) bundle.' \
		'  app-universal        Build the universal bundle.' \
		'  dmg                  Build the arm64 and x86_64 disk images.' \
		'  dmg-arm              Build release/MenuBarPlayer-<version>-arm64.dmg.' \
		'  dmg-intel            Build release/MenuBarPlayer-<version>-x86_64.dmg.' \
		'  release-artifacts    Build both disk images and release/checksums.txt, then verify the checksums.' \
		'  release-notes VERSION=x.y.z  Print the changelog section of a version.' \
		'  release VERSION=x.y.z  Bump the changelog and VERSION, test, build, verify, commit and tag.' \
		'  install              Build and copy the host architecture app into /Applications.' \
		'  run                  Install and launch the app from /Applications.' \
		'  icon                 Regenerate Resources/AppIcon.icns.' \
		'  clean                Remove the build output, dist and release directories.' \
		'' \
		'Notes' \
		'  Signing stays ad-hoc: codesign --force --sign -.' \
		'  CHANGELOG.md follows the shared shape and `make test` checks it.' \
		'  `make release VERSION=1.2.3` moves [Unreleased] to the version, writes' \
		'  VERSION, runs the tests, builds and verifies the disk images, commits the' \
		'  bump, tags v1.2.3 locally and prints the push commands. It never pushes.' \
		'  create-dmg is required for the dmg targets: brew install create-dmg.' \
		'  cmake is required for the app targets (builds the bundled Now Playing helper): brew install cmake.'

build:
	swift build

test:
	./scripts/changelog.sh check
	swift test

verify:
	@for pair in "arm64:$(APP_ARM_PATH)" "x86_64:$(APP_INTEL_PATH)"; do \
		arch="$${pair%%:*}"; path="$${pair#*:}"; \
		test -d "$$path" || { echo "error: no app at $$path; run make app first."; exit 1; }; \
		version="$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$$path/Contents/Info.plist")"; \
		test "$$version" = "$(VERSION)" || { echo "error: $$path reports $$version, but $(VERSION) was expected."; exit 1; }; \
		got="$$(lipo -archs "$$path/Contents/MacOS/$(APP_NAME)" | tr ' ' '\n' | sort | tr '\n' ' ' | xargs)"; \
		test "$$got" = "$$arch" || { echo "error: $$path holds [$$got], expected [$$arch]."; exit 1; }; \
		test -f "$$path/Contents/Resources/AppIcon.icns" || { echo "error: $$path has no app icon; run make icon."; exit 1; }; \
		test -d "$$path/Contents/Resources/MediaRemoteAdapter.framework" || { echo "error: $$path is missing MediaRemoteAdapter.framework."; exit 1; }; \
		test -f "$$path/Contents/Resources/mediaremote-adapter.pl" || { echo "error: $$path is missing mediaremote-adapter.pl."; exit 1; }; \
		test -x "$$path/Contents/Resources/MediaRemoteAdapterTestClient" || { echo "error: $$path is missing MediaRemoteAdapterTestClient."; exit 1; }; \
		test -d "$$path/Contents/Resources/foo_beefweb.component" || { echo "error: $$path is missing foo_beefweb.component."; exit 1; }; \
		agent="$$(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' "$$path/Contents/Info.plist" 2>/dev/null || true)"; \
		test "$$agent" = "true" || { echo "error: $$path is not an LSUIElement app."; exit 1; }; \
		codesign --verify --strict "$$path"; \
		codesign -dv "$$path" 2>&1 | grep -q 'Signature=adhoc' || { echo "error: $$path is not ad-hoc signed."; exit 1; }; \
		echo "Verified $$path ($$arch)."; \
	done
	@for pair in "arm64:$(APP_ARM_PATH):$(DMG_ARM)" "x86_64:$(APP_INTEL_PATH):$(DMG_INTEL)"; do \
		arch="$${pair%%:*}"; rest="$${pair#*:}"; path="$${rest%%:*}"; dmg="$${rest#*:}"; \
		if [ -f "$$dmg" ]; then \
			mnt="$$(mktemp -d)"; \
			hdiutil attach -readonly -nobrowse -mountpoint "$$mnt" "$$dmg" >/dev/null || { echo "error: $$dmg does not mount."; exit 1; }; \
			test -d "$$mnt/$(APP_NAME).app/Contents/MacOS" || { hdiutil detach "$$mnt" >/dev/null; echo "error: $$dmg holds no $(APP_NAME).app."; exit 1; }; \
			hdiutil detach "$$mnt" >/dev/null; \
			echo "Verified $$dmg holds the app ($$arch)."; \
		fi; \
	done

app: app-arm app-intel

app-arm:
	swift build -c release --arch arm64 --scratch-path $(BUILD_DIR)/spm-arm64
	@mkdir -p $(BUILD_DIR)/bin && cp $$(find $(BUILD_DIR)/spm-arm64 -name $(APP_NAME) -type f | head -1) $(BUILD_DIR)/bin/$(APP_NAME)-arm64
	$(call make_bundle,arm64,$(BUILD_DIR)/bin/$(APP_NAME)-arm64)

app-intel:
	swift build -c release --arch x86_64 --scratch-path $(BUILD_DIR)/spm-x86_64
	@mkdir -p $(BUILD_DIR)/bin && cp $$(find $(BUILD_DIR)/spm-x86_64 -name $(APP_NAME) -type f | head -1) $(BUILD_DIR)/bin/$(APP_NAME)-x86_64
	$(call make_bundle,x86_64,$(BUILD_DIR)/bin/$(APP_NAME)-x86_64)

app-universal: app-arm app-intel
	@mkdir -p $(BUILD_DIR)
	@lipo -create $(BUILD_DIR)/bin/$(APP_NAME)-arm64 $(BUILD_DIR)/bin/$(APP_NAME)-x86_64 -output $(BUILD_DIR)/$(APP_NAME)-universal
	$(call make_bundle,universal,$(BUILD_DIR)/$(APP_NAME)-universal)

dmg: dmg-arm dmg-intel

dmg-arm: app-arm
	$(call create_dmg,$(DMG_STAGE_ARM),$(DMG_ARM),$(APP_ARM_PATH))

dmg-intel: app-intel
	$(call create_dmg,$(DMG_STAGE_INTEL),$(DMG_INTEL),$(APP_INTEL_PATH))

release-artifacts: dmg
	@cd $(RELEASE_DIR) && shasum -a 256 "$$(basename $(DMG_ARM))" "$$(basename $(DMG_INTEL))" > "$$(basename $(CHECKSUMS))"
	@cd $(RELEASE_DIR) && shasum -a 256 -c "$$(basename $(CHECKSUMS))"
	@cat "$(CHECKSUMS)"

release-notes:
	@if [ -z "$(RELEASE_VERSION)" ]; then \
		echo "error: make release-notes needs a version, for example: make release-notes VERSION=1.2.3"; \
		exit 1; \
	fi
	@./scripts/changelog.sh notes "$(RELEASE_VERSION)"

release:
	@if [ -z "$(RELEASE_VERSION)" ]; then \
		echo "error: make release needs a version, for example: make release VERSION=1.2.3"; \
		exit 1; \
	fi
	@APP_NAME="$(APP_NAME)" ./scripts/release.sh "$(RELEASE_VERSION)"

install: $(HOST_APP_TARGET)
	@mkdir -p "$(INSTALL_DIR)"
	@rm -rf "$(INSTALL_DIR)/$(APP_NAME).app"
	@ditto "$(HOST_APP_PATH)" "$(INSTALL_DIR)/$(APP_NAME).app"
	@echo "Installed $(HOST_ARCH) build to $(INSTALL_DIR)/$(APP_NAME).app"

run: install
	@open "$(INSTALL_DIR)/$(APP_NAME).app"

icon:
	@mkdir -p Resources build/icon.iconset
	swift scripts/make-icon.swift build/AppIcon-1024.png
	@sips -z 512 512 build/AppIcon-1024.png --out build/icon.iconset/icon_512x512.png >/dev/null
	@sips -z 256 256 build/AppIcon-1024.png --out build/icon.iconset/icon_256x256.png >/dev/null
	@sips -z 128 128 build/AppIcon-1024.png --out build/icon.iconset/icon_128x128.png >/dev/null
	@sips -z 64 64 build/AppIcon-1024.png --out build/icon.iconset/icon_64x64.png >/dev/null
	@sips -z 32 32 build/AppIcon-1024.png --out build/icon.iconset/icon_32x32.png >/dev/null
	@sips -z 16 16 build/AppIcon-1024.png --out build/icon.iconset/icon_16x16.png >/dev/null
	@cp build/icon.iconset/icon_512x512.png build/icon.iconset/icon_512x512@2x.png
	@cp build/icon.iconset/icon_256x256.png build/icon.iconset/icon_256x256@2x.png
	@cp build/icon.iconset/icon_128x128.png build/icon.iconset/icon_128x128@2x.png
	@cp build/icon.iconset/icon_64x64.png build/icon.iconset/icon_64x64@2x.png
	@cp build/icon.iconset/icon_32x32.png build/icon.iconset/icon_32x32@2x.png
	@cp build/icon.iconset/icon_16x16.png build/icon.iconset/icon_16x16@2x.png
	iconutil -c icns -o Resources/AppIcon.icns build/icon.iconset
	@echo "Wrote Resources/AppIcon.icns"

clean:
	rm -rf .build $(BUILD_DIR) $(DIST_DIR) $(RELEASE_DIR) $(DMG_STAGE_ARM) $(DMG_STAGE_INTEL) \
		MenuBarPlayer-*.dmg MenuBarPlayer-*.dmg.sha256
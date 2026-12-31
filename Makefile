APP_NAME = LoraVoice
# Name of the installed app in /Applications (the executable and SwiftPM target stay LoraVoice).
APP_DISPLAY_NAME = Lora Voice
BUNDLE_ID = com.edwinencomienda.loravoice
BUILD_DIR = .build
APP_BUNDLE = $(BUILD_DIR)/$(APP_NAME).app
DEBUG_BIN = $(BUILD_DIR)/debug/$(APP_NAME)
# `make bundle UNIVERSAL=1` builds one binary for Apple silicon and Intel; releases use it.
ifeq ($(UNIVERSAL),1)
SWIFT_RELEASE_FLAGS = --arch arm64 --arch x86_64
# Multi-arch builds land in a toolchain-specific folder, so ask SwiftPM where.
RELEASE_DIR = $(shell swift build -c release $(SWIFT_RELEASE_FLAGS) --show-bin-path)
else
SWIFT_RELEASE_FLAGS =
RELEASE_DIR = $(BUILD_DIR)/release
endif
RELEASE_BIN = $(RELEASE_DIR)/$(APP_NAME)
INSTALL_DIR = /Applications
PLIST = Sources/LoraVoice/Resources/Info.plist
ENTITLEMENTS = Sources/LoraVoice/Resources/LoraVoice.entitlements

# Load .env file if it exists (for development signing configuration)
ifneq (,$(wildcard .env))
    include .env
    export
endif

# Code signing identity for local builds. Defaults to ad-hoc signing ("-"), which works on
# any Mac with no certificate. macOS ties Microphone/Accessibility permission to the code
# signature, so with ad-hoc signing you may need to re-grant them after each rebuild.
# For stable permissions, create a self-signed "Code Signing" certificate in Keychain Access
# and set CODESIGN_IDENTITY="Its Name" in .env (git-ignored) or the environment.
CODESIGN_IDENTITY ?= -

# SwiftPM's default build system stamps the binary with the deployment target as its SDK
# version (sdk 14.0), so macOS draws the app with the legacy pre-Tahoe look (flat sidebar,
# bordered form groups). Re-stamp the SDK the code was actually compiled against so the app
# gets the current system design, matching System Settings. Must run before codesign.
MIN_MACOS = 14.0
SDK_VERSION := $(shell xcrun --sdk macosx --show-sdk-version 2>/dev/null)
define stamp_sdk
	@if [ -n "$(SDK_VERSION)" ]; then \
		vtool -set-build-version macos $(MIN_MACOS) $(SDK_VERSION) -replace -output "$(1).tmp" "$(1)" && mv "$(1).tmp" "$(1)"; \
	fi
endef

.PHONY: build dev release bundle run run-app install prod clean icon tinyasr

# Offline mode's library and model; does nothing once built.
tinyasr:
	@scripts/build-tinyasr.sh

build: tinyasr
	@echo "Building $(APP_NAME) (debug)..."
	@swift build
	$(call stamp_sdk,$(DEBUG_BIN))
	@codesign --force --sign - --identifier $(BUNDLE_ID) $(DEBUG_BIN) 2>/dev/null || true

release: tinyasr
	@echo "Building $(APP_NAME) (release)..."
	@swift build -c release $(SWIFT_RELEASE_FLAGS)

bundle: release
	@echo "Creating $(APP_NAME).app bundle..."
	@echo "Using code signing identity: '$(CODESIGN_IDENTITY)'"
	@rm -rf $(APP_BUNDLE)
	@mkdir -p $(APP_BUNDLE)/Contents/MacOS
	@mkdir -p $(APP_BUNDLE)/Contents/Resources
	@cp $(RELEASE_BIN) $(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)
	$(call stamp_sdk,$(APP_BUNDLE)/Contents/MacOS/$(APP_NAME))
	@cp $(PLIST) $(APP_BUNDLE)/Contents/Info.plist
	@# Copy SPM resource bundle into Contents/Resources (the only code-signable location).
	@# Bundle.loraVoiceResources resolves it there at runtime instead of Bundle.module,
	@# which would only check the unsignable .app root and trap on launch off the build host.
	@if [ -d "$(RELEASE_DIR)/$(APP_NAME)_$(APP_NAME).bundle" ]; then \
		rsync -a "$(RELEASE_DIR)/$(APP_NAME)_$(APP_NAME).bundle" $(APP_BUNDLE)/Contents/Resources/; \
	fi
	@# Copy icon if it exists
	@if [ -f "Sources/LoraVoice/Resources/AppIcon.icns" ]; then \
		cp Sources/LoraVoice/Resources/AppIcon.icns $(APP_BUNDLE)/Contents/Resources/AppIcon.icns; \
	fi
	@codesign --force --deep --sign "$(CODESIGN_IDENTITY)" --identifier $(BUNDLE_ID) --entitlements $(ENTITLEMENTS) $(APP_BUNDLE)
	@echo "Created $(APP_BUNDLE)"

run: build
	@$(DEBUG_BIN)

# Development run with a STABLE signature (signs the debug binary with your dev cert,
# set CODESIGN_IDENTITY in .env). Useful when you want the debug build to keep a
# consistent code identity across rebuilds; plain `swift run` / `make run` also work.
dev: tinyasr
	@echo "Building $(APP_NAME) (debug)..."
	@swift build
	$(call stamp_sdk,$(DEBUG_BIN))
	@echo "Signing with identity: '$(CODESIGN_IDENTITY)'"
	@codesign --force --sign "$(CODESIGN_IDENTITY)" --identifier $(BUNDLE_ID) --entitlements $(ENTITLEMENTS) $(DEBUG_BIN)
	@$(DEBUG_BIN)

install: bundle
	@echo "Installing to $(INSTALL_DIR)..."
	@echo "Using code signing identity: '$(CODESIGN_IDENTITY)'"
	@mkdir -p "$(INSTALL_DIR)/$(APP_DISPLAY_NAME).app"
	@rsync -a --delete $(APP_BUNDLE)/ "$(INSTALL_DIR)/$(APP_DISPLAY_NAME).app/"
	@codesign --force --deep --sign "$(CODESIGN_IDENTITY)" --identifier $(BUNDLE_ID) --entitlements $(ENTITLEMENTS) "$(INSTALL_DIR)/$(APP_DISPLAY_NAME).app"
	@echo "Installed $(APP_DISPLAY_NAME).app to $(INSTALL_DIR)"

# Developer ID-signed, notarized LoraVoice.dmg and LoraVoice.zip in build/, the same as a
# GitHub release. Needs .env.prod (see .env.example). Releases themselves are built by
# GitHub Actions; see docs/RELEASING.md.
prod:
	@scripts/package-release.sh

run-app: bundle
	@open $(APP_BUNDLE)

clean:
	@swift package clean
	@rm -rf $(APP_BUNDLE) build

# Regenerate the app icon from tools/app-icon/logo.svg (macOS 26 tile shape, 8-bit sRGB).
icon:
	@swift tools/app-icon/make-app-icon.swift --logo tools/app-icon/logo.svg \
		--out Sources/LoraVoice/Resources/AppIcon.icns --background "#F6F4FA" --logo-width 600

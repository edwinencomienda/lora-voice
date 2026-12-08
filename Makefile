APP_NAME = LoraVoice
# Name of the installed app in /Applications (the executable and SwiftPM target stay LoraVoice).
APP_DISPLAY_NAME = Lora Voice
BUNDLE_ID = com.edwinencomienda.loravoice
BUILD_DIR = .build
APP_BUNDLE = $(BUILD_DIR)/$(APP_NAME).app
DEBUG_BIN = $(BUILD_DIR)/debug/$(APP_NAME)
RELEASE_BIN = $(BUILD_DIR)/release/$(APP_NAME)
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

.PHONY: build dev release bundle run run-app install sign dmg prod clean icon

build:
	@echo "Building $(APP_NAME) (debug)..."
	@swift build
	$(call stamp_sdk,$(DEBUG_BIN))
	@codesign --force --sign - --identifier $(BUNDLE_ID) $(DEBUG_BIN) 2>/dev/null || true

release:
	@echo "Building $(APP_NAME) (release)..."
	@swift build -c release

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
	@if [ -d "$(BUILD_DIR)/release/$(APP_NAME)_$(APP_NAME).bundle" ]; then \
		rsync -a "$(BUILD_DIR)/release/$(APP_NAME)_$(APP_NAME).bundle" $(APP_BUNDLE)/Contents/Resources/; \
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
dev:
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

# Code sign with Developer ID + notarize for distribution
# Requires .env.prod file with SIGN_IDENTITY, APPLE_API_KEY, APPLE_API_KEY_ID, APPLE_API_ISSUER, APPLE_TEAM_ID
sign: release
	@# Load .env.prod for production signing
	@if [ ! -f .env.prod ]; then \
		echo "Error: .env.prod file not found. Copy .env.example to .env.prod and fill in your credentials."; \
		exit 1; \
	fi
	$(eval include .env.prod)
	$(eval export)
	@echo "==> Creating signed $(APP_NAME).app bundle..."
	@# Validate required env vars
	@if [ -z "$(CODESIGN_IDENTITY)" ]; then \
		echo "Error: CODESIGN_IDENTITY not set in .env.prod"; \
		exit 1; \
	fi
	@if [ -z "$(APPLE_API_KEY)" ] || [ -z "$(APPLE_API_KEY_ID)" ] || [ -z "$(APPLE_API_ISSUER)" ]; then \
		echo "Error: Notarization env vars not set in .env (APPLE_API_KEY, APPLE_API_KEY_ID, APPLE_API_ISSUER)"; \
		exit 1; \
	fi
	@rm -rf $(APP_BUNDLE)
	@mkdir -p $(APP_BUNDLE)/Contents/MacOS
	@mkdir -p $(APP_BUNDLE)/Contents/Resources
	@cp $(RELEASE_BIN) $(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)
	$(call stamp_sdk,$(APP_BUNDLE)/Contents/MacOS/$(APP_NAME))
	@cp $(PLIST) $(APP_BUNDLE)/Contents/Info.plist
	@# Copy SPM resource bundle into Contents/Resources — see note in the `bundle` target.
	@if [ -d "$(BUILD_DIR)/release/$(APP_NAME)_$(APP_NAME).bundle" ]; then \
		rsync -a "$(BUILD_DIR)/release/$(APP_NAME)_$(APP_NAME).bundle" $(APP_BUNDLE)/Contents/Resources/; \
	fi
	@if [ -f "Sources/LoraVoice/Resources/AppIcon.icns" ]; then \
		cp Sources/LoraVoice/Resources/AppIcon.icns $(APP_BUNDLE)/Contents/Resources/AppIcon.icns; \
	fi
	@echo "==> Signing app with Developer ID..."
	@codesign --force --options runtime \
		--sign "$(CODESIGN_IDENTITY)" \
		--identifier $(BUNDLE_ID) \
		--entitlements $(ENTITLEMENTS) \
		--timestamp \
		$(APP_BUNDLE)
	@echo "==> Verifying signature..."
	@codesign --verify --deep --strict --verbose=2 $(APP_BUNDLE)
	@echo "==> Creating ZIP for notarization..."
	@rm -f $(BUILD_DIR)/$(APP_NAME).zip
	@ditto -c -k --keepParent $(APP_BUNDLE) $(BUILD_DIR)/$(APP_NAME).zip
	@echo "==> Submitting for notarization..."
	@xcrun notarytool submit $(BUILD_DIR)/$(APP_NAME).zip \
		--key "$(APPLE_API_KEY)" \
		--key-id "$(APPLE_API_KEY_ID)" \
		--issuer "$(APPLE_API_ISSUER)" \
		--wait
	@echo "==> Stapling notarization ticket..."
	@xcrun stapler staple $(APP_BUNDLE)
	@echo "==> Done! Signed and notarized: $(APP_BUNDLE)"
	@echo "==> Run 'make dmg' to create a distributable DMG."

# One-shot distribution: sign + notarize, then build the DMG.
prod:
	@$(MAKE) sign
	@$(MAKE) dmg

dmg:
	@if [ ! -d "$(APP_BUNDLE)" ]; then \
		echo "Error: $(APP_BUNDLE) not found. Run 'make sign' first."; \
		exit 1; \
	fi
	@echo "==> Creating DMG..."
	@rm -rf $(BUILD_DIR)/dmg-staging
	@mkdir -p $(BUILD_DIR)/dmg-staging
	@cp -R $(APP_BUNDLE) "$(BUILD_DIR)/dmg-staging/$(APP_DISPLAY_NAME).app"
	@ln -s /Applications $(BUILD_DIR)/dmg-staging/Applications
	@rm -f $(BUILD_DIR)/$(APP_NAME).dmg
	@hdiutil create -volname "$(APP_DISPLAY_NAME)" \
		-srcfolder $(BUILD_DIR)/dmg-staging \
		-ov -format UDZO \
		$(BUILD_DIR)/$(APP_NAME).dmg
	@rm -rf $(BUILD_DIR)/dmg-staging
	@echo "==> Created $(BUILD_DIR)/$(APP_NAME).dmg"

run-app: bundle
	@open $(APP_BUNDLE)

clean:
	@swift package clean
	@rm -rf $(APP_BUNDLE) $(BUILD_DIR)/$(APP_NAME).zip $(BUILD_DIR)/$(APP_NAME).dmg

# Regenerate the app icon from tools/app-icon/logo.svg (macOS 26 tile shape, 8-bit sRGB).
icon:
	@swift tools/app-icon/make-app-icon.swift --logo tools/app-icon/logo.svg \
		--out Sources/LoraVoice/Resources/AppIcon.icns --background "#F6F4FA" --logo-width 600

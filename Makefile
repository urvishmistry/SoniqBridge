APP_NAME     := SoniqBridge
BUNDLE_ID    := com.soniqbridge.SoniqBridge
BUILD_DIR    := .build/release
APP_DIR      := $(APP_NAME).app
CONTENTS     := $(APP_DIR)/Contents
MACOS_DIR    := $(CONTENTS)/MacOS
RESOURCES    := $(CONTENTS)/Resources
ENTITLEMENTS := Sources/SoniqBridge/SupportingFiles/SoniqBridge.entitlements
PLIST        := Sources/SoniqBridge/SupportingFiles/Info.plist

.PHONY: build bundle sign run clean

build:
	swift build -c release

bundle: build
	rm -rf $(APP_DIR)
	mkdir -p $(MACOS_DIR) $(RESOURCES)
	cp $(BUILD_DIR)/$(APP_NAME) $(MACOS_DIR)/$(APP_NAME)
	cp $(PLIST) $(CONTENTS)/Info.plist
	# Copy any .lproj resource directories (localisations)
	-cp -r $(BUILD_DIR)/$(APP_NAME)_$(APP_NAME).bundle/. $(RESOURCES)/ 2>/dev/null || true

sign: bundle
	# Ad-hoc sign without --options runtime so local network access is not restricted.
	# For distribution, replace "-" with your Developer ID.
	codesign --force --deep --sign "-" \
	  --entitlements $(ENTITLEMENTS) \
	  $(APP_DIR)

run: sign
	open $(APP_DIR)

clean:
	rm -rf .build $(APP_DIR)

# Quick development run (unsigned — works for local testing without GateKeeper)
dev: build
	$(BUILD_DIR)/$(APP_NAME)

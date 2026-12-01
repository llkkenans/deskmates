PROJECT      := Deskmates.xcodeproj
SCHEME       := Deskmates
CONFIG       ?= Debug
DERIVED      := build/DerivedData
PRODUCTS     := $(DERIVED)/Build/Products/$(CONFIG)
APP          := $(PRODUCTS)/Deskmates.app
CORE_PKG     := Packages/DeskmatesCore

XCODEBUILD   := xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration $(CONFIG) \
                -derivedDataPath $(DERIVED) -destination "platform=macOS,arch=$$(uname -m)"

.PHONY: gen build run test dmg clean verify-sign

gen:
	@command -v xcodegen >/dev/null || { echo "xcodegen missing: brew install xcodegen"; exit 1; }
	xcodegen generate --spec project.yml

$(PROJECT): project.yml
	$(MAKE) gen

build: $(PROJECT)
	$(XCODEBUILD) -quiet build
	@echo "Built $(APP)"

run: build
	@pkill -x Deskmates 2>/dev/null || true
	open "$(APP)"

test:
	swift test --package-path $(CORE_PKG)

verify-sign: build
	@codesign -dv "$(APP)/Contents/Helpers/deskmates-hook" 2>&1 | grep -E "Identifier|Signature"
	@codesign -dv "$(APP)" 2>&1 | grep -E "Identifier|Signature|TeamIdentifier"

dmg:
	@echo "make dmg lands in M6 (Release build + ad-hoc verify + hdiutil)."; exit 1

clean:
	rm -rf build

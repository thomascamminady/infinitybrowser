APP := build/Build/Products/Debug/InfinityBrowser.app
XCODEBUILD := xcodebuild -project InfinityBrowser.xcodeproj -scheme InfinityBrowser -destination 'platform=macOS' -derivedDataPath build

.PHONY: project build release run test icon clean

project: ## Regenerate the Xcode project from project.yml (needs xcodegen)
	xcodegen generate

build: ## Debug build
	$(XCODEBUILD) -configuration Debug build

release: ## Release build
	$(XCODEBUILD) -configuration Release build

run: build ## Build and launch
	open $(APP)

test: ## Unit tests for the canvas core (geometry, layout, URL parsing, sketching)
	cd CanvasCore && swift test

icon: ## Re-render the app icon
	swift scripts/make-icon.swift InfinityBrowser/Resources/Assets.xcassets/AppIcon.appiconset

clean:
	rm -rf build CanvasCore/.build

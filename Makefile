DERIVED := build/DerivedData
APP := $(DERIVED)/Build/Products/Debug/InfinityBrowser.app
RELEASE_APP := $(DERIVED)/Build/Products/Release/InfinityBrowser.app
XCODEBUILD := xcodebuild -project InfinityBrowser.xcodeproj -scheme InfinityBrowser -destination 'platform=macOS' -derivedDataPath $(DERIVED)
TABS ?= 300

.PHONY: help project build release run test test-core test-app bench bench-app lint format icon clean

help: ## List the targets
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F ':.*## ' '{printf "  %-10s %s\n", $$1, $$2}'

project: ## Regenerate the Xcode project from project.yml (needs xcodegen)
	xcodegen generate

build: ## Debug build
	$(XCODEBUILD) -configuration Debug build

release: ## Release build
	$(XCODEBUILD) -configuration Release build

run: build ## Build and launch
	open $(APP)

test: test-core test-app ## All tests

test-core: ## Canvas core: geometry, layout, trees, config, persistence, spawning
	cd CanvasCore && swift test

test-app: ## App tests: store, config reload, key bindings, persistence round trips
	$(XCODEBUILD) test

bench: ## Core benchmark: layout, routing, encoding at 100–5000 tabs
	cd CanvasCore && swift run -c release CanvasBench

bench-app: release ## Rendering benchmark in the real app (TABS=300); writes build/benchmark.json
	"$(RELEASE_APP)/Contents/MacOS/InfinityBrowser" --benchmark $(TABS) --benchmark-output build/benchmark.json

lint: ## Check formatting (swift format, from the Xcode toolchain)
	xcrun swift-format lint --strict --recursive --configuration .swift-format CanvasCore/Sources CanvasCore/Tests InfinityBrowser InfinityBrowserTests

format: ## Format all Swift sources in place
	xcrun swift-format format --in-place --recursive --configuration .swift-format CanvasCore/Sources CanvasCore/Tests InfinityBrowser InfinityBrowserTests

icon: ## Re-render the app icon and docs/icon.png
	swift scripts/make-icon.swift InfinityBrowser/Resources/Assets.xcassets/AppIcon.appiconset docs/icon.png

clean:
	rm -rf build CanvasCore/.build

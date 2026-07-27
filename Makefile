.PHONY: help build test run app dmg release icon install clean

APP := dist/Auto Clicker.app
VERSION ?= $(shell git describe --tags --abbrev=0 2>/dev/null || echo 0.0.0-dev)

help: ## Show available targets
	@grep -E '^[a-z-]+:.*?## .*$$' $(MAKEFILE_LIST) | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-10s\033[0m %s\n", $$1, $$2}'

build: ## Debug build
	swift build

test: ## Run the test suite
	swift run AutoClickerTests

run: app ## Build and launch the app
	open "$(APP)"

app: ## Build a signed universal .app into dist/
	Scripts/build_app.sh $(VERSION)

dmg: app ## Build the distributable .dmg
	Scripts/make_dmg.sh $(VERSION)

release: dmg ## Build, notarize, and staple the .dmg (needs AC_* env vars)
	Scripts/notarize.sh "$(APP)"
	Scripts/make_dmg.sh $(VERSION)
	Scripts/notarize.sh "dist/AutoClicker-$(patsubst v%,%,$(VERSION)).dmg"

icon: ## Regenerate Resources/AppIcon.icns
	swift Scripts/make_icon.swift Resources/AppIcon.icns

install: app ## Copy the app into /Applications
	rm -rf "/Applications/Auto Clicker.app"
	cp -R "$(APP)" /Applications/
	@echo "Installed. Launch it from Spotlight or /Applications."

clean: ## Remove build output
	rm -rf .build dist

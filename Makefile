.PHONY: run test check-l10n build app version release clean

run: app
	open -n "$(CURDIR)/dist/Paopei.app"

test:
	swift test

check-l10n:
	./scripts/check-l10n.sh

build: app

app:
	./scripts/build-app.sh

version:
	@if [ -n "$(VERSION)" ]; then \
		./scripts/version.sh set "$(VERSION)"; \
	else \
		./scripts/version.sh show; \
	fi

# Requires Developer ID, Apple notarization credentials, and the Sparkle signing seed.
# Example: make release VERSION=1.2.0
release:
	@test -n "$(VERSION)" || (echo "VERSION is required (for example: make release VERSION=1.2.0)" >&2; exit 2)
	./scripts/release-macos.sh "$(VERSION)"

clean:
	swift package clean

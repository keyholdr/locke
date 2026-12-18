CONFIG ?= debug
APP := .build/Locke.app

.PHONY: app run test dependencies smoke
app: .build/vendor/.ready
	swift build -c $(CONFIG)
	bash scripts/bundle.sh "$$(swift build -c $(CONFIG) --show-bin-path)"

.build/vendor/.ready: Runtime/requirements.lock Runtime/package-lock.json scripts/dependencies.sh
	bash scripts/dependencies.sh

dependencies: .build/vendor/.ready

run: app
	open "$(APP)"

test:
	swift test

smoke: app
	LOCKE_RUNTIME="$(CURDIR)/$(APP)/Contents/Resources/Runtime" swift test --filter RuntimeTests

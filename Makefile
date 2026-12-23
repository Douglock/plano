.PHONY: build app run test release

build:
	swift build -c release

app release:
	./build-plano.sh

run: app
	@stage=$$(mktemp -d) && ditto -x -k build/Plano-macOS.zip "$$stage" && open "$$stage/Plano.app"

test:
	swift test

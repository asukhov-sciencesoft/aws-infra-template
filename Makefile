.PHONY: lint test

lint:
	scripts/lint.sh

test:
	scripts/emulator-test.sh

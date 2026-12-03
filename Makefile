.PHONY: lint test bootstrap

lint:
	scripts/lint.sh

test:
	scripts/emulator-test.sh

bootstrap:
	scripts/bootstrap.sh

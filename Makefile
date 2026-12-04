.PHONY: lint test bootstrap plan apply

lint:
	scripts/lint.sh

test:
	scripts/emulator-test.sh

bootstrap:
	scripts/bootstrap.sh

INFRA = terraform -chdir=terraform/envs/dev/infra

plan apply:
	$(INFRA) init -input=false -reconfigure -backend-config=../../../bootstrap/backend.hcl
	$(INFRA) $@

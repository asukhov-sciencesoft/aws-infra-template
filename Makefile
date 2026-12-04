.PHONY: lint test bootstrap plan apply

lint:
	scripts/lint.sh

test:
	scripts/emulator-test.sh

bootstrap:
	scripts/bootstrap.sh

INFRA = terraform -chdir=terraform/envs/dev/infra

# Absolute (needed with -chdir) and outside terraform/, so trivy never scans the downloaded modules. Scoped to these targets: bootstrap.sh keeps its own data dir.
plan apply: export TF_DATA_DIR := $(CURDIR)/.tfdata/dev-infra
plan apply:
	$(INFRA) init -input=false -reconfigure -backend-config=../../../bootstrap/backend.hcl
	$(INFRA) $@

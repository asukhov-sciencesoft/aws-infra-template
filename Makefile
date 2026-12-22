.PHONY: lint test bootstrap plan apply images

lint:
	scripts/lint.sh

test:
	scripts/emulator-test.sh
	go -C services/backend test ./...

bootstrap:
	scripts/bootstrap.sh

# TF_DATA_DIR is absolute (needed with -chdir) and outside terraform/, so trivy never scans the downloaded modules. Set per command, one per env: bootstrap.sh keeps its own data dir.
INFRA = TF_DATA_DIR=$(CURDIR)/.tfdata/dev-infra terraform -chdir=terraform/envs/dev/infra
PLATFORM = TF_DATA_DIR=$(CURDIR)/.tfdata/dev-platform terraform -chdir=terraform/envs/dev/platform

plan apply:
	$(INFRA) init -input=false -reconfigure -backend-config=../../../bootstrap/backend.hcl
	$(INFRA) $@
	$(PLATFORM) init -input=false -reconfigure -backend-config=../../../bootstrap/backend.hcl
	$(PLATFORM) $@

images:
	scripts/images.sh

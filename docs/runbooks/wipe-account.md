# Wipe an account

For the end of the project. Removes everything this repo created, including `bootstrap`.

Needs AWS CLI v2 (not pinned in `mise.toml`) and Terraform (via `mise exec --`), with `AWS_REGION` set. Use the same admin credentials as `make bootstrap` (see the `export-credentials` fallback in `scripts/bootstrap.sh`), and a `gh` login.

## 1. Destroy `infra` and `platform`

`make destroy` does this once it exists (slice 8). Until then, newest first:

```sh
terraform -chdir=terraform/envs/dev/platform destroy
terraform -chdir=terraform/envs/dev/infra destroy
```

## 2. Move `bootstrap` state back to local

Point `.terraform` at the bucket first: `-migrate-state` copies from the backend `.terraform` has recorded, and a fresh clone or a deleted `.terraform` has none (it would migrate nothing). Then use the same override as `scripts/bootstrap.sh` (gitignored):

```sh
cd terraform/bootstrap
rm -f backend_override.tf   # a crashed bootstrap.sh may have left one; it would make this init silently local
terraform init -input=false -reconfigure -backend-config=backend.hcl
printf 'terraform {\n  backend "local" {}\n}\n' > backend_override.tf
terraform init -input=false -migrate-state -force-copy
terraform state list   # must be non-empty; if empty, stop and do not continue
```

Steps 3–4 force-delete the bucket and every state in it, so check that the `infra` and `platform` states are empty first:

```sh
terraform -chdir=../envs/dev/infra state list      # empty expected
terraform -chdir=../envs/dev/platform state list   # empty expected
aws s3 ls s3://<bucket from backend.hcl> --recursive   # nothing besides bootstrap/ keys and those two (now empty) states
```

## 3. Let the versioned bucket be deleted with its contents

```sh
terraform apply -var state_bucket_force_destroy=true
```

## 4. Destroy `bootstrap`

Removes the bucket, the CI roles, the OIDC provider, the deploy-key secret, the deploy key, the `dev` environment and the ruleset.

```sh
terraform destroy
cd ../..
```

## 5. Check that nothing is left

```sh
# empty lists expected (use the project name and region from terraform/bootstrap)
aws resourcegroupstaggingapi get-resources --region eu-central-1 --tag-filters Key=project,Values=aws-infra-template
aws iam list-roles --query "Roles[?starts_with(RoleName, 'aws-infra-template-')].RoleName"
# IAM is global and the tagging API may not list it: expect no token.actions.githubusercontent.com entry
aws iam list-open-id-connect-providers
# RDS: empty expected (the dev database skips its final snapshot and deletes its automated backups)
aws rds describe-db-snapshots --region eu-central-1 --snapshot-type manual
aws rds describe-db-instance-automated-backups --region eu-central-1
# empty expected: the RDS-managed master secret is deleted with the instance
aws secretsmanager list-secrets --region eu-central-1 --filters Key=name,Values='rds!'
# GitHub: no deploy keys, rulesets or `dev` environment
gh api repos/{owner}/{repo}/keys
gh api repos/{owner}/{repo}/rulesets
gh api repos/{owner}/{repo}/environments --jq '.environments[].name'
```

## 6. Delete local files

```sh
rm -f terraform/bootstrap/terraform.tfstate* terraform/bootstrap/backend_override.tf terraform/bootstrap/account.auto.tfvars
```

## Manual leftovers

Not removed by the steps above:

- the `AWS_ACCOUNT_ID` Actions secret
- the GitHub App (slice 7)
- the SNS email subscription confirmation

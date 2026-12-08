provider "aws" {
  region              = "eu-central-1"
  s3_use_path_style   = true
  allowed_account_ids = ["000000000000"]
}

variables {
  name = "tpl-dev-backend"
}

run "apply" {
  command = apply

  assert {
    condition     = output.repository_name == "tpl-dev-backend"
    error_message = "Repository name must be the given name."
  }

  assert {
    condition     = strcontains(output.repository_arn, ":eu-central-1:")
    error_message = "Repository ARN must be in eu-central-1."
  }

  assert {
    condition = length(jsondecode(output.lifecycle_policy).rules) == 2 && alltrue([
      for r in jsondecode(output.lifecycle_policy).rules : (
        r.rulePriority == 1 ? (r.selection.tagStatus == "untagged" && r.selection.countType == "sinceImagePushed" && r.selection.countNumber == 7 && r.selection.countUnit == "days") :
        (r.rulePriority == 2 && r.selection.tagStatus == "any" && r.selection.countType == "imageCountMoreThan" && r.selection.countNumber == 30)
      )
    ])
    error_message = "Lifecycle policy must expire untagged after 7 days and keep the last 30 images."
  }
}

run "readback" {
  command = apply

  module {
    source = "./tests/readback"
  }

  variables {
    name = run.apply.repository_name
  }

  assert {
    condition     = output.image_tag_mutability == "IMMUTABLE"
    error_message = "Tags must be immutable."
  }

  assert {
    condition     = output.scan_on_push
    error_message = "Scan on push must be enabled."
  }
}

run "force_delete_passed" {
  command = plan

  variables {
    force_delete = true
  }

  assert {
    condition     = output.force_delete == true
    error_message = "force_delete must be passed through."
  }
}

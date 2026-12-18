# Copilot CLI prompt 01: `bootstrap/state-backend` Terraform module

> Destination (optional): `docs/prompts/01-state-backend-module.md`.
> Before pasting: `AGENTS.md`, `.github/copilot-instructions.md`, and `docs/bootstrap-state-backend-spec.md` must be in the repo, and the patch notes applied.
> Paste everything inside the code block into a new Copilot CLI session opened at the repo root.

```text
Read AGENTS.md in full, then .github/copilot-instructions.md, then docs/bootstrap-state-backend-spec.md (all sections). They are binding. This repository is PUBLIC: no secrets, no real IDs, no real plan or state output anywhere (REPO-008).

TODAY'S GOAL: implement the Terraform module at bootstrap/state-backend, plus an example config file and native tests. Nothing else.

HARD LIMITS FOR THIS SESSION
- Do not use Azure at all: no `az` commands, no `terraform plan`, no `terraform apply`, no `terraform init` against a remote backend. Use `terraform init -backend=false` only.
- Do not write or modify scripts/bootstrap.sh. That is the next session.
- Do not install any tool. If a tool you need is missing, report it and continue with what is available.
- Do not push, commit, or open a PR. Leave changes in the working tree for my review.
- Do not guess. If a provider argument, allowed value, or resource type is not confirmed in the current documentation for the pinned azurerm 5.x version, say so and ask me.

STEP A: RESEARCH BEFORE CODING (read-only, report findings with sources)
Answer each from current official documentation for the azurerm 5.x line, and report before writing any code:
1. The allowed values of the provider setting `resource_provider_registrations`.
2. Which argument form `azurerm_storage_container` takes for the parent storage account in 5.x (account ID or account name).
3. The exact argument names for versioning and soft delete in `azurerm_storage_account` `blob_properties` in 5.x.
4. Whether `azurerm_role_assignment` scoped to a storage account needs `principal_type` or similar to avoid replication-lag failures, and what values it accepts.
5. The latest published 5.x version of hashicorp/azurerm, so we can pin `~> 5.X` correctly.
6. The Terraform CLI version currently installed here (`terraform version`). Propose a `required_version` constraint and WAIT for my approval before using it.
Then summarize your plan in 10 lines or fewer and wait for my approval before writing code.

STEP B: IMPLEMENT (after approval)
Create under bootstrap/state-backend/:
- versions.tf: `required_version` (as I approve) and the pinned hashicorp/azurerm provider (pessimistic constraint).
- providers.tf: `azurerm` provider with `subscription_id = var.subscription_id`, `storage_use_azuread = true`, and `resource_provider_registrations` set EXPLICITLY (never rely on the default). Add a short WHY comment.
- backend.tf: an EMPTY `backend "azurerm" {}` block only (STATE-005).
- variables.tf: inputs matching docs/bootstrap-state-backend-spec.md Section 2: subscription_id, tenant_id, location, resource_group_name, storage_account_name, replication_type (default "ZRS"), soft_delete_days (default 30), operator_object_ids (list), tags (map). Every variable needs `type`, `description`, and validation where meaningful: GUID format for IDs; storage account name is 3 to 24 lowercase alphanumeric; replication_type is one of the values the provider supports; soft_delete_days is a sensible range; operator_object_ids is non-empty.
- main.tf: the resources in spec Section 4 and nothing more: resource group; storage account with TLS 1.2 minimum, HTTPS only, no nested public access, shared access key DISABLED, default to OAuth, blob versioning, blob and container soft delete at soft_delete_days, public network access left enabled (decided); the `bootstrap` container (private); a CanNotDelete management lock named `lock-tfstate-nodelete` on the storage account; and one Storage Blob Data Contributor role assignment per operator_object_ids entry scoped to the STORAGE ACCOUNT (not the container). Use for_each over a set. Do NOT add restore_policy or change_feed (see spec Section 4 known risks).
- outputs.tf: storage_account_name, storage_account_id, resource_group_name, bootstrap_container_name, blob_endpoint. All with descriptions. None sensitive.
- README.md: what the module does, inputs, outputs, and "run only through scripts/bootstrap.sh (STATE-013)".
- Mandatory tags on every taggable resource come from var.tags.
- config/subscriptions/sub-a.example.yaml: the schema from the spec's Section 2, with obviously fake placeholder values (zero GUIDs, `<org>/<repo>`). Mark it as an example. Do not create any real config file.
- Update .gitignore if needed so state, plans, .terraform/, .tf-data/, and backend_override.tf are ignored.

STEP C: VALIDATE (all offline)
1. `terraform fmt -check -recursive` and fix anything it flags.
2. `terraform init -backend=false` then `terraform validate` in bootstrap/state-backend.
3. Generate the lock file for every platform we use: `terraform providers lock -platform=windows_amd64 -platform=linux_amd64`. Commit-ready, but do not commit.
4. If the installed Terraform supports `terraform test` with `mock_provider`, add tests/state-backend.tftest.hcl (plan-mode, mocked provider) asserting: shared access key is disabled; TLS minimum is 1.2; nested public access is off; versioning is on; the lock level is CanNotDelete; the operator role assignment scope is the storage account; there is exactly one role assignment per operator ID; invalid storage account names and invalid replication types are rejected. If it is not supported, say so and skip.
5. Run tflint and a security scanner (Trivy or Checkov) ONLY if already installed. Report findings; do not silence a finding without telling me why.
6. Confirm no file contains a secret, a real GUID, or a hardcoded subscription, tenant, region, or name inside the module (REPO-003).

STEP D: REPORT
End with: (1) a list of files created or changed; (2) the exact results of each validation command; (3) every [VERIFY] item from the spec you resolved, with its source, and every one still unresolved; (4) any place you deviated from the spec or AGENTS.md, and why (there should be none without my approval); (5) the risks you want me to look at before the first real apply.

If any instruction here conflicts with AGENTS.md, stop, cite the rule ID, and ask.
```

## What happens next

When this session's report is clean, move to Step 4 in `docs/build-order.md`: the read-only half of `scripts/bootstrap.sh` (`name`, `whoami`, `context`, phase detection, and tests). That prompt will be written once this module's real input names are final, so the script and module agree on names and hashing.
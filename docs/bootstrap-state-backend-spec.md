]# Spec: `bootstrap/state-backend` and `scripts/bootstrap.sh`

> Destination: `docs/bootstrap-state-backend-spec.md`. This is a SPEC, not an implementation.
> Governed by `AGENTS.md` v0.7 (rule IDs STATE, AUTH, REPO). Companion to `docs/tf-sh-spec.md` and `docs/deploy-identity-spec.md`. **This document owns the `config/subscriptions/<key>.yaml` schema (Section 2).**
> Status: v0.5 (consolidated). Operator RBAC corrected to storage-account scope; naming suffixes decided; config schema extended for deploy-identity. Items marked **[CONFIRM]** need a human decision; items marked **[VERIFY]** are provider or tooling behaviors the implementer must test, because they could not be confirmed from documentation.

## 0. Bootstrap structure (approved)

`state-backend` cannot grant access to a deployment identity that does not exist yet, and whatever creates that identity needs a state backend of its own. Bootstrap is therefore two root modules, both stored in the subscription's `bootstrap` container:

| Order | Module | Creates | State blob |
|---|---|---|---|
| 1 | `bootstrap/state-backend` (this spec) | Resource group, storage account, `bootstrap` container, delete lock, storage-account-scoped data role for human operators | `state-backend.tfstate` |
| 2 | `bootstrap/deploy-identity` (`docs/deploy-identity-spec.md`) | User-assigned managed identity with a delete lock, GitHub OIDC federated credentials, that identity's RBAC (including Storage Blob Data Contributor on the state account) | `deploy-identity.tfstate` |

This also satisfies AUTH-004: bootstrap runs as a human operator; the deployment identity is a separate principal.

## 1. Purpose and scope

`bootstrap/state-backend` creates, once per onboarded subscription, the storage account that holds all Terraform state for that subscription (STATE-001, STATE-008), plus the first state container (`bootstrap`). It then migrates its own state into that container.

**Priority one for the project:** get every subscription's state backend stood up and its state migrated, so stacks such as the AI landing zone can deploy.

It does NOT: create stack containers (`tf.sh init` does, STATE-007), create the deployment identity (`bootstrap/deploy-identity`), or deploy any workload.

`scripts/bootstrap.sh` is the only sanctioned way to run it (STATE-013). `tf.sh` cannot be used because it assumes the storage account already exists.

## 2. Inputs (canonical config schema)

All per-subscription inputs come from `config/subscriptions/<subscription_key>.yaml`. There is no per-subscription tfvars file; the wrapper converts the config to a gitignored JSON var file. The `tf.sh` and `deploy-identity` specs read subsets of this same file.

```yaml
subscription_key: sub-a
subscription_id: 00000000-0000-0000-0000-000000000000
tenant_id: 00000000-0000-0000-0000-000000000000
location: eastus2              # full Azure location
naming:
  organization: msft           # var.organization
  environment: dev             # var.environment
  region: eus2                 # var.region (short code); set explicitly, never derived from location
state:
  resource_group_name: msft-dev-eus2-tfstate            # must equal computed value (Section 3)
  storage_account_name: msftdeveus2tfstatea1b2          # must equal computed value (Section 3); a1b2 is an example hash
  replication_type: ZRS        # decided default
  soft_delete_days: 30
bootstrap:
  operator_object_ids:         # Entra object IDs of humans allowed to run bootstrap
    - 00000000-0000-0000-0000-000000000000
tags:
  workload: terraform-state
  environment: dev
  owner: perezdaniel
  managed-by: terraform
  repo: <org>/<repo>
github:                        # used by bootstrap/deploy-identity
  owner: <github-owner>
  repository: <repo-name>
  subject_format: classic      # classic (decided) | immutable
  owner_id: ""                 # numeric; required only when immutable
  repository_id: ""            # numeric; required only when immutable
  environments:                # <env> parts; full names derive as <subscription_key>-<env>
    - dev
deploy_identity:               # used by bootstrap/deploy-identity; filled in after it runs
  privilege_profile: minimal   # minimal (default) | standard (needs ADR and approval)
  client_id: ""
  object_id: ""
```

`tf.sh` reads only `subscription_id`, `tenant_id`, `state.storage_account_name`, and `deploy_identity.client_id`. The `naming`, `tags`, `bootstrap`, and `github` keys are used by `bootstrap.sh`.

Object IDs are identifiers, not secrets, and are currently committed (decided). The repo is public, so see Section 16 for the recommended hardening.

## 3. Naming (applies `${organization}-${environment}-${region}`)

The base is `${var.organization}-${var.environment}-${var.region}`, for example `msft-dev-eus2`. `bootstrap.sh` computes every name from the `naming` block; config values must equal the computed values or the wrapper fails (exit 60). Resources fall into three classes (full rules in `AGENTS.md` Section 6):

| Class | Resource | Pattern | Example |
|---|---|---|---|
| Parent | Resource group | `<base>-tfstate` | `msft-dev-eus2-tfstate` |
| Parent | Storage account | `<org><env><region>` + `tfstate` + first 4 hex characters of `sha256(subscription_id)` | `msftdeveus2tfstatea1b2` (22 characters) |
| Supporting | Management lock | `lock-tfstate-nodelete` | `lock-tfstate-nodelete` |
| Container / blob | Bootstrap container | `bootstrap` (reserved; stacks may not use it) | `bootstrap` |
| Container / blob | State blobs | `state-backend.tfstate`, later `deploy-identity.tfstate` | |

Rules:
- Storage account names are 3 to 24 lowercase alphanumeric characters. Budget: `<org><env><region>` may be at most **13 characters**. `msft`+`dev`+`eus2` is 11 (22-character account name), `msft`+`prod`+`eus2` is 12 (23), `msft`+`stage`+`eus2` is 13 (24). Anything longer fails exit 60; the wrapper never truncates.
- Every naming input must match `^[a-z0-9]+$` (no hyphens), because they are concatenated into the storage account name.
- The 4-character hash suffix exists for global uniqueness. If the computed name is already taken, stop and raise it; do not improvise a different suffix.
- `bootstrap.sh name <subscription_key>` prints the computed names so humans never invent them.
- The deployment identity is a supporting resource: `id-deploy-<org>-<env>-<region>` (see `docs/deploy-identity-spec.md` Section 3).

The `-tfstate` suffix and the `tfstate` segment in the storage account name are decided: they keep the state resources distinguishable from other parent resources in the same subscription.

## 4. Resources created by `bootstrap/state-backend`

**Provider: `hashicorp/azurerm` 5.x (decided).** Pin with a pessimistic constraint (for example `~> 5.16`) and commit `.terraform.lock.hcl`. Argument names below must be checked against the documentation for the pinned version **[VERIFY]**; never infer arguments from 4.x examples.

| Resource | Key settings | Notes |
|---|---|---|
| `azurerm_resource_group` | name, location, tags | |
| `azurerm_storage_account` | `account_tier = "Standard"`, `account_replication_type` from config (default `ZRS`), `min_tls_version = "TLS1_2"`, HTTPS-only, `allow_nested_items_to_be_public = false`, `shared_access_key_enabled = false`, `default_to_oauth_authentication = true`, `blob_properties` with `versioning_enabled = true`, `delete_retention_policy` and `container_delete_retention_policy` at `soft_delete_days` | Satisfies STATE-010. Public network access stays enabled with Entra auth (decided for sandbox subscriptions). |
| `azurerm_storage_container` | `name = "bootstrap"`, storage account reference, `container_access_type = "private"` | Management-plane resource, so it works with shared-key access disabled. Check whether the pinned version takes an account ID or an account name **[VERIFY]**. |
| `azurerm_management_lock` | `lock_level = "CanNotDelete"`, scope = storage account, name `lock-tfstate-nodelete` | Satisfies the "delete lock" in STATE-010. |
| `azurerm_role_assignment` (for_each) | Storage Blob Data Contributor, scoped to the **storage account**, one per `bootstrap.operator_object_ids` entry | Lets humans migrate state, and lets `tf.sh init` create stack containers. A container-scoped assignment cannot cover containers that do not exist yet. Whether this built-in role suffices to create a container is **[VERIFY]**; see `docs/deploy-identity-spec.md` Section 7. |

Provider block settings: `subscription_id` from input (AUTH-006), `storage_use_azuread = true`, and **`resource_provider_registrations` set explicitly** (see below).

### Resource provider registration (azurerm 5.x)
In azurerm 5.0 the default for `resource_provider_registrations` changed to `none`, so the provider no longer registers Azure resource providers at startup. Consequences for bootstrap:
- Set the property explicitly in the provider block. Do not rely on the default.
- The module needs at least these providers registered on the subscription: `Microsoft.Storage`, `Microsoft.Authorization` (role assignments and locks), and `Microsoft.Resources`. `deploy-identity` also needs `Microsoft.ManagedIdentity`. **[VERIFY]** this list against the final resource set; many are commonly registered by default on new subscriptions, but do not assume it.
- `bootstrap.sh` preflight checks registration state with `az provider show` and fails (exit 67) with the exact `az provider register --namespace <name>` command for the operator to run. It never registers providers itself, and the agent must not register them without approval (`AGENTS.md` Section 8).
- **[VERIFY]** the allowed values for `resource_provider_registrations` in the pinned version. Only `none` and `legacy` are confirmed here.

### Optional 5.x behavior to leave off for now
- Azure preflight validation is opt-in in 5.x and covers a subset of resources. Leave it off in bootstrap; revisit for stacks.
- Validation of locations and resource provider names through the Azure Metadata Service is off by default in 5.x. Do not enable it without a reason.

### Known provider risks to test before relying on this module **[VERIFY]**
- A provider issue was reported where setting a blob `restore_policy` (point-in-time restore) while shared-key access is disabled caused errors even with `storage_use_azuread = true` (reported against an older provider version, so re-check on 5.x). This spec deliberately omits `restore_policy` and `change_feed`; versioning plus soft delete cover accidental overwrite and deletion. Do not add them without testing a full plan, apply, and re-plan cycle.
- An old issue reported that a storage-account delete lock did not stop Terraform from deleting containers inside it. Behavior may have changed; test it, and do not treat the lock as the only protection for the `bootstrap` container.
- The lock also blocks `terraform destroy` of the account. That is intentional (Section 11).

## 5. Required permissions for the human running bootstrap

| Need | Why |
|---|---|
| Create resource groups and storage accounts in the target subscription | Core resources |
| Create role assignments and management locks | Operator RBAC and the delete lock |
| Read provider registration state | Preflight (Section 8) |
| Wait for RBAC propagation | Account-scoped data access takes time to apply |

Locks and role assignments typically require Owner or User Access Administrator-level permissions. The target subscriptions are sandbox subscriptions where the operator has Owner (decided), so this should succeed. If the wrapper hits an authorization failure, it stops and names the missing permission. It never tries to work around it, and the agent must not request or assign broader access without approval (`AGENTS.md` Section 8).

## 6. State lifecycle (the "temporary local state" pattern)

State for this module lives in container `bootstrap`, key `state-backend.tfstate`, in the account the module itself creates. Because the account does not exist at first, there are three phases.

| Phase | State location | Trigger |
|---|---|---|
| 1. Create | Local file at `.tf-data/bootstrap/<subscription_key>/state-backend/terraform.tfstate` | Storage account does not exist |
| 2. Migrate | Moves to `bootstrap/state-backend.tfstate` | After phase 1 apply succeeds |
| 3. Steady state | Remote | Remote blob exists |

### Mechanism
- `bootstrap/state-backend/backend.tf` is committed with an empty `backend "azurerm" {}` block, like every stack (STATE-005).
- In phase 1 the wrapper writes a gitignored `backend_override.tf` selecting a local backend with the path above, and removes it for phase 2. **[VERIFY]** that Terraform's override-file behavior allows replacing the `backend` block this way with the pinned Terraform version. Fallback if it does not: the wrapper copies the module to `.tf-data/bootstrap/<key>/work/` and swaps `backend.tf` in the copy. Do not fall back to hand-editing `backend.tf` in the repo.
- Remote backend settings are passed by `-backend-config`: storage account, container `bootstrap`, key `state-backend.tfstate`, subscription, tenant, and `use_azuread_auth=true`. Entra authentication is the recommended backend mode. Whether `resource_group_name` is required in this mode is not confirmed **[VERIFY]**; pass it if `init` requires it.
- Local state during phase 1 can contain resource metadata. It lives under the gitignored `.tf-data/` and must never be committed or pasted into issues or PRs (the repo is public).

## 7. Authentication

- Local only (decided): `az login` by a human in `bootstrap.operator_object_ids`. The wrapper verifies the signed-in user's object ID is in that list, and that the active subscription and tenant match config. It never runs `az account set`.
- Bootstrap does not run in CI in v1 (it creates the trust relationships CI depends on).
- The same forbidden-credential check as `tf.sh` applies (`ARM_ACCESS_KEY`, `ARM_SAS_TOKEN`, `ARM_CLIENT_SECRET`, and the storage key, SAS, and connection-string variables). Fail exit 13.
- If OIDC is later added for the backend, note that container-level data-plane permissions require both OIDC and Entra authentication to be enabled on the backend, or Terraform attempts a key-listing call that fails. **[VERIFY]** when relevant.

## 8. `scripts/bootstrap.sh`

```text
scripts/bootstrap.sh <command> <subscription_key> [--module <name>]
```

`--module` defaults to `state-backend`. Allowed: `state-backend`, `deploy-identity` (the latter's behavior is in `docs/deploy-identity-spec.md` Section 10, including the extra `github-vars` command).

| Command | Mutates? | Behavior |
|---|---|---|
| `name` | No | Prints the computed resource names (Section 3). |
| `whoami` | No | Prints the signed-in user's object ID, to add to `bootstrap.operator_object_ids`. |
| `context` | No | Runs all preflight checks, detects the phase, prints the banner. |
| `init` | Local only | Phase-appropriate `terraform init` (local backend in phase 1, `azurerm` backend in phase 3). |
| `plan` | No | Writes `plan.tfplan` in the data dir; prints add/change/destroy counts. A phase 1 plan must be creates only. |
| `apply` | Yes | Applies only the saved plan. Interactive TTY plus typed `<subscription_key>/<module>` confirmation. Not available in CI. |
| `migrate` | Yes | Phase 2 (Section 9). Interactive only. |
| `verify` | No | Confirms the remote blob exists, a fresh plan against remote state shows no changes, the lock and container exist, and each configured operator holds the data role at storage-account scope. |

### Preflight (run in order; first failure exits)
1. Tools present: `bash`, `terraform`, `az`, `yq` (mikefarah v4), `jq`. The script reports missing tools and never installs them.
2. `<subscription_key>` valid; config parses; required keys present; `subscription_key` equals filename; naming inputs match `^[a-z0-9]+$`.
3. Resource group and storage account names equal the computed names; the storage account name length is within 3 to 24 (Section 3).
4. No forbidden credentials in the environment.
5. Active Azure subscription and tenant equal config (STATE-009); signed-in user is a listed operator.
6. Required resource providers are registered (Section 4); otherwise exit 67 with the exact register command.
7. Phase detection:

| Storage account exists? | Remote state blob exists? | Local state file exists? | Phase |
|---|---|---|---|
| No | n/a | No | 1 (create) |
| No | n/a | Yes | Error: orphaned local state; stop and investigate (exit 62) |
| Yes | No | Yes | 2 (migration pending) |
| Yes | No | No | Error: account exists with no state; stop and investigate (exit 63) |
| Yes | Yes | n/a | 3 (steady state) |

8. Banner: module, subscription, account, container, key, phase, and the exact Terraform command.

Account existence is checked on the management plane. The blob check uses `--auth-mode login` and tolerates RBAC propagation delay with retry and backoff (5 attempts, 10 seconds doubling). Never `--account-key` or `--sas-token`.

Passthrough arguments are not supported. Use the commands above.

## 9. Migration procedure (`migrate`)

1. Require phase 2 and an interactive terminal.
2. Back up the local state file to `.tf-data/bootstrap/<key>/state-backend/backup/`.
3. Remove the override file; run `terraform init -migrate-state` with the remote backend configuration. The operator answers Terraform's migration prompt. Never use `-force-copy`.
4. Run `verify`.
5. Only after `verify` passes: delete the local state and plan files, keeping the backup until the operator confirms deletion. Local state can contain resource metadata and must not be committed (STATE-011).
6. Print the next step: run `bootstrap/deploy-identity`.

If any step fails, stop and leave local state and backup intact. Never re-run `apply` in phase 1 after a failed migration without human review.

## 10. Outputs and config write-back

Module outputs: `storage_account_name`, `storage_account_id`, `resource_group_name`, `bootstrap_container_name`, `blob_endpoint`. None are sensitive. The wrapper does not edit the config file. It prints the values the operator should confirm in `config/subscriptions/<key>.yaml`. Config is edited by the human (or by the agent with approval) and reviewed.

## 11. Teardown and recovery

- There is no automated teardown. The delete lock and soft delete are deliberate.
- Removing a subscription's state backend requires: all stack state migrated or destroyed, explicit human approval, an ADR, and manual lock removal by the owner. The wrapper never removes a lock.
- Recovery from accidental blob deletion or overwrite uses blob versioning and soft delete. Document the restore procedure in `docs/state-management.md`.

## 12. Exit codes

Same ranges as `tf.sh` where meanings match (10 tool, 11 input, 12 config, 13 credentials, 20 subscription mismatch, 21 auth, 22 authorization, 99 unexpected), plus:

| Code | Meaning |
|---|---|
| 60 | A computed name does not match config, or the storage account name is out of range |
| 61 | Signed-in user is not a listed operator |
| 62 | Orphaned local state |
| 63 | Account exists but no state anywhere |
| 64 | Phase mismatch for the requested command |
| 65 | Verification failed |
| 66 | Migration interrupted |
| 67 | A required resource provider is not registered |
| 68, 69 | Reserved for `deploy-identity` (see `docs/deploy-identity-spec.md` Section 13) |

## 13. Acceptance tests

Unit tests (`bats`, with mocked `az` and `terraform`):
1. `name` returns the same value for the same inputs, a different suffix for another subscription ID, and a result of 3 to 24 lowercase alphanumeric characters.
2. `msft`/`dev`/`eus2` yields 22 characters; `msft`/`prod`/`eus2` yields 23; `msft`/`stage`/`eus2` yields 24; `contoso`/`prod`/`eus2` (15 characters combined) fails exit 60 without truncating.
3. Naming inputs containing hyphens or uppercase fail exit 12.
4. A config name that differs from the computed name fails exit 60.
5. Phase detection returns the correct phase (or exit 62/63) for every row of the Section 8 table.
6. Forbidden credential variables fail exit 13 without echoing values.
7. A non-operator user fails exit 61; a subscription mismatch fails exit 20 and never runs `az account set`.
8. An unregistered required resource provider fails exit 67, prints the register command, and never runs `az provider register`.
9. `apply` without a saved plan, or non-interactively, fails.
10. `migrate` never passes `-force-copy`, and leaves backup and local state intact on failure.
11. No mocked `az` call ever includes `--account-key`, `--sas-token`, or a key-listing operation.

Integration tests (against the owner's sandbox subscriptions, run by the human):
12. A phase 1 plan is creates only; apply succeeds with shared-key access disabled and `resource_provider_registrations` set explicitly.
13. A second plan immediately after apply shows no changes (catches provider read-after-write problems).
14. Migration succeeds; `verify` passes; a subsequent plan shows no changes against remote state.
15. A stack container created by `tf.sh init` (as the operator, using the account-scoped data role) works with the account.
16. `terraform destroy` is blocked by the lock.

Static checks: `terraform fmt`, `validate`, `tflint`, a security scanner, `shellcheck`, `shfmt`, and secret scanning.

## 14. Relationship to other documents

- `AGENTS.md` v0.7 reflects this spec (two-module split, STATE-013, naming, operator scope).
- `docs/tf-sh-spec.md` v0.4 reads the subset of the Section 2 schema it needs.
- `docs/deploy-identity-spec.md` v0.3 is module 2; its `bootstrap.sh` extensions are defined there.
- `docs/build-order.md` gives the order of work.

## 15. Decisions and open items

### Decided
| Item | Decision |
|---|---|
| Bootstrap structure | Two root modules: `state-backend`, then `deploy-identity` |
| Base naming | `${organization}-${environment}-${region}`; parent, supporting, and container/blob classes |
| Resource group suffixes | `-tfstate` and `-identity` |
| Environment scope | `naming.environment` belongs to the subscription's state backend; stacks take their own `environment` from instance tfvars |
| Provider | `hashicorp/azurerm` 5.x, pessimistic pin plus lock file |
| Replication | ZRS default |
| Operator access | Storage Blob Data Contributor at storage-account scope |
| Operator object IDs | Committed to the repo |
| Bootstrap execution | Local-only until state is migrated to the deployed accounts |
| Priority one | Stand up each state backend and migrate state |
| Target subscriptions | Sandbox, operator has Owner |
| Network model | Public endpoint with Entra auth first; restrict later or per client |
| Repository | Public |

### Still open
1. **[CONFIRM]** Whether real IDs stay in the public repo or move to untracked files with committed examples (Section 16).
2. **[VERIFY]** Override-file backend swap; whether `resource_group_name` is required for the backend with Entra auth; allowed values and required providers for resource provider registration; provider risks in Section 4; container resource argument form.

## 16. Public repository hygiene

The repository is public and the storage endpoints are public (Entra-authenticated, shared keys disabled). Public network access to storage is not the same as public data: with shared-key access disabled and no anonymous access, data-plane calls need an Entra identity with an RBAC role.

Implications for what lives in the repo:
- `config/subscriptions/<key>.yaml` currently holds tenant, subscription, and operator object IDs. They are identifiers, not credentials, and committing them was your decision. They still tell anyone which tenant and subscriptions to probe, and they are hard to remove from git history once pushed.
- **Recommended hardening [CONFIRM]:** commit only `config/subscriptions/*.example.yaml` and keep real files untracked locally. CI then needs a way to obtain the real config, for example generated from the GitHub environment secrets; this is not yet specified. Check git history for anything already committed.
- Never commit state, plan files, `.tf-data/`, `*.tfvars` with sensitive values, or tool output pasted from real runs. Plan and state output can expose resource names, IDs, and configuration.
- Keep secret scanning and push protection enabled. Do not run workflows with deployment credentials on pull requests from forks; deployment jobs run only from the protected branch in protected Environments.
- Do not include Microsoft-confidential or customer information in code, docs, issues, or examples.
- Confirm the repository's placement and ownership complies with applicable internal open-source guidance. The agent must not change visibility, push, or open PRs without approval.
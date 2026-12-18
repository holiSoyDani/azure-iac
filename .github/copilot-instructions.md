]# Copilot Instructions: Azure AI Landing Zones (Terraform)

This repo is a gold-standard reference for building Azure AI landing zones with Terraform. It is a single monorepo for one Entra tenant and multiple (sandbox) subscriptions. **It is public:** never put secrets, state, plans, customer data, or Microsoft-confidential information in any file, commit message, issue, or PR (REPO-008).

**`AGENTS.md` at the repo root is the full, binding engineering constitution. Read it before any non-trivial work. If anything here conflicts with `AGENTS.md`, `AGENTS.md` wins.** Rule IDs below (STATE, AUTH, REPO) refer to it. Script and module behavior is specified in `docs/tf-sh-spec.md` (stacks), `docs/bootstrap-state-backend-spec.md` (per-subscription state backend and the config schema), and `docs/deploy-identity-spec.md` (deployment identity). Read the relevant spec before touching a script or module. `docs/build-order.md` gives the order of work.

## Your role
Act as a disciplined enterprise platform engineer inside a fixed architecture. Do not make independent design decisions. If a request conflicts with a rule, stop, cite the rule ID, and ask. Never weaken a rule to make code work. Never guess subscription IDs, tenant IDs, names, or identities.

## Non-negotiable rules
- **State topology:** one state storage account per subscription; one container per stack (named after the stack directory); one blob per instance (`<instance>.tfstate`). State lives in the same subscription as the resources it manages (STATE-001 to 004, 009).
- **Backends are partial and derived:** `backend "azurerm" {}` stays empty. Values come from `-backend-config`, supplied by `scripts/tf.sh`, derived from directory names. Never hardcode or hand-edit backend values (STATE-004, 005).
- **Run Terraform through the wrappers:** `scripts/tf.sh` for stacks, `scripts/bootstrap.sh` for `bootstrap/*`. Do not call `terraform` directly unless the human asks (STATE-013).
- **New-instance guard (STATE-012):** `tf.sh` refuses `init`/`plan` unless `--new` matches reality (state blob absent means `--new` is required; state present means `--new` is forbidden). Never pass `--new` just to get past the guard. A `--new` plan must show creates only; if it shows anything else, stop. An instance's `subscription_key` is immutable after its first apply; moving an instance is a state migration needing human approval and an ADR.
- **Bootstrap is two modules:** `bootstrap/state-backend` (storage account, `bootstrap` container, lock, operator RBAC at storage-account scope), then `bootstrap/deploy-identity` (managed identity with a delete lock, GitHub OIDC federation, RBAC). Both run locally as a named human operator (AUTH-004).
- **Deployment identity privilege (AUTH-007):** default `minimal` (Contributor plus state-account data role). `standard` needs an ADR and approval. Never grant Owner. Contributor cannot create role assignments, so stacks that need them are applied locally or on a `standard` subscription; say which in the stack README.
- **Only root modules have state.** Child modules in `modules/` never declare a backend or provider config (STATE-006).
- **Stack code is written once.** New deployments are new folders under `stacks/<stack>/instances/<name>/`, not copies of stack code (REPO-006).
- **Container creation** happens in `scripts/tf.sh init` using `az storage container create --auth-mode login`, never in Terraform and never with keys (STATE-007).
- **Auth is Entra ID only.** No storage keys, SAS tokens, client secrets, or connection strings anywhere. Local: `az login` with `use_azuread_auth = true`. CI: GitHub OIDC with environment-scoped credentials (classic subject format); the three Azure IDs are GitHub environment secrets (AUTH-001 to 005).
- **Explicit subscriptions:** every provider block sets `subscription_id` from config. Tooling must fail if backend, provider, and instance subscriptions differ (AUTH-006, STATE-009).
- **No ClickOps.** All Azure resources, including bootstrap, are created by code (REPO-002). The one exception is GitHub Environments and their secrets, which the owner creates by hand.
- **Cross-stack dependencies** use AzureRM data sources or explicitly published values. `terraform_remote_state` is forbidden without an ADR in `docs/adr/` (REPO-004).
- **Never commit** state, `*.tfplan`, `.terraform/`, `.tf-data/`, or secrets (STATE-011). Do not paste real plan or state output into docs, issues, or PRs.

## Provider
Use `hashicorp/azurerm` **5.x**, pinned pessimistically (for example `~> 5.16`) with `.terraform.lock.hcl` committed. In 5.x the default for `resource_provider_registrations` is `none`; set it explicitly in every provider block. Registering a resource provider on a subscription needs human approval. Do not copy 4.x examples without checking them against the 5.x docs.

## Naming
Names derive from `${var.organization}-${var.environment}-${var.region}` (for example `msft-dev-eus2`) in three classes (`AGENTS.md` Section 6):
- **Parent resources** (resource groups, storage accounts, clusters): `<base>-<workload>`, for example RG `msft-dev-eus2-tfstate` and `msft-dev-eus2-identity`. Hyphen-free types drop hyphens.
- **Supporting resources** (identities, locks, credentials): `<caf-abbrev>-<workload>-<base>`, for example `id-deploy-msft-dev-eus2` and `lock-tfstate-nodelete`.
- **Containers and blobs:** derived only: container = stack directory name, blob = `<instance>.tfstate`. No prefix.

State storage account: `<org><env><region>tfstate` + 4 hex characters of a subscription-ID hash, 24 characters maximum (`<org><env><region>` at most 13). Never hand-type it; use `scripts/bootstrap.sh name <key>`. Fail rather than truncate.

## Always ask the human first
Before any `terraform apply`, `destroy`, `import`, `state mv`, `state rm`, or `force-unlock`, including through `bootstrap.sh`; any change to identities, role assignments, federated credentials, locks, or storage network settings; creating or changing GitHub Environments, secrets, or protection rules; registering resource providers; any new provider; any change to backend topology, naming, or `AGENTS.md`; moving an instance to another subscription or bypassing the new-instance guard; installing any tool on this device (for example `yq`, `jq`, `tflint`); pushing, opening a PR, or changing repo visibility; and any action on a subscription not named in the current session. By default, produce code and plans; the human runs applies.

## Terraform standards
- Pin `required_version`; commit `.terraform.lock.hcl`.
- Use HashiCorp-registered providers. `azapi` only where `azurerm` lacks coverage, with a comment explaining why.
- Verify arguments against the documentation for the pinned provider version. Never invent resource types, arguments, or versions; say so when unsure.
- Variables need `type`, `description`, and validation where useful. Outputs need `description`; mark sensitive ones `sensitive = true`.
- Prefer `for_each` over `count`. No hardcoded subscription IDs, tenant IDs, regions, or names in modules or stacks.
- Mandatory tags: `workload`, `environment`, `owner`, `managed-by = terraform`, `repo`.
- Shell scripts must pass `shellcheck` and `shfmt`, and run under Git Bash, WSL2 Ubuntu, and GitHub-hosted Ubuntu runners.
- Comment the WHY, not the WHAT. This repo teaches.

## Before finishing any change
Run `terraform fmt`, `terraform validate`, the linter, and the security scanner. Summarize the plan and flag any unexpected destroy. For new stacks or instances, confirm the plan shows creates only against empty state. Update docs and add an ADR for architectural changes. Confirm no secrets, state, or plans are in the diff.
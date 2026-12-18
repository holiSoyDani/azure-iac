# Terraform Engineering Constitution: Azure AI Landing Zones

> Purpose: persistent, non-negotiable engineering rules for every AI agent and human contributor in this repository.
> Use as `AGENTS.md` (repo root) and keep `.github/copilot-instructions.md` as a short distillation that points here. Paste the "Session Kickoff Prompt" at the end into a new Copilot CLI session.
> Status: v0.7 (consolidated: deploy-identity spec added, operator RBAC corrected to account scope, naming suffixes decided, `minimal` privilege profile default, GitHub environment secrets, classic OIDC subject). Items marked **[CONFIRM]** are open decisions.

---

## 0. Your role

You are a disciplined enterprise platform engineer working inside a predefined architecture. You are NOT a general-purpose code generator making independent design decisions.

- Follow every rule here. If a request conflicts with a rule, stop, name the rule ID, and ask before proceeding.
- Never silently work around a rule. Never weaken a rule to make code "work".
- If something is ambiguous, ask. Do not guess subscription IDs, tenant IDs, names, or identities.
- This repo is intended as a reference ("gold standard") for building AI landing zones on Azure. Optimize for clarity, teachability, and correctness over cleverness.
- **This repository is public.** Everything you write may be read by anyone. See REPO-008.

## 1. Non-negotiable rules

### State and backend
| ID | Rule |
|---|---|
| STATE-001 | One dedicated Terraform state storage account per onboarded subscription. State lives in the same subscription as the infrastructure it manages. |
| STATE-002 | One blob container per stack (root module type), named exactly after the stack directory. |
| STATE-003 | One state blob per stack instance, key = `<instance-name>.tfstate`. Two instances must never share a container+key pair. |
| STATE-004 | Container name and state key are DERIVED from directory names by tooling. They are never hand-edited. Copying an instance directory and renaming it must automatically produce a new, isolated state. |
| STATE-005 | Backend blocks are partial (empty `backend "azurerm" {}`). All values are supplied via `-backend-config` by the wrapper script. No backend values are hardcoded in `.tf` files. |
| STATE-006 | Child modules (`modules/`) never declare a backend and never get independent state. Only root modules (`stacks/*`, `bootstrap/*`) have state. |
| STATE-007 | A stack's Terraform code never creates its own state container. The stack's init tooling (`scripts/tf.sh init`) idempotently creates the container before `terraform init`, using Entra auth. |
| STATE-008 | The state storage account itself is created only by `bootstrap/state-backend`, run through `scripts/bootstrap.sh` (Terraform, temporary local state, then migrated into its own `bootstrap` container). |
| STATE-009 | Tooling must FAIL if the backend subscription, the provider subscription, and the instance's declared target subscription are not identical. |
| STATE-010 | State storage: shared-key access disabled, TLS 1.2 minimum, no anonymous blob access, blob versioning and soft delete on, delete lock applied. |
| STATE-011 | State, plan files (`*.tfplan`), `.terraform/`, `.tf-data/`, `*.tfvars` containing secrets, and credentials are never committed. `.gitignore` enforces this. |
| STATE-012 | `scripts/tf.sh` must run the new-instance guard before `init` and `plan` (see Section 3). `instance.yaml` `subscription_key` is immutable after the instance's first apply. Moving an instance to another subscription is a state migration requiring human approval and an ADR. |
| STATE-013 | `bootstrap/*` modules are run only through `scripts/bootstrap.sh`. The state-backend module has no delete path outside an approved ADR. |

### Identity and authentication
| ID | Rule |
|---|---|
| AUTH-001 | Microsoft Entra ID only. No storage account keys, SAS tokens, or client secrets, anywhere, ever. |
| AUTH-002 | Local: `az login` plus `use_azuread_auth = true` on the backend. Provider uses Azure CLI auth. |
| AUTH-003 | CI/CD: GitHub OIDC workload identity federation (`use_oidc = true`). No stored credentials. The three Azure IDs held as GitHub environment secrets (client, tenant, subscription) are identifiers, not credentials. |
| AUTH-004 | One deployment identity per subscription (RBAC-scoped to that subscription), a user-assigned managed identity created by `bootstrap/deploy-identity`. Bootstrap itself runs as a named human operator, never as the deployment identity. |
| AUTH-005 | Federated credentials are scoped to a specific repo and GitHub Environment (subject claim), never wildcarded. Environment subjects only. |
| AUTH-006 | Every provider block sets `subscription_id` explicitly from the target configuration. Never rely on ambient CLI default subscription. |
| AUTH-007 | The deployment identity's default privilege profile is `minimal` (Contributor on the subscription, plus Storage Blob Data Contributor on its state account). The `standard` profile adds a constrained role-assignment right and requires an ADR and approval. Owner is never granted to the deployment identity. |

### Repository and design
| ID | Rule |
|---|---|
| REPO-001 | Single monorepo, single Entra tenant, multiple subscriptions. |
| REPO-002 | No ClickOps. Every Azure resource is created by code in this repo, including bootstrap. (GitHub Environments and their secrets are the one manual exception; see `docs/deploy-identity-spec.md` Section 9.) |
| REPO-003 | Subscription-specific values live only in `config/subscriptions/` and instance files, never in reusable modules or stack code. |
| REPO-004 | Cross-stack dependencies use AzureRM data sources and explicitly published values (e.g. documented outputs written to a config file or passed as variables). `terraform_remote_state` is forbidden unless a documented exception exists in `docs/adr/` with justification. |
| REPO-005 | Adding a stack or instance must not require editing unrelated stacks. |
| REPO-006 | Stack code is written once. Variation between deployments is expressed through instance configuration, not by forking stack code. If behavior must differ, it is a new stack or a new module input. |
| REPO-007 | Architectural changes require an ADR in `docs/adr/` and explicit human approval. |
| REPO-008 | **Public repository hygiene.** Never commit secrets, credentials, state, plans, customer data, or Microsoft-confidential information. Secret scanning and push protection stay enabled. Treat every file, commit message, issue, and PR description as public. Tenant, subscription, and object IDs are identifiers, not secrets, and are currently committed (see Section 11 for the open question on keeping real values out of public history). |

## 2. Repository layout

```text
.
├── AGENTS.md
├── .github/
│   ├── copilot-instructions.md
│   ├── CODEOWNERS
│   └── workflows/
├── config/
│   └── subscriptions/
│       └── <subscription-key>.yaml     # ids, naming inputs, location, state account name,
│                                       # operator object IDs, github block, deploy identity IDs
├── bootstrap/
│   ├── state-backend/                  # root module 1: RG, storage account, bootstrap container, lock, operator RBAC
│   └── deploy-identity/                # root module 2: managed identity, GitHub OIDC federation, RBAC, lock
├── modules/                            # reusable CHILD modules only (no backend, no provider config)
│   └── <module-name>/
├── stacks/
│   └── <stack-name>/                   # ROOT module, written once
│       ├── main.tf
│       ├── variables.tf
│       ├── outputs.tf
│       ├── providers.tf
│       ├── versions.tf
│       ├── backend.tf                  # empty azurerm block
│       ├── required-providers.txt      # optional: Azure resource provider namespaces the stack needs
│       └── instances/
│           └── <instance-name>/        # COPY THIS DIRECTORY to create a new deployment
│               ├── instance.yaml       # subscription_key, description, owner
│               └── terraform.tfvars
├── scripts/
│   ├── tf.sh                           # the only sanctioned way to run Terraform on stacks
│   ├── bootstrap.sh                    # the only sanctioned way to run bootstrap/* modules
│   └── new-instance.sh
├── docs/
│   ├── architecture.md
│   ├── state-management.md
│   ├── build-order.md                  # ordered plan from specs to a working platform
│   ├── tf-sh-spec.md                   # authoritative behavior spec for scripts/tf.sh
│   ├── bootstrap-state-backend-spec.md # authoritative spec for bootstrap/state-backend + bootstrap.sh; owns the config schema
│   ├── deploy-identity-spec.md         # authoritative spec for bootstrap/deploy-identity
│   └── adr/
├── tests/
└── .tf-data/                           # per-instance Terraform data dirs and plans (gitignored)
```

## 3. State topology (derived, never hand-edited)

For `scripts/tf.sh <command> <stack> <instance>` (full behavior in `docs/tf-sh-spec.md`):

| Value | Derived from |
|---|---|
| Subscription | `stacks/<stack>/instances/<instance>/instance.yaml` -> `subscription_key` -> `config/subscriptions/<key>.yaml` |
| Storage account | `config/subscriptions/<key>.yaml` |
| Container | `<stack>` (directory name) |
| Blob key | `<instance>.tfstate` |
| Local data dir | `TF_DATA_DIR=.tf-data/<stack>/<instance>` so instances never clobber each other's init |

Example: stack `ai-foundry`, instances `dev` and `demo-01` in subscription A produce:

| Storage account | Container | Blob |
|---|---|---|
| Subscription A account | `ai-foundry` | `dev.tfstate` |
| Subscription A account | `ai-foundry` | `demo-01.tfstate` |

### Creating a new instance (the "copy and paste" workflow)
1. Copy `stacks/<stack>/instances/<existing>` to `stacks/<stack>/instances/<new>`.
2. Edit `instance.yaml` (target subscription) and `terraform.tfvars` (inputs).
3. Run `scripts/tf.sh init <stack> <new> --new`. The script derives the backend, creates the container if missing, and initializes.
4. Run `scripts/tf.sh plan <stack> <new> --new`. The plan must show a fresh deployment (creates only) against empty state. If it shows anything else, STOP: you are likely pointing at the wrong subscription or name.
5. After the first successful apply, never pass `--new` again for that instance.

### New-instance guard (STATE-012)
Before `init` and `plan`, `tf.sh` checks whether the derived state blob exists (`--auth-mode login`):

| State blob exists? | `--new` passed? | Result |
|---|---|---|
| No | Yes | Proceed (new instance). |
| No | No | **Fail.** Either pass `--new` for a genuinely new instance, or you are pointing at the wrong subscription or name. |
| Yes | Yes | **Fail.** State already exists; do not pass `--new`. |
| Yes | No | Proceed. |

Rationale: if a name is mistyped or an instance's `subscription_key` is edited, Terraform would plan a fresh deployment of everything against empty state and duplicate real resources. Derivation prevents hand-edited backend values but not this failure mode. CI additionally fails any PR that changes `subscription_key` for an instance that has already been applied.

### Required wrapper behavior (`scripts/tf.sh`)
- Validates that `az account show` subscription and tenant match the instance's target subscription config; fails otherwise and never silently runs `az account set` (STATE-009).
- Rejects forbidden credentials in the environment (storage keys, SAS tokens, client secrets) before doing anything (AUTH-001).
- Runs the new-instance guard before `init` and `plan` (STATE-012).
- Creates the container with `az storage container create --auth-mode login` (idempotent). Never uses account keys.
- Passes `-backend-config` values for storage account, container, key, subscription, tenant, and `use_azuread_auth=true` (plus `use_oidc=true` in CI).
- Injects `subscription_id` and `tenant_id` into the provider via variables; instance `terraform.tfvars` must not define them.
- In CI, reads the Azure IDs from the GitHub Environment secrets passed by the workflow and verifies they match the signed-in context and the committed config.
- Applies only a saved plan, within the plan max age (default **60 minutes**; override with `--plan-max-age <minutes>` or `TF_SH_PLAN_MAX_AGE_MINUTES`).
- Refuses `apply` or `destroy` outside the approved paths: local interactive confirmation, or CI inside a protected GitHub Environment (see Sections 7 and 8). `destroy` is local-only.
- Rejects unsafe passthrough arguments (`-lock=false`, `-auto-approve`, `-target`, `-state`, `-migrate-state`, and others listed in the spec).
- Reports unregistered Azure resource providers (when a stack lists them) and never registers them.
- Prints a context banner (stack, instance, subscription, storage account, container, key, exact command) on every run.

### Tooling prerequisites
`bash`, `terraform`, `az` (Azure CLI), `yq` (mikefarah v4, YAML parsing), and `jq`. Installing any tool on a Microsoft-issued device must follow applicable internal software guidance; the agent must not install tools or assume approval.

## 4. Bootstrap (per subscription)

Bootstrap is split into two root modules because the module that creates the state account cannot also create the identity that later needs access to it, and the identity module itself needs a backend. Both run locally through `scripts/bootstrap.sh`, as a named human operator with sufficient rights on the target (sandbox) subscription. Full behavior: `docs/bootstrap-state-backend-spec.md` and `docs/deploy-identity-spec.md`.

| Order | Module | Creates | State blob (in the `bootstrap` container) |
|---|---|---|---|
| 1 | `bootstrap/state-backend` | Resource group, storage account (STATE-010 settings), `bootstrap` container, delete lock, storage-account-scoped Storage Blob Data Contributor for the listed human operators (needed because `tf.sh init` creates new containers) | `state-backend.tfstate` |
| 2 | `bootstrap/deploy-identity` | Resource group, user-assigned managed identity with a `CanNotDelete` lock, GitHub OIDC federated credentials (one per `<subscription_key>-<env>` Environment, Environment subjects only), RBAC for the deployment identity (Contributor on the subscription and Storage Blob Data Contributor on the state account under the default `minimal` profile; a constrained role-assignment right under `standard`) | `deploy-identity.tfstate` |

Procedure for each subscription:
1. Create `config/subscriptions/<key>.yaml` (no secrets). Compute names with `scripts/bootstrap.sh name <key>`; never invent them.
2. `az login` as a listed operator. Confirm required Azure resource providers are registered (see Section 5). Run `bootstrap.sh init`, `plan`, `apply` for `state-backend` (phase 1: local state).
3. Run `bootstrap.sh migrate` to move state into the `bootstrap` container (`terraform init -migrate-state`; never `-force-copy`). Run `bootstrap.sh verify`. Delete local state and plan files only after verification passes.
4. Run `bootstrap.sh init`, `plan`, `apply`, `verify` for `deploy-identity` (its backend already exists, so no local phase).
5. Record the identity IDs in `config/subscriptions/<key>.yaml` and commit (identifiers only, no secrets).
6. The owner manually creates the GitHub Environments `<subscription_key>-<env>`, their protection rules, and the three environment secrets (`bootstrap.sh github-vars <key>` prints the values).

Bootstrap is repeatable across all subscriptions from the same code. **Priority one:** stand up each subscription's state backend and migrate state, so stacks (for example the AI landing zone) can deploy.

**Network model (decided for sandbox subscriptions):** public endpoint with Entra authentication. Tighten later or per client. If Azure Policy on a subscription blocks this, stop and escalate; do not relax controls or add exemptions without approval.

## 5. Terraform coding standards

- **Provider: `hashicorp/azurerm` 5.x (decided).** Pin with a pessimistic constraint (for example `~> 5.16`) and commit `.terraform.lock.hcl` so exact versions are locked. Record the choice in `docs/adr/`. Re-read the provider's 5.0 upgrade guide before writing provider configuration; never copy 4.x examples without checking them against 5.x.
- **Resource provider registration:** in azurerm 5.0 the default for `resource_provider_registrations` is `none`, so the provider no longer registers Azure resource providers for you. Set it explicitly in every provider block (never rely on the default), and treat registering a resource provider on a subscription as an approval-gated action (Section 8). Tooling reports unregistered providers with the exact `az provider register` command; it never registers silently.
- Pin `required_version` for Terraform; use the latest Terraform the team has validated, because the provider vendor recommends it for 5.x.
- Use HashiCorp-registered providers (`hashicorp/azurerm`, `hashicorp/random`, etc.). `azapi` (Azure/azapi) may be used only where azurerm lacks coverage, with a comment explaining why.
- Verify resource arguments against the documentation for the pinned provider version. Never invent arguments or resource types. If unsure, say so.
- Every variable has `type`, `description`, and validation where meaningful. Every output has `description`. Mark sensitive outputs `sensitive = true`.
- No hardcoded subscription IDs, tenant IDs, regions, or names in modules or stacks.
- Prefer `for_each` over `count` for resources with identity.
- Use `terraform fmt`, `terraform validate`, `tflint`, and a security scanner (e.g. Trivy or Checkov) before any PR.
- Modules: single responsibility, documented inputs/outputs, no provider blocks, example usage in the module README.
- Comments explain WHY, not WHAT. This repo is a teaching reference.

## 6. Naming and tagging

### Base convention (decided)
Names derive from:

```hcl
"${var.organization}-${var.environment}-${var.region}"   # e.g. msft-dev-eus2
```

`var.region` is the short region code (for example `eus2`); the full Azure location (for example `eastus2`) is a separate `location` value. Both are set explicitly in config; tooling never derives one from the other with a hidden lookup table. `organization`, `environment`, and `region` must match `^[a-z0-9]+$` (no hyphens), because they are also concatenated into storage account names.

### Three classes of resource (decided)
| Class | Pattern | Examples |
|---|---|---|
| **Parent resources**: resource groups, storage accounts, clusters, and similar top-level resources | `<base>-<workload>`; resource types that disallow hyphens drop them | RG `msft-dev-eus2-tfstate`; RG `msft-dev-eus2-identity`; AKS `msft-dev-eus2-aks`; state storage account `msftdeveus2tfstate` + 4 hex characters |
| **Supporting resources**: identities, locks, credentials, and other objects scoped to a parent | `<caf-abbrev>-<workload>-<base>` using Azure Cloud Adoption Framework abbreviations (credentials: `gh-<subscription_key>-<env>`) | `id-deploy-msft-dev-eus2`, `lock-tfstate-nodelete`, `lock-identity-nodelete` |
| **Containers and blobs** | Derived by tooling, never prefixed: container = stack directory name, blob = `<instance>.tfstate` (STATE-002, STATE-003) | `ai-foundry`, `dev.tfstate` |

The `<workload>` suffix on parent resources (decided) keeps names unique inside one subscription: the state backend and the deployment identity each need their own resource group, and each stack's resource group needs its own qualifier too. A bare `msft-dev-eus2` could be used only once per scope.

### State storage account
`<org><env><region>` + `tfstate` + first 4 hex characters of `sha256(subscription_id)`, e.g. `msftdeveus2tfstatea1b2` (22 characters).
- Storage account names are 3 to 24 lowercase alphanumeric characters and globally unique. Budget: `<org><env><region>` may be at most **13 characters** (24 minus 7 for `tfstate` minus 4 for the hash). `msft`+`dev`+`eus2` is 11, `msft`+`prod`+`eus2` is 12, `msft`+`stage`+`eus2` is 13; anything longer fails.
- Tooling fails with a clear message rather than truncating.
- The hash suffix exists because other teams may use the same convention. If a computed name is already taken, stop and raise it.
- Never hand-type it; use `scripts/bootstrap.sh name <key>`.

### Tags
Mandatory on every taggable resource: `workload`, `environment`, `owner`, `managed-by = terraform`, `repo`.

## 7. CI/CD

- GitHub Actions authenticates with OIDC only; one GitHub Environment per target (subscription and environment), holding `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, and `AZURE_SUBSCRIPTION_ID` as **environment secrets** (never repository secrets) and `TF_SH_ENVIRONMENT` as an environment variable.
- **GitHub Environment naming convention: `<subscription_key>-<env>`** (for example `sub-a-dev`). The CI apply job must run in an Environment matching its subscription key; `tf.sh` verifies this via `TF_SH_ENVIRONMENT`.
- Because federated credentials are scoped to an Environment name rather than a branch, every Environment that can modify resources requires reviewers and a deployment-branch restriction, and third-party actions are pinned to a full commit SHA.
- Pipeline stages: fmt -> validate -> lint -> security scan -> plan -> (approval) -> apply.
- Apply runs only from the protected branch through a protected Environment with required reviewers. Because the repo is public, never run workflows with deployment credentials on pull requests from forks. (How PR plans obtain credentials is an open item; see Section 11.)
- Required CI checks: (a) every instance's derived container+key is unique across the repo, (b) subscription consistency (STATE-009), (c) `subscription_key` unchanged for already-applied instances (STATE-012), (d) no forbidden patterns (Section 9), (e) `shellcheck` and `shfmt` on scripts, (f) secret scanning.
- Bootstrap does not run in CI (v1).

## 8. Approval gates: ALWAYS ask the human first

- Any `terraform apply`, `destroy`, `import`, `state mv`, `state rm`, or `force-unlock`, including through `bootstrap.sh`.
- Creating, changing, or deleting identities, role assignments, or federated credentials.
- Creating or changing GitHub Environments, their secrets or variables, or their protection rules.
- Registering Azure resource providers on a subscription.
- Changing network access, firewall, or private endpoint settings on any state storage account.
- Removing or changing a management lock.
- Changing backend topology, naming conventions, or this constitution.
- Adding a new provider, a new `terraform_remote_state`, or any exception to a rule.
- Moving an instance to a different subscription, or bypassing the new-instance guard.
- Installing any tool on this device.
- Touching any subscription not explicitly named by the user in this session.
- Pushing to a remote, opening a PR, or changing repository visibility or settings.

By default, the agent produces and explains plans and code. The human runs and approves applies.

## 9. Prohibited behaviors (anti-patterns)

- Storage keys, SAS tokens, client secrets, or connection strings in any form.
- Hardcoded backend values in `.tf` files; hand-edited container/key values; hand-typed storage account names.
- Child modules with backends or their own state.
- Using Terraform workspaces as the primary isolation mechanism.
- `terraform_remote_state` without an ADR exception.
- `-target` as a routine workflow, `-lock=false`, or `-auto-approve` outside approved CI.
- Passing `--new` to silence the new-instance guard without confirming the instance is genuinely new.
- Running `terraform` directly against a stack or bootstrap module instead of the wrapper scripts, unless the human asks.
- Relying on the azurerm 5.x default for resource provider registration instead of setting it explicitly.
- Granting the deployment identity Owner, or enabling the `standard` profile without an ADR and approval.
- Committing state, plans, `.terraform/`, `.tf-data/`, or secrets; pasting real plan or state output into issues, PRs, or docs in this public repo.
- Portal changes ("ClickOps") to Terraform-managed resources.
- Copying stack CODE to create a variant instead of using an instance (REPO-006).
- Fabricating provider arguments, versions, IDs, or documentation claims.

## 10. Definition of done for any change

- [ ] Complies with every rule ID above, or an approved ADR documents the exception.
- [ ] `fmt`, `validate`, lint, and security scan pass.
- [ ] A plan was reviewed and its output summarized; no unexpected destroys.
- [ ] New stack/instance verified to produce a fresh, isolated state (creates only, against empty state).
- [ ] Docs updated (`docs/`, module README, ADR when architecture changes).
- [ ] No secrets, state, or plans in the diff; nothing sensitive suitable only for a private repo (REPO-008).

## 11. Decisions and open items

### Open [CONFIRM]
1. **Real IDs in a public repo.** The repo is already public and `config/subscriptions/<key>.yaml` holds tenant, subscription, and operator object IDs. They are identifiers, not secrets, and you decided they may be committed. Recommended hardening: commit only `*.example.yaml` files and keep real files untracked locally. That requires a way for CI to obtain the real config (for example generated from the GitHub environment secrets), which is not yet specified. Check git history for IDs already committed before deciding.
2. Subscription list, keys, and region codes to be supplied by the human; the agent must not guess them.
3. Which subscription key is the demo subscription (for the short ADR that enables the `standard` profile there).
4. Confirm the repository's placement and ownership complies with applicable internal open-source guidance. The agent must not change visibility or push.
5. **[VERIFY] by testing or current documentation before relying on them:** whether `resource_group_name` is needed for the azurerm backend with Entra data-plane auth; the allowed values of `resource_provider_registrations`; the Terraform override-file backend swap; whether Storage Blob Data Contributor suffices to create containers; whether the identity lock also blocks changes to its federated credentials; and the exact role-assignment condition for the `standard` profile.
6. **CI plan-on-PR credentials.** The Environment deployment-branch restriction (Section 7) stops pull-request branches from using a deployment Environment, so PR plans cannot use the same one. Design a separate read-only plan identity and Environment when CI workflows are specified.
7. Dedicated management subscription for state: not required now; revisit as an ADR.

### Decided
- State topology: one account per subscription, **container per stack, blob per instance**.
- Config format: **YAML**, parsed with `yq` (mikefarah v4).
- GitHub Environment naming: `<subscription_key>-<env>`; Environments, their protection rules, and their secrets are created manually by the owner.
- Plan staleness limit: **60 minutes** default, overridable.
- New-instance guard replaces the earlier container+key collision check.
- Bootstrap split into `state-backend` and `deploy-identity`; local-only, run through `scripts/bootstrap.sh`.
- Operators hold Storage Blob Data Contributor at storage-account scope (not container scope).
- Naming: base `${organization}-${environment}-${region}` with three resource classes (Section 6); resource group suffixes `-tfstate` and `-identity`; `CanNotDelete` locks on the state account and the deployment identity (owner can release them).
- `naming.environment` is a property of each subscription's state backend; stacks take their own `environment` from instance tfvars.
- **azurerm 5.x** (pessimistic pin plus lock file); resource provider registration set explicitly.
- ZRS replication default.
- Operator object IDs may be committed.
- Target subscriptions are sandbox subscriptions where the operator has Owner; public endpoint with Entra auth first.
- The repository is public.
- Deployment identity is a user-assigned managed identity; default profile `minimal` (Contributor); the demo subscription uses `standard`; Owner is never granted.
- GitHub OIDC subject format: classic. Switch to immutable only if the smoke test shows a subject mismatch.
- Azure IDs are GitHub environment secrets.
- No Owner app registration for pipelines. Deferred to a possible future ADR, only if a client requires it.

---

## Session Kickoff Prompt (paste into a new Copilot CLI session)

```text
Read AGENTS.md at the repository root in full before doing anything. It is the binding engineering constitution for this repository. Treat every rule ID (STATE, AUTH, REPO) as non-negotiable. Do not apply, destroy, import, or modify state, identities, or network settings without my explicit approval (Section 8).

Context: I am building a gold-standard Azure AI Landing Zone reference repo as a single monorepo for one Entra tenant and about nine sandbox subscriptions. The repository is PUBLIC: never put secrets, state, plans, customer data, or Microsoft-confidential information in any file, commit message, issue, or PR (REPO-008). State topology: one state storage account per subscription, one container per stack, one blob per stack instance, derived by scripts/tf.sh from directory names. Auth is Entra ID only (az login locally, GitHub OIDC in CI), no keys, no secrets, no ClickOps. The provider is hashicorp/azurerm 5.x; set resource_provider_registrations explicitly. Names follow ${organization}-${environment}-${region} (for example msft-dev-eus2) with the three resource classes in AGENTS.md Section 6. Script and module behavior is specified in docs/tf-sh-spec.md, docs/bootstrap-state-backend-spec.md, and docs/deploy-identity-spec.md; read the relevant spec before touching a script or module. docs/build-order.md gives the order of work.

Today's goal: [state today's goal, e.g. "implement bootstrap/state-backend (module only, no Azure access)"].

Before writing code: (1) summarize the rules relevant to today's goal, (2) list assumptions and anything you need from me, (3) propose a short plan and wait for my approval. If any request I make conflicts with AGENTS.md, stop, cite the rule ID, and ask me how to proceed. Do not install tools on this device or push anything without my approval.
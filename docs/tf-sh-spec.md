# Spec: `scripts/tf.sh`

> Destination: `docs/tf-sh-spec.md`. This is a SPEC, not an implementation. Implement from it, then test against Section 13.
> Governed by `AGENTS.md` v0.7. Rule IDs (STATE, AUTH, REPO) refer to it. If this spec conflicts with `AGENTS.md`, stop and raise it.
> Status: v0.4 (consolidated). Config schema aligned with `docs/bootstrap-state-backend-spec.md`; CI contract aligned with `docs/deploy-identity-spec.md` (environment secrets); optional provider-registration check added. Remaining items marked **[VERIFY]** must be tested or read from current documentation.

## 1. Purpose

`tf.sh` is the **only sanctioned way** to run Terraform against a stack instance in this repo. It does three jobs:

1. **Derive** the remote backend (storage account, container, blob key) from directory names and config, so nobody hand-edits backend values (STATE-004, STATE-005).
2. **Guard** against the failure modes that matter: wrong subscription, silent fresh deployments, key-based auth, unsafe Terraform flags.
3. **Prepare** the backend: idempotently create the stack's container with Entra auth before `terraform init` (STATE-007).

It is a thin wrapper. It must not contain infrastructure logic, and it must not hide what it runs: every invocation prints the derived context and the exact Terraform command.

## 2. Usage

```text
scripts/tf.sh <command> <stack> <instance> [options] [-- <terraform args>]
```

| Command | Terraform equivalent | Mutates cloud or state? | Notes |
|---|---|---|---|
| `context` | none | No | Prints all derived values and runs all preflight checks. No Terraform, no Azure writes. |
| `init` | `terraform init` | Creates container if missing | Requires `--new` for the first init of an instance (Section 6). |
| `validate` | `terraform validate` | No | Runs `init -backend=false` semantics if needed; no backend access. |
| `plan` | `terraform plan -out=<planfile>` | No | Always writes a saved plan to the per-instance data dir. |
| `apply` | `terraform apply <planfile>` | Yes | Applies ONLY a saved plan produced by `plan`. Gated (Section 8). |
| `destroy` | `terraform destroy` | Yes | Gated. Local only. Not permitted in CI in v1. |
| `output` | `terraform output` | No | Passes through safe flags (`-json`, a name). |
| `state-list` | `terraform state list` | No | The only `state` subcommand supported. |

Options:

| Option | Applies to | Meaning |
|---|---|---|
| `--new` | `init`, `plan` | Declares this is a brand-new instance with no existing state blob (Section 6). |
| `--ci` | all | Force CI mode. Normally auto-detected via `GITHUB_ACTIONS=true`. |
| `--yes` | `apply` | CI only. Skips the typed confirmation. Rejected locally. |
| `--plan-max-age <minutes>` | `apply` | Overrides the plan staleness limit (default 60). See Section 8.4. |
| `--verbose` | all | Prints each preflight check result, not just failures. |

Arguments after `--` are passed to Terraform after passing the denylist in Section 9.

Not supported in v1 (use `terraform` directly, with human approval per `AGENTS.md` Section 8): `import`, `state mv`, `state rm`, `state push`, `force-unlock`, `taint`, `untaint`, `workspace`, `console`.

## 3. Inputs and derivation

### 3.1 Files

| File | Purpose |
|---|---|
| `stacks/<stack>/` | Root module code. Contains `backend.tf` with an EMPTY `backend "azurerm" {}`. |
| `stacks/<stack>/required-providers.txt` | Optional. One Azure resource provider namespace per line (for example `Microsoft.ContainerService`). See Section 5, check 10. |
| `stacks/<stack>/instances/<instance>/instance.yaml` | `subscription_key`, `description`, `owner`. |
| `stacks/<stack>/instances/<instance>/terraform.tfvars` | Instance inputs, including the stack's own `environment` value. |
| `config/subscriptions/<subscription_key>.yaml` | Subscription-level, non-secret configuration. Schema is owned by `docs/bootstrap-state-backend-spec.md` Section 2. |

`tf.sh` reads only these keys from the subscription config: `subscription_key`, `subscription_id`, `tenant_id`, `state.storage_account_name`, and `deploy_identity.client_id`. It ignores `naming`, `tags`, `bootstrap`, `github`, and `deploy_identity.privilege_profile`. Do not hand-type `state.storage_account_name`; it is generated with `scripts/bootstrap.sh name <key>`.

Relevant excerpt of the subscription config:

```yaml
subscription_key: sub-a            # must equal the filename without .yaml
subscription_id: 00000000-0000-0000-0000-000000000000
tenant_id: 00000000-0000-0000-0000-000000000000
state:
  storage_account_name: msftdeveus2tfstatea1b2     # a1b2 is an example hash
deploy_identity:
  client_id: 00000000-0000-0000-0000-000000000000  # identifier, not a credential
```

`instance.yaml` schema:

```yaml
subscription_key: sub-a
description: Dev AI Foundry for the platform team
owner: perezdaniel
```

### 3.2 Derived values

| Value | Derivation |
|---|---|
| Stack | The `<stack>` argument. Must match a directory in `stacks/`. |
| Instance | The `<instance>` argument. Must match a directory in `stacks/<stack>/instances/`. |
| Subscription config | `instance.yaml.subscription_key` -> `config/subscriptions/<key>.yaml` |
| Storage account | `state.storage_account_name` |
| Container | `<stack>` (verbatim) |
| Blob key | `<instance>.tfstate` |
| Data dir | `<repo-root>/.tf-data/<stack>/<instance>/` (gitignored); exported as `TF_DATA_DIR` |
| Plan file | `<data-dir>/plan.tfplan` (gitignored) |

### 3.3 Name validation (fail early)

- `<stack>` and `<instance>`: regex `^[a-z0-9]([a-z0-9-]{0,60}[a-z0-9])?$`, no consecutive hyphens (`--`). This satisfies Azure container naming (3 to 63 characters, lowercase letters, numbers, hyphens) once length is checked; enforce minimum length 3.
- Reserved names: a stack may not be named `bootstrap` (that container belongs to `bootstrap/state-backend`).
- Blob key `<instance>.tfstate` is derived; reject any `<instance>` containing `/`, `.`, or whitespace so state paths cannot be nested or ambiguous.

## 4. Environment and tooling requirements

Required on PATH, checked at startup with minimum versions printed on failure:

| Tool | Why |
|---|---|
| `bash` 4+ (or 3.2-safe; see Section 12) | Script runtime |
| `terraform` (version satisfying the stack's `required_version`) | Execution |
| `az` (Azure CLI) | Subscription check, container creation, local auth |
| `yq` (mikefarah, v4) | YAML parsing (decided: YAML config). Installing it on a corporate device must follow applicable internal software guidance; the script only checks that `yq` is present and prints its version. |
| `jq` | JSON handling |

## 5. Preflight checks (run in this order; first failure exits)

Every command runs 1 to 11. `context` stops after 11.

| # | Check | Failure |
|---|---|---|
| 1 | Required tools present | exit 10 |
| 2 | `<stack>` and `<instance>` names valid; directories exist | exit 11 |
| 3 | `instance.yaml` and subscription config parse; required keys present; `subscription_key` equals the config filename; `state.storage_account_name` is present and is 3 to 24 lowercase alphanumeric characters | exit 12 |
| 4 | **Forbidden credentials absent from the environment** (see below) | exit 13 |
| 5 | `terraform.tfvars` does not define `subscription_id` or `tenant_id` (these are injected by the wrapper, so values cannot diverge) | exit 14 |
| 6 | Stack's `backend.tf` contains an empty `azurerm` backend block (no hardcoded backend values) | exit 15 |
| 7 | Stack's `providers.tf` configures `azurerm` with `subscription_id = var.subscription_id`, sets `resource_provider_registrations` explicitly (the azurerm 5.x default is `none`, so it must not be left implicit), and declares `variable "subscription_id"` and `variable "tenant_id"` | exit 15 |
| 8 | **Subscription consistency (STATE-009):** active Azure context subscription ID and tenant ID equal the config values (Section 7) | exit 20 |
| 9 | Auth mode resolved and valid (local or OIDC) | exit 21 |
| 10 | If `stacks/<stack>/required-providers.txt` exists, every listed resource provider namespace is registered on the subscription (`az provider show`). `tf.sh` never registers providers; it prints the exact `az provider register --namespace <name>` command and exits. Registering is a human, approval-gated action. | exit 23 |
| 11 | Context banner printed (Section 10) | n/a |

### Forbidden credentials (AUTH-001)

Fail with exit 13 if ANY of these are set and non-empty:
`ARM_ACCESS_KEY`, `ARM_SAS_TOKEN`, `ARM_CLIENT_SECRET`, `AZURE_STORAGE_KEY`, `AZURE_STORAGE_SAS_TOKEN`, `AZURE_STORAGE_CONNECTION_STRING`, `AZURE_STORAGE_ACCOUNT_KEY`.
The error names the variable but never prints its value. The script itself never calls any `az ... keys list`, `--account-key`, or `--sas-token` operation.

## 6. The new-instance guard (prevents silent fresh deployments)

**Problem this solves:** if an instance's `subscription_key` is edited, or a name is mistyped, the derived state blob will not exist. Terraform would happily plan a **fresh deployment of everything** against empty state and duplicate real resources. Deriving names removes hand-editing errors but does not remove this one.

**Rule (STATE-012):** the wrapper checks for the existence of the state blob (`az storage blob exists --auth-mode login`) before `init` and `plan`.

| State blob exists? | `--new` passed? | Result |
|---|---|---|
| No | Yes | Proceed. Banner prints `NEW INSTANCE: no existing state. Plan should create all resources.` |
| No | No | **Fail (exit 30):** "State blob not found. If this is a new instance, re-run with `--new`. If not, you may be pointing at the wrong subscription or name." |
| Yes | Yes | **Fail (exit 31):** "State already exists for this instance. Do not pass `--new`." |
| Yes | No | Proceed. |

`--new` is needed on the first `init` and the first `plan` of an instance. After the first successful `apply`, the blob exists and `--new` is rejected.

Companion CI control (not in the script): `instance.yaml.subscription_key` is **immutable** once the instance has been applied. CI compares it against the base branch and fails the PR if it changed. Moving an instance between subscriptions is a state-migration operation requiring human approval and an ADR.

## 7. Authentication and subscription consistency

### Mode detection

| Condition | Mode |
|---|---|
| `GITHUB_ACTIONS=true` or `--ci` | CI (OIDC) |
| Otherwise | Local (Azure CLI) |

### Local mode (AUTH-002)

- Requires an active `az login` session. If none, exit 21 with "run `az login`".
- Reads `az account show --query "{id:id, tenantId:tenantId}"`.
- If the active subscription differs from the config, **do not silently switch**. Exit 20 and print the exact fix: `az account set --subscription <id>`.
- Exports `TF_VAR_subscription_id` and `TF_VAR_tenant_id` from config.
- Backend uses `use_azuread_auth=true`.

### CI mode (AUTH-003, AUTH-005)

- The workflow runs in GitHub Environment `<subscription_key>-<env>` and performs OIDC login (for example `azure/login`) BEFORE calling `tf.sh`, using that Environment's secrets `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, and `AZURE_SUBSCRIPTION_ID`. The workflow, not the script, owns the login. The workflow also exports `ARM_USE_OIDC=true`, `ARM_CLIENT_ID`, `ARM_TENANT_ID`, and `ARM_SUBSCRIPTION_ID` from those secrets.
- The script verifies that `az account show` matches the `ARM_*` values, **and** that the `ARM_*` values match the committed config (`subscription_id`, `tenant_id`, `deploy_identity.client_id`). Any mismatch fails exit 20.
- After verification, exports `TF_VAR_subscription_id` and `TF_VAR_tenant_id` from config.
- Backend uses `use_oidc=true` and `use_azuread_auth=true`.
- Fail (exit 21) if `ARM_CLIENT_SECRET` or any forbidden credential is present.

## 8. Command behavior

### 8.1 `context`
Run Section 5 checks, then print the banner and the full derived backend config. Safe for agents and humans to run any time. Does not require `terraform`.

### 8.2 `init`
1. Preflight (Section 5) and new-instance guard (Section 6).
2. **Ensure container:** `az storage container exists` then, if absent, `az storage container create --name <stack> --account-name <sa> --auth-mode login`. Never keys. Set container metadata `stack=<stack>`, `managed-by=tf.sh`. If it already exists, verify metadata `stack` equals `<stack>`; if present and different, fail exit 32. (The signed-in principal needs Storage Blob Data Contributor at account scope; whether that role suffices to create a container is **[VERIFY]**, see `docs/deploy-identity-spec.md` Section 7.)
3. **RBAC propagation retry:** if the call returns an authorization error, retry with backoff (e.g. 5 attempts, 10s, 20s, 40s...). After the last attempt, exit 22 with a message naming the required role (**Storage Blob Data Contributor**) and scope (the storage account).
4. Run:
   ```text
   terraform -chdir=stacks/<stack> init -input=false -reconfigure \
     -backend-config="storage_account_name=<sa>" \
     -backend-config="container_name=<stack>" \
     -backend-config="key=<instance>.tfstate" \
     -backend-config="subscription_id=<id>" \
     -backend-config="tenant_id=<tenant>" \
     -backend-config="use_azuread_auth=true"
   ```
   plus `use_oidc=true` and `client_id` in CI. `resource_group_name` is optional with Entra data-plane auth; **implementer must verify against the current AzureRM backend documentation** which arguments are required or deprecated for the pinned Terraform version, and update this section if they differ.
5. `-reconfigure` is always used so switching instances (which share one stack directory) never reuses a stale backend. `TF_DATA_DIR` keeps instance init state separate.

### 8.3 `plan`
1. Preflight and new-instance guard.
2. Confirm `init` has been run for this instance (data dir exists and backend config matches the derived values); otherwise exit 33 "run init first".
3. Run `terraform plan -input=false -out=<plan file> -var-file=<instance tfvars>`.
4. Print a one-line summary of add/change/destroy counts. If destroys > 0, print a prominent warning.
5. For `--new` runs: if the plan shows anything other than creates, fail exit 34 ("expected a fresh deployment against empty state").

### 8.4 `apply`
- Applies **only** `<data-dir>/plan.tfplan`. Never plans-and-applies in one step.
- Refuses if the plan file is missing, or older than the plan max age, or was created for a different subscription (store a small sidecar file with the context hash and compare).
- **Plan max age:** default **60 minutes**. Override per invocation with `--plan-max-age <minutes>` or per environment with `TF_SH_PLAN_MAX_AGE_MINUTES` (the flag wins). The effective value is printed in the banner. Values must be integers from 1 to 1440; anything else fails exit 12. In CI the default applies unless the workflow sets the variable explicitly.
- **Local:** requires an interactive TTY (`[ -t 0 ]`) and the user must type `<stack>/<instance>` to confirm. A non-interactive session (such as an unattended agent) fails with exit 40. This is defense in depth for `AGENTS.md` Section 8, not a guarantee.
- **CI:** requires `--yes`, `GITHUB_ACTIONS=true`, and a job running in a protected GitHub Environment. The workflow passes the GitHub Environment name as `TF_SH_ENVIRONMENT` (an Environment variable set by the workflow, never by a user). **Naming convention (decided): `<subscription_key>-<env>`**, for example `sub-a-dev`. The script verifies the value starts with `<subscription_key>-` for the instance's subscription and fails exit 40 otherwise. The control that actually gates an apply is the Environment's protection (required reviewers, deployment-branch restriction); `tf.sh` is a second check, not a substitute.

### 8.5 `destroy`
- Local only. In CI: exit 41.
- Requires an interactive TTY, then two confirmations: type `<stack>/<instance>`, then type the subscription ID.
- Never combined with `-auto-approve`.

### 8.6 `validate`, `output`, `state-list`
Read-only. `output` and `state-list` require a prior successful `init` and the same preflight checks. `output` warns when printing without `-json` if the stack declares sensitive outputs (Terraform redacts them; the warning reminds the user not to paste state).

## 9. Passthrough denylist

Arguments after `--` are rejected (exit 50) if they contain any of:

`-lock=false`, `-auto-approve`, `-target`, `-replace` (routine use; requires human approval), `-state`, `-state-out`, `-backend-config`, `-backend=false` (except as used internally by `validate`), `-var` or `-var-file` that sets `subscription_id` or `tenant_id`, `-migrate-state`, `-force-copy`, `-reconfigure`, `-chdir`.

Rationale: each either bypasses locking, changes which state is used, or defeats a guard. `-target` and `-replace` are legitimate in rare recovery cases; those are handled by running `terraform` directly with human approval, not through the wrapper.

## 10. Output contract

Every invocation prints a banner before doing anything else:

```text
tf.sh v<version>  mode=<local|ci>
stack=<stack>  instance=<instance>
subscription=<key> (<id>)  tenant=<tenant>
state: account=<sa>  container=<stack>  key=<instance>.tfstate
state blob: <exists|NEW INSTANCE>
plan-max-age: <minutes>   (apply only)
command: <exact terraform command with secrets omitted>
```

Rules:
- Never `set -x`. Never print tokens, keys, or environment dumps.
- Errors go to stderr with a stable error code (`E<exit-code>`) and one actionable sentence.
- On success, print the next suggested command (e.g. after `init`, suggest `plan`).
- `--verbose` adds PASS lines for each preflight check.

## 11. Exit codes

| Code | Meaning |
|---|---|
| 0 | Success |
| 10 | Missing or outdated tool |
| 11 | Invalid or missing stack/instance |
| 12 | Invalid config file, schema, or option value |
| 13 | Forbidden credential in environment |
| 14 | `subscription_id` or `tenant_id` defined in tfvars |
| 15 | Stack structure violation (backend or provider) |
| 20 | Subscription or tenant mismatch (STATE-009), including CI secrets that disagree with context or config |
| 21 | Authentication unavailable or invalid |
| 22 | Authorization failure after retries (missing role) |
| 23 | A resource provider listed in `required-providers.txt` is not registered |
| 30 | State not found and `--new` not passed |
| 31 | State exists and `--new` passed |
| 32 | Container belongs to a different stack |
| 33 | Not initialized for this instance |
| 34 | `--new` plan contains non-create actions |
| 40 | Apply gate failed |
| 41 | Destroy not permitted in this mode |
| 50 | Denied passthrough argument |
| 99 | Unexpected error |

## 12. Portability and implementation constraints

- Runs under **Git Bash on Windows, WSL2 Ubuntu, and GitHub-hosted Ubuntu runners**. Avoid GNU-only constructs that fail in Git Bash; test on all three.
- In Git Bash, set `MSYS_NO_PATHCONV=1` around `az` calls so MSYS does not rewrite arguments beginning with `/`.
- `set -Eeuo pipefail`, quoted expansions everywhere, `shellcheck` clean (CI-enforced), `shfmt` formatted.
- Single file, plus a `scripts/lib/` directory only if it exceeds roughly 400 lines. Prefer readable over clever; this repo is a teaching reference.
- Config is read with `yq`; do not parse YAML with `grep` or `sed`.
- Idempotent: running any command twice has the same effect as once.

## 13. Acceptance tests (implement with `bats`, mocking `az` and `terraform`)

1. `context` for a valid instance prints the correct account, container, and key, and makes no writes.
2. Stack named `bootstrap`, or an instance with `.` or `/`, fails exit 11.
3. Setting `ARM_ACCESS_KEY` (or any forbidden variable) fails exit 13 and does not echo the value.
4. `subscription_id` in an instance `terraform.tfvars` fails exit 14.
5. Hardcoded values in `backend.tf` fail exit 15; a `providers.tf` without an explicit `resource_provider_registrations` fails exit 15.
6. Active `az` subscription different from config fails exit 20 and does not run `az account set`.
7. State blob absent without `--new` fails exit 30; present with `--new` fails exit 31.
8. Copying an instance directory and renaming it produces a different blob key and the same container; `context` shows `NEW INSTANCE`.
9. Two instances of the same stack get different `TF_DATA_DIR` values, and `init` on one does not alter the other's backend config.
10. `init` creates a missing container with `--auth-mode login` and never passes `--account-key` or `--sas-token` (assert on mocked `az` calls).
11. Authorization failure triggers retry with backoff, then exit 22 naming the required role.
12. `apply` without a plan file, with a stale plan, or with a plan from a different context fails.
13. `apply` with non-interactive stdin locally fails exit 40; `destroy` in CI fails exit 41.
14. Each denylisted passthrough argument fails exit 50.
15. `--new` plan containing an update or destroy fails exit 34.
16. In CI mode, `ARM_*` values that differ from the signed-in context, or from the committed config, fail exit 20.
17. An unregistered provider listed in `required-providers.txt` fails exit 23, prints the register command, and never runs `az provider register`.
18. `TF_SH_ENVIRONMENT` not starting with `<subscription_key>-` fails the CI apply gate (exit 40).

## 14. Decisions and open items

### Decided
| Item | Decision |
|---|---|
| Config format | **YAML**, parsed with `yq` (mikefarah v4). |
| GitHub Environment naming | `<subscription_key>-<env>` (e.g. `sub-a-dev`). |
| Azure IDs in CI | GitHub environment secrets; the script cross-checks them against context and config. |
| Plan staleness limit | **60 minutes** default; overridable via `--plan-max-age` or `TF_SH_PLAN_MAX_AGE_MINUTES`. |
| New-instance guard | Approved (STATE-012). Replaced the earlier collision-check bullet in `AGENTS.md`. |
| Bootstrap boundary | Covered by `docs/bootstrap-state-backend-spec.md` and `docs/deploy-identity-spec.md`. |

### Still open
1. **[VERIFY]** AzureRM backend arguments for Entra auth (Section 8.2, step 4).
2. **[VERIFY]** Whether Storage Blob Data Contributor at account scope is enough for `az storage container create --auth-mode login`.
3. **Open design:** how pull-request plans obtain credentials (see `AGENTS.md` Section 11). Not specified here; this spec covers local use and the protected-branch apply path.
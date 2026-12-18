# Spec: `bootstrap/deploy-identity`

> Destination: `docs/deploy-identity-spec.md`. This is a SPEC, not an implementation.
> Governed by `AGENTS.md` v0.7 (rule IDs STATE, AUTH, REPO). Extends `docs/bootstrap-state-backend-spec.md` (module 2 of 2; that document owns the config schema) and feeds the CI contract in `docs/tf-sh-spec.md`.
> Status: v0.3 (consolidated). Decided: `minimal` default profile, demo subscription on `standard`, classic OIDC subject, GitHub environment secrets, manual GitHub setup, `-identity` suffix, delete lock on the identity, no Owner app registration. Items marked **[CONFIRM]** need a human decision; items marked **[VERIFY]** are provider, Azure, or GitHub behaviors the implementer must test or read from current documentation, because they could not be confirmed here.
> **Public repository:** nothing in this spec or the module may contain secrets. Identifiers only.

## 0. Prerequisites and ordering

| Requirement | Check |
|---|---|
| `bootstrap/state-backend` is in steady state (phase 3) for this subscription | `bootstrap.sh verify <key>` passed for `state-backend` |
| Required resource providers registered: `Microsoft.ManagedIdentity`, `Microsoft.Authorization`, `Microsoft.Resources`, `Microsoft.Storage` **[VERIFY list]** | Preflight (exit 67) |
| Operator holds rights to create role assignments and locks on the subscription (Owner or User Access Administrator; the sandbox operator has Owner) | Preflight |
| GitHub owner and repository names known | `github` block in config |

`deploy-identity` has no local-state phase. Its backend already exists, so its state goes straight to `bootstrap/deploy-identity.tfstate` (STATE-008 pattern, AUTH-004).

## 1. Purpose and scope

Creates, once per subscription, the single **deployment identity** that GitHub Actions uses for stacks in that subscription (AUTH-004), and the trust and permissions it needs:

1. A resource group and a **user-assigned managed identity**, protected by a delete lock.
2. **Federated identity credentials** that let one named GitHub Environment (and nothing else) exchange its OIDC token for this identity (AUTH-003, AUTH-005).
3. **RBAC** for the identity: deploy resources in the subscription, and read/write state (Section 7).

It does NOT: create GitHub Environments or their settings (Section 9), deploy workloads, or grant anything to human operators (that belongs to `state-backend`).

**Why a user-assigned managed identity:** it is an Azure resource, so creating it needs only Azure RBAC rights, not Microsoft Entra application-registration permissions, which may be restricted in the Microsoft tenant. Microsoft documents managed identities, alongside app registrations, as supported targets for GitHub OIDC sign-in with `azure/login`.

**Not built (deferred):** an app registration with Owner for pipelines. It would give a pipeline standing Owner on a subscription of a public repository, and it contradicts the least-privilege pattern this repo exists to teach. If a client ever requires an app registration, it would be a separate opt-in module (HashiCorp `azuread` provider), OIDC federation only (no client secret, AUTH-001), least privilege, with its own ADR and explicit approval (REPO-007). Never Owner by default.

## 2. Inputs

The canonical schema is in `docs/bootstrap-state-backend-spec.md` Section 2. This module uses these keys:

```yaml
naming: { organization: msft, environment: dev, region: eus2 }   # for computed names
github:
  owner: <github-owner>
  repository: <repo-name>
  subject_format: classic            # classic (decided) | immutable
  owner_id: ""                       # numeric; required only when immutable
  repository_id: ""                  # numeric; required only when immutable
  environments:                      # <env> parts; full names derive as <subscription_key>-<env>
    - dev
deploy_identity:
  privilege_profile: minimal         # minimal (default) | standard (opt-in; Section 7)
  client_id: ""                      # written back after apply (identifier)
  object_id: ""                      # written back after apply (principal ID)
```

The wrapper converts config to a gitignored JSON var file, like `state-backend`. Names are computed, never typed (Section 3).

## 3. Naming (classes from `AGENTS.md` Section 6)

| Class | Resource | Pattern | Example |
|---|---|---|---|
| Parent | Resource group | `<base>-identity` | `msft-dev-eus2-identity` |
| Supporting | User-assigned identity | `id-deploy-<base>` | `id-deploy-msft-dev-eus2` |
| Supporting | Federated credential | `gh-<subscription_key>-<env>` | `gh-sub-a-dev` |
| Supporting | Management lock on the identity | `lock-identity-nodelete` | `lock-identity-nodelete` |
| n/a | GitHub Environment | `<subscription_key>-<env>` | `sub-a-dev` |

The identity lives in its own resource group, separate from the state resource group, so the lifecycle and permissions of the two do not intertwine. The `-identity` and `-tfstate` suffixes are decided: two modules each need a resource group in the same subscription, so each group needs a distinguishing suffix.

## 4. Resources created

Argument names must be checked against the documentation for the pinned azurerm 5.x version **[VERIFY]**.

| Resource | Key settings | Notes |
|---|---|---|
| `azurerm_resource_group` | name, location, tags | |
| `azurerm_user_assigned_identity` | name, `resource_group_name`, location, tags | Exports `id`, `client_id`, `principal_id`, `tenant_id`. 5.x adds an optional `isolation_scope` (only value `Regional`); leave unset. |
| `azurerm_federated_identity_credential` (`for_each` over environments) | `name`, `user_assigned_identity_id`, `audience = ["api://AzureADTokenExchange"]`, `issuer = "https://token.actions.githubusercontent.com"`, `subject` (Section 6) | Do not use the deprecated `parent_id`/`resource_group_name` arguments from 4.x. |
| `azurerm_role_assignment` (`for_each`) | Roles and scopes per Section 7 | Set `principal_type` (for example `ServicePrincipal`) so a just-created identity does not fail on Entra replication lag **[VERIFY]**. |
| `azurerm_management_lock` | `lock_level = "CanNotDelete"`, scope = the user-assigned identity, name `lock-identity-nodelete` | Protects the identity from accidental deletion. Recreating it would change `client_id` and break every GitHub secret. |

**Lock behavior to verify [VERIFY]:** Azure locks are inherited by child resources, and federated credentials are children of the identity. If so, the lock also blocks deleting or changing a credential, so removing a GitHub Environment from config requires releasing the lock first. Adding a credential should be unaffected. Confirm both with a real apply. The lock should depend on the credentials so first creation orders correctly. The owner releases the lock through the portal or CLI (Owner role); the agent never removes a lock (`AGENTS.md` Section 8).

Provider block: `subscription_id` from input (AUTH-006), `storage_use_azuread = true`, and `resource_provider_registrations` set explicitly (never rely on the 5.x default of `none`). The state account is read with a data source (`azurerm_storage_account`) by computed name; the module never manages it.

## 5. State

Container `bootstrap`, key `deploy-identity.tfstate`, in the subscription's state account. Backend values come from `-backend-config` via `bootstrap.sh`, as with `state-backend` (STATE-005). The state contains identifiers only, but treat it like any state file: never commit it or paste it into issues (public repo).

## 6. GitHub OIDC trust

Three values define each credential: issuer, audience, subject.

| Field | Value |
|---|---|
| Issuer | `https://token.actions.githubusercontent.com` |
| Audience | `api://AzureADTokenExchange` (GitHub's recommended value) |
| Subject (classic format) | `repo:<owner>/<repository>:environment:<subscription_key>-<env>` |

Rules:
- **Environment subjects only (AUTH-005).** No branch, tag, or pull-request subjects in v1. Microsoft documents that wildcards are not supported in federated credential properties, so each environment gets an exact credential.
- **Exact match.** Every value must match what the workflow presents. A mismatch fails login, so test it (Section 12).
- **Subject format (decided: classic).** The credential subject is `repo:<owner>/<repository>:environment:<subscription_key>-<env>`. GitHub documents a newer immutable `sub` format (owner and repository IDs included) for repositories created or renamed after July 15, 2026. It was not confirmed which format this repository presents. The OIDC smoke test (Section 12) is the check: if login fails with a subject mismatch, the failure shows the subject GitHub presented. At that point, switch `subject_format` to `immutable`, supply `owner_id` and `repository_id`, and take the exact string from GitHub's current OIDC reference. Never guess it.
- The module must refuse (exit 69) if `subject_format = immutable` and `owner_id` or `repository_id` is empty, and must never guess either value.
- **The subject does not include the branch.** Any workflow in this repository that targets the Environment can request the token. The real access control is the GitHub Environment's protection settings (Section 9), not the credential alone.

Credential limits: Azure documents a maximum number of federated credentials per managed identity. Check the current limit **[VERIFY]**; one credential per environment per subscription is far below any expected cap.

## 7. RBAC for the deployment identity

| Role | Scope | Purpose | Profile |
|---|---|---|---|
| Contributor | Subscription | Deploy resources in stacks | minimal, standard |
| Storage Blob Data Contributor | State storage account | Read/write state blobs; create stack containers | minimal, standard |
| Role Based Access Control Administrator, **with a role-assignment condition** | Subscription | Let stacks create role assignments (for example granting an AI service access to storage) without being able to hand out privileged roles | **standard only (opt-in)** |

Notes:
- **Default is `minimal` (decided).** Moving a subscription to `standard` is a config change that needs an ADR and approval, with a note explaining which stack required it.
- **Demo subscription (decided):** the subscription used for client demonstrations runs the `standard` profile so a pipeline can apply stacks that create role assignments. Record the choice in `docs/adr/` (short ADR: which subscription, why, and the condition used). All other subscriptions stay `minimal`. The demo subscription's key is not chosen yet **[CONFIRM]**; it is not needed to start building.
- **Owner is never granted to the deployment identity.**
- The `standard` condition must prevent assigning Owner, User Access Administrator, and Role Based Access Control Administrator. Author it using Azure's documented role-assignment condition syntax and test it with an allowed and a denied assignment **[VERIFY]**; do not copy an expression from memory. Check that the pinned provider exposes `condition` and `condition_version` on `azurerm_role_assignment`.
- **Consequence of `minimal`:** Contributor cannot create role assignments, so a stack that creates them will fail with an authorization error when applied from CI. Apply those stacks locally as an operator with Owner, or opt in to `standard`. Each such stack's README must say which it requires.
- The Storage Blob Data Contributor role is assigned at **account scope**, not container scope, because `tf.sh init` creates new containers and a container-scoped assignment cannot cover a container that does not exist yet. Whether that built-in role is sufficient to create a container with `az storage container create --auth-mode login` is **[VERIFY]**: Microsoft documentation describes the role as able to read, write, and delete containers and blobs, while a Microsoft Q&A answer states the opposite for container creation. Test it. If it fails, prefer a narrowly scoped custom role limited to container write over Storage Account Contributor, which also grants key listing.
- Within one subscription, **containers are an organizational boundary, not a security boundary** (one identity, account-scope data role). Stricter isolation would need per-stack identities, deferred by decision.
- Role assignments can take minutes to take effect; tests and wrappers retry with backoff rather than failing on first attempt.

### Who can do what

| Principal | Subscription resources | State data | Create stack containers | Create role assignments |
|---|---|---|---|---|
| Human operator (local) | Owner (sandbox) | Blob Data Contributor, account scope | Yes | Yes (Owner) |
| Deployment identity (CI) | Contributor | Blob Data Contributor, account scope | Yes | **No** under `minimal`; constrained only under `standard` |

## 8. Outputs and write-back

Module outputs (none sensitive): `identity_id`, `client_id`, `principal_id`, `tenant_id`, `resource_group_name`, `environment_names`. The wrapper does not edit config; it prints the values to confirm in `config/subscriptions/<key>.yaml` (`deploy_identity.client_id`, `deploy_identity.object_id`). A human (or the agent with approval) commits them.

## 9. GitHub Environment contract (the other half of the trust)

Terraform creates the Azure side. **The GitHub side is created manually by the owner (decided).** No GitHub Terraform provider is used (it is not HashiCorp-registered), so there is no `bootstrap/github-environments` module and no ADR for one. `bootstrap.sh github-vars <key>` prints exactly what to enter for each Environment `<subscription_key>-<env>`:

| Item | Type | Value |
|---|---|---|
| `AZURE_CLIENT_ID` | Environment **secret** | identity `client_id` |
| `AZURE_TENANT_ID` | Environment **secret** | `tenant_id` |
| `AZURE_SUBSCRIPTION_ID` | Environment **secret** | `subscription_id` |
| `TF_SH_ENVIRONMENT` | Environment variable | `<subscription_key>-<env>` (verified by `tf.sh`) |

**Decided: environment secrets, not variables and not repository secrets.** They are masked in logs and keep tenant, subscription, and client IDs out of workflow files. They are identifiers rather than credentials, so this does not conflict with AUTH-003. `tf.sh` CI mode reads them from the environment and cross-checks them against the signed-in context and the committed config (see `docs/tf-sh-spec.md` Section 7).

Required Environment protection, because the subject is only the environment name:
- Required reviewers for any Environment that can modify resources.
- Deployment branches restricted to the protected branch.
- No Environment secrets or deployment credentials reachable from pull requests from forks; deployment workflows trigger only from the protected branch or `workflow_dispatch`.
- Pin third-party actions (including `azure/login`) to a full commit SHA, since this is a public repo and the workflow runs with cloud access.

## 10. `scripts/bootstrap.sh` extensions

`--module deploy-identity` is allowed. Commands behave as in the state-backend spec, with these differences:

| Command | Behavior for `deploy-identity` |
|---|---|
| `name` | Also prints the identity RG, identity, credential, lock, and Environment names. |
| `context` | Adds: `state-backend` is in steady state; `github` block complete; subject format valid. |
| `init` / `plan` / `apply` | Always the remote backend (no local phase). `plan` on a first run is creates only. `apply` keeps the interactive typed confirmation. |
| `verify` | Identity exists; its `CanNotDelete` lock exists; one credential per configured environment with the expected issuer, audience, and subject; the expected role assignments for the configured profile exist; a fresh plan shows no changes. |
| `github-vars` | Prints the Section 9 table for each environment. Read-only. |

Additional preflight failures: exit 68 if `state-backend` is not in steady state; exit 69 if the `github` config is incomplete or `subject_format = immutable` without both IDs. The forbidden-credential check, subscription-match check, and operator check from the state-backend spec apply unchanged. `bootstrap.sh` never calls `az ad` or Microsoft Graph operations (none are needed), never runs `az provider register`, and never removes a lock.

## 11. Teardown and recovery

- Destroying this module removes CI's ability to deploy to the subscription but does not touch state. It requires explicit human approval (`AGENTS.md` Section 8 covers identity and role-assignment changes).
- The identity lock must be released by the owner before destroying the identity or removing a federated credential. The wrapper never releases a lock. Re-create the lock after the change by re-applying.
- If a credential or role assignment is lost, re-apply. If the identity is deleted and recreated, `client_id` changes: update the GitHub secrets and committed config.

## 12. End-to-end proof: OIDC smoke test

Before any stack deploys through CI, prove the chain works. Add `.github/workflows/oidc-smoke.yml` (specified, not written here):
- Trigger: `workflow_dispatch` only; no `pull_request` trigger.
- Job runs in Environment `<subscription_key>-<env>`; permissions `id-token: write` and `contents: read`.
- Steps: sign in with `azure/login` using the Environment's client, tenant, and subscription secrets; run `az account show`; list containers in the state account with `--auth-mode login`.
- Success criteria: the account shown matches the target subscription; container listing succeeds; no secret appears in logs.
- Negative check (run once by the human): running the same job from an Environment with no credential fails login.
- If login fails with a subject mismatch, see Section 6 (switch to the immutable format).

## 13. Exit codes

Same ranges as the state-backend spec, plus:

| Code | Meaning |
|---|---|
| 68 | `state-backend` is not in steady state for this subscription |
| 69 | `github` config incomplete, or immutable subject selected without owner and repository IDs |

## 14. Acceptance tests

Unit tests (`bats`, mocked `az` and `terraform`):
1. Computed names for `sub-a`/`dev` match Section 3; environment names are `<subscription_key>-<env>`.
2. `subject_format = classic` builds the exact classic subject; `immutable` without both IDs fails exit 69 and never guesses.
3. Missing `state-backend` steady state fails exit 68.
4. No mocked `az` call uses `az ad`, key listing, `--account-key`, or `--sas-token`.
5. `github-vars` prints one block per environment, marks the three IDs as secrets, and never prints a token.

Integration tests (sandbox subscription, run by the human):
6. First plan is creates only; apply succeeds; a second plan shows no changes.
7. `verify` passes.
8. The OIDC smoke test (Section 12) passes in the matching Environment and fails in a non-matching one.
9. Using the deployment identity, `az storage container create --auth-mode login` succeeds on the state account **[VERIFY, Section 7]**.
10. Under the `standard` profile, the constrained role-assignment condition allows an allowed role and denies Owner **[VERIFY]**.
11. After apply, the lock exists and a delete of the identity is refused.
12. Removing an Environment from config and re-applying fails while the lock is present and succeeds after the owner releases it **[VERIFY]**. Adding an Environment succeeds with the lock in place.
13. Under `minimal`, a role assignment attempted with the deployment identity is denied.

Static checks: `terraform fmt`, `validate`, `tflint`, a security scanner, `shellcheck`, `shfmt`, secret scanning.

## 15. Decisions and open items

### Decided
| Item | Decision |
|---|---|
| Identity type | User-assigned managed identity (not an app registration) |
| Scope | One deployment identity per subscription |
| Default profile | `minimal` (Contributor plus state-account data role); demo subscription uses `standard`; Owner never granted |
| OIDC | GitHub federation, no secrets; Environment-scoped credentials named `<subscription_key>-<env>`; classic subject format |
| GitHub setup | Manual, by the owner; Azure IDs as environment secrets; no GitHub provider |
| Naming | `-identity` resource group suffix; `lock-identity-nodelete` on the identity (owner can release) |
| Other | Bootstrap local-only; azurerm 5.x; public repo |

### Open
1. **[CONFIRM]** Which subscription key is the demo subscription (for the `standard` ADR).
2. **[VERIFY]** Items marked in Sections 4, 6, and 7, including lock inheritance on federated credentials, container creation with the data role, and the exact role-assignment condition.
3. **Design not yet specified:** how pull-request plans obtain credentials (see `AGENTS.md` Section 11).

### Deferred
- App registration with Owner for a pipeline (Section 1).
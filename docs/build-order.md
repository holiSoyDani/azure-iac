# Build order: from specs to a working Terraform platform

> Destination: `docs/build-order.md`. Companion to `AGENTS.md` and the specs in `docs/`.
> One step at a time. Do not start a step until the previous step's exit criteria are met.
> Legend: **[YOU]** a human action (the agent never does these). **[AGENT]** a Copilot CLI session. **[VERIFY]** a behavior that must be tested or read from current docs, never assumed.

## Step 0: Repository preparation [YOU]

- [ ] Place the docs: `AGENTS.md` (root), `.github/copilot-instructions.md`, and in `docs/`: `bootstrap-state-backend-spec.md`, `deploy-identity-spec.md`, `tf-sh-spec.md`.
- [ ] Apply the patch notes in order (`spec-patch-v0.6.md`, `spec-decisions-patch.md`, `spec-decisions-patch-2.md`), then delete them.
- [ ] Run the consistency check at the end of `spec-decisions-patch.md` (search each stale string).
- [ ] `.gitignore` includes: `.terraform/`, `.tf-data/`, `*.tfstate`, `*.tfstate.*`, `*.tfplan`, `crash.log`, `*.auto.tfvars` with secrets, `backend_override.tf`, and the real `config/subscriptions/*.yaml` if you adopt the example-file hardening.
- [ ] GitHub settings (public repo): secret scanning and push protection enabled; branch protection on the default branch.
- [ ] Search git history for any tenant, subscription, or object IDs already pushed, and decide whether real config stays committed (`bootstrap-state-backend-spec.md` Section 16).
- [ ] Confirm the repository's placement and ownership complies with applicable internal open-source guidance.

**Exit:** repo contains the docs, ignore rules, and protection settings; no sensitive values in history that you are not comfortable having public.

## Step 1: Tooling check on your machine [YOU]

Needed: `az`, `terraform`, `yq` (mikefarah v4), `jq`, `shellcheck`, `shfmt`, `bats`, `tflint`, and a security scanner (Trivy or Checkov). Check which are present. Install only what internal software guidance permits on your Microsoft-issued device; the agent must not install anything.

- [ ] Run each tool's version command and note the results.
- [ ] Decide the Terraform version you will pin and record it in an ADR.
- [ ] Confirm all of this works in Git Bash and in WSL2 Ubuntu (both are targets).

**Exit:** a list of what is installed and what is missing; Terraform version chosen.

## Step 2: Research spike [AGENT, read-only]

Resolve every item below from current official documentation or a local read-only test. Report each answer with its source. No Azure access is needed for most of these.

| # | Question | Needed by |
|---|---|---|
| 1 | Allowed values of `resource_provider_registrations` in the pinned azurerm 5.x | Module |
| 2 | Container resource argument form in 5.x (account ID or account name) | Module |
| 3 | Is `resource_group_name` required for the `azurerm` backend with Entra auth? | `bootstrap.sh` |
| 4 | Can a Terraform override file replace the `backend` block to select a local backend? | `bootstrap.sh` phase 1 |
| 5 | Required resource providers for state-backend and for deploy-identity | Preflight |
| 6 | Does the provider support `condition` and `condition_version` on role assignments? | deploy-identity |

Items that need a sandbox subscription (run later, by you): container creation with Storage Blob Data Contributor, lock inheritance on federated credentials, the restore-policy issue.

**Exit:** a short findings document; the specs' [VERIFY] markers updated.

## Step 3: `bootstrap/state-backend` module [AGENT, no Azure access]

Prompt: `copilot-prompt-01-state-backend-module.md`. Scope: Terraform code, example config, validation, and native tests. No plan, no apply.

**Exit:** `terraform fmt -check` and `terraform validate` pass; mocked plan tests pass (if supported); lock file generated for Windows and Linux; you have reviewed the diff.

## Step 4: `scripts/bootstrap.sh`, read-only commands [AGENT]

Scope: `name`, `whoami`, `context`, preflight checks, phase detection, and `bats` tests with mocked `az` and `terraform`. No mutating commands yet. The name computed by the script must equal the name the module's hash logic produces; add a test that compares them.

**Exit:** unit tests green; `shellcheck` and `shfmt` clean; works in Git Bash and WSL2.

## Step 5: `scripts/bootstrap.sh`, mutating commands [AGENT, then YOU run]

Scope: `init`, `plan`, `apply`, `migrate`, `verify` with the interactive gates and the migration procedure.

**Exit:** unit tests green; mutating commands refuse to run non-interactively.

## Step 6: First real deployment on ONE sandbox subscription [YOU]

Start with one subscription only, not nine.

- [ ] Create `config/subscriptions/<key>.yaml` for that subscription (use `bootstrap.sh name` and `whoami`).
- [ ] `az login`; confirm required resource providers are registered (register manually if the preflight asks).
- [ ] `bootstrap.sh context`, `init`, `plan` (review: creates only), `apply`.
- [ ] `bootstrap.sh migrate`, then `verify`. Delete local state only after `verify` passes.
- [ ] Run a second `plan` against remote state: no changes.

**Exit:** state account exists with its lock, `bootstrap/state-backend.tfstate` is remote, and a fresh plan shows no changes. **This is your priority-one milestone.**

## Step 7: Repeat for the remaining subscriptions [YOU]

One at a time. Same steps; only the config file changes.

**Exit:** every onboarded subscription has a verified state account.

## Step 8: `bootstrap/deploy-identity` [AGENT, then YOU run]

Build to `docs/deploy-identity-spec.md`. Then, per subscription: apply, migrate is not needed (backend exists), `verify`, then create the GitHub Environments and their three environment secrets by hand (`bootstrap.sh github-vars` prints the values). Record the demo-subscription `standard` ADR.

**Exit:** identity, credentials, and locks verified; `verify` passes.

## Step 9: OIDC smoke test [YOU]

Run the `workflow_dispatch` workflow from the deploy-identity spec in one Environment. If login fails with a subject mismatch, switch `subject_format` per the spec.

**Exit:** sign-in succeeds, container listing succeeds, no secrets in logs, and a non-matching Environment fails.

## Step 10: `scripts/tf.sh` and the first stack [AGENT, then YOU run]

Build to `docs/tf-sh-spec.md`, then a first small stack (suggest a minimal resource-group-only stack to prove the new-instance guard and per-instance state), then the AI landing zone.

**Exit:** a new instance created by copying a directory produces its own container/blob state; the guard behaves as specified; a CI plan runs through the Environment.
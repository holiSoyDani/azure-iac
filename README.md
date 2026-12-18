# ☁️ Azure AI Landing Zones: Terraform Playground for Solution Engineers

A central, public repository of Terraform IaC modules where Solution Engineers experiment, break things, and learn how Azure deployments really behave, so we can help clients who operate in strictly regulated industries do it right the first time.

## 🎯 The Problem

Your client says "we want an AI landing zone." Then the hard questions start:

- Why did that deployment take 40 minutes and then fail on a quota error?
- What happens to Terraform state when three teams deploy into the same subscription?
- How do you deploy the same stack into nine subscriptions without copy-pasting a mess?
- How do you authenticate a pipeline without a single stored secret?
- What does "auditable and repeatable" actually look like in code?

**Traditional approach**: Click through the portal, write it down in a wiki, and hope nobody drifts.

**This repository**: Build it in code, break it on purpose in a sandbox, and learn the bottlenecks *before* the client hits them.

## ✨ What This Does

This repo is a hands-on lab and a reference architecture in one. It gives Solution Engineers a safe place to try deployment patterns, measure what hurts, and try the custom configurations our clients keep asking about. Everything runs through the same guardrails: one state file per deployment, Microsoft Entra authentication everywhere, and zero stored keys.

Think of it as a flight simulator for enterprise Azure infrastructure. The stakes are sandbox-sized, but the habits are production-grade.

### 🚀 Key Capabilities

**🧱 Modular by Design**
- Reusable child modules, written once
- Independently deployable stacks (AI Foundry, AKS, APIM, and more)
- Add a stack without touching any other stack

**🗄️ Isolated State, Every Time**
- One state storage account per subscription
- One container per stack, one blob per deployment instance
- Copy an instance folder and get a brand-new, isolated state automatically

**🔐 Keyless Authentication**
- Local: `az login` with Microsoft Entra ID
- CI/CD: GitHub OIDC workload identity federation
- No storage keys, no SAS tokens, no client secrets. Ever.

**🛡️ Guardrails That Actually Guard**
- Wrapper scripts refuse to run against the wrong subscription
- A "new instance" guard stops silent duplicate deployments
- Delete locks on state storage and the deployment identity

**🧪 Built for Experiments**
- Sandbox subscriptions where you have Owner rights and room to learn
- Repeatable bootstrap, so a new subscription is minutes of setup, not days
- Public by design, so the whole team can learn from it

## 🏗️ Architecture

The mental model is three layers. Everything else follows from it.

```
┌───────────────────────────────────────────────────────────┐
│  modules/     reusable child modules                      │
│               (no backend, no provider config)            │
└───────────────────────────────────────────────────────────┘
                              │ consumed by
                              ▼
┌───────────────────────────────────────────────────────────┐
│  stacks/      independently deployable roots              │
│               (written once: ai-foundry, aks, apim)       │
└───────────────────────────────────────────────────────────┘
                              │ deployed as
                              ▼
┌───────────────────────────────────────────────────────────┐
│  instances/   one folder = one deployment                 │
│               (copy a folder = fresh, isolated state)     │
└───────────────────────────────────────────────────────────┘
                              │ targets
         ┌────────────────────┼────────────────────┐
         ▼                    ▼                    ▼
┌─────────────────┐  ┌─────────────────┐  ┌─────────────────┐
│ Subscription A  │  │ Subscription B  │  │ Sub C ... N     │
│                 │  │                 │  │                 │
│ State account   │  │ State account   │  │ State account   │
│ ├ bootstrap/    │  │ ├ bootstrap/    │  │ ├ bootstrap/    │
│ ├ ai-foundry/   │  │ ├ ai-foundry/   │  │ ├ ai-foundry/   │
│ └ aks/          │  │ └ aks/          │  │ └ aks/          │
└─────────────────┘  └─────────────────┘  └─────────────────┘
```

One module can serve many stacks. One stack can serve many instances. Every deployed instance has independent state.

### 🗂️ How State Is Organized

```
Storage account (one per subscription)
├── 📦 bootstrap/      → state-backend.tfstate
│                        deploy-identity.tfstate
├── 📦 ai-foundry/     → dev.tfstate
│                        demo-01.tfstate
└── 📦 aks/            → dev.tfstate
```

Each subscription's state lives in that subscription, so an incident in one doesn't touch the other eight.

## 🚦 Quick Start

> 🚧 **Heads up:** the wrapper scripts are being built to the specs in [`docs/`](docs/). The flow below is the intended experience. See [`docs/build-order.md`](docs/build-order.md) for what is ready today.

### Prerequisites

- An Azure sandbox subscription where you hold **Owner**
- Azure CLI, Terraform, `yq` (mikefarah v4), and `jq`
- Git Bash on Windows, WSL2 Ubuntu, or Linux/macOS
- Resource providers registered on the subscription (the scripts tell you the exact command if one is missing)

> 💡 On a corporate device, follow your organization's software guidance before installing tools.

### 🔷 Step 1: Bootstrap a Subscription (Once Per Subscription)

Bootstrap creates the storage account that holds all Terraform state, with no portal clicking.

```bash
# 1. Sign in as yourself
az login

# 2. Copy the example config and fill in your values
cp config/subscriptions/sub-a.example.yaml config/subscriptions/<your-key>.yaml

# 3. Let the script compute names (never hand-type them)
scripts/bootstrap.sh name <your-key>
scripts/bootstrap.sh whoami

# 4. Preview, review, and create the state backend
scripts/bootstrap.sh context <your-key>
scripts/bootstrap.sh init <your-key>
scripts/bootstrap.sh plan <your-key>     # review: creates only
scripts/bootstrap.sh apply <your-key>

# 5. Move bootstrap state into the new storage account
scripts/bootstrap.sh migrate <your-key>
scripts/bootstrap.sh verify <your-key>
```

Then run the same flow for the `deploy-identity` module to create the keyless identity your pipelines will use.

### 🔶 Step 2: Deploy a Stack

```bash
# Create a brand-new deployment instance
scripts/tf.sh init  <stack> <instance> --new
scripts/tf.sh plan  <stack> <instance> --new   # must show creates only
scripts/tf.sh apply <stack> <instance>
```

### 🔁 Step 3: Need Another Copy? Copy a Folder

```bash
cp -r stacks/ai-foundry/instances/dev stacks/ai-foundry/instances/demo-01
# edit instance.yaml (target subscription) and terraform.tfvars (inputs)
scripts/tf.sh init <stack> demo-01 --new
```

The new folder name becomes the new state blob. No backend editing, no collisions.

## 📁 Repository Structure

```
.
├── AGENTS.md                  # Engineering rules for humans and AI agents
├── .github/
│   ├── copilot-instructions.md
│   └── workflows/             # CI/CD (OIDC, protected environments)
│
├── config/
│   └── subscriptions/         # One YAML per subscription (names, IDs, identity)
│
├── bootstrap/
│   ├── state-backend/         # Creates each subscription's state storage account
│   └── deploy-identity/       # Creates the keyless GitHub deployment identity
│
├── modules/                   # Reusable child modules (no backend, no provider config)
│
├── stacks/
│   └── <stack-name>/          # Independently deployable root module
│       └── instances/
│           └── <instance>/    # Copy this folder to deploy again
│
├── scripts/
│   ├── bootstrap.sh           # The only way to run bootstrap modules
│   └── tf.sh                  # The only way to run stacks
│
└── docs/
    ├── build-order.md         # What to build, in what order
    ├── bootstrap-state-backend-spec.md
    ├── deploy-identity-spec.md
    ├── tf-sh-spec.md
    └── adr/                   # Architecture decision records
```

## 🧭 Design Rules (The Non-Negotiables)

The full rulebook is in [`AGENTS.md`](AGENTS.md). Here are the greatest hits:

| Rule | Why it matters |
|------|----------------|
| 🗄️ State lives in the same subscription as the resources it manages | Blast radius stays small |
| 🔑 Entra ID only: no keys, SAS tokens, or client secrets | Nothing to leak, nothing to rotate |
| 🧾 No ClickOps: every Azure resource is created by code | Auditable and repeatable |
| 🔒 Delete locks on state storage and the deployment identity | Accidents become speed bumps |
| 🚫 `terraform_remote_state` needs an architecture decision record | Keeps stacks from reading each other's state |
| ✋ Applies and destroys always need a human | Agents propose; people approve |

## 🏷️ Naming

Everything derives from one convention:

```
${organization}-${environment}-${region}     →     msft-dev-eus2
```

| Resource type | Pattern | Example |
|---------------|---------|---------|
| Parent resources (resource groups, clusters) | `<base>-<workload>` | `msft-dev-eus2-tfstate` |
| Supporting resources (identities, locks) | `<type>-<workload>-<base>` | `id-deploy-msft-dev-eus2` |
| State containers and blobs | Derived by tooling | `ai-foundry` / `dev.tfstate` |

Storage account names are computed by `scripts/bootstrap.sh name`, never typed by hand.

## 🔐 Identity and CI/CD

### 🪪 One Deployment Identity per Subscription

Each subscription gets one user-assigned managed identity, trusted by GitHub through OIDC federation.

- **Default privileges are minimal:** Contributor on the subscription, plus data access to its own state account
- **Never Owner.** Stacks that must create role assignments run on a subscription that has been explicitly opted in, with an architecture decision record
- **Environment-scoped trust:** each GitHub Environment (`<subscription>-<env>`) gets its own federated credential

### 🧑‍⚖️ Environments Are the Real Gate

The credential identifies the GitHub Environment, so the Environment's protection rules do the heavy lifting:

- Required reviewers on anything that can change resources
- Deployments restricted to the protected branch
- Third-party actions pinned to a full commit SHA
- No deployment credentials on pull requests from forks

## 🔬 What We're Here to Learn

This repo exists to surface the things that don't show up in documentation:

- ⏱️ **Bottlenecks:** where do deployments slow down, and why?
- 📏 **Quotas and regional limits:** what breaks first, and how do you plan around it?
- 🧩 **Custom configurations:** the odd requirements real clients bring
- 🚧 **Deployment patterns:** what scales across nine subscriptions, and what doesn't
- 🪤 **Gotchas:** provider behavior changes, RBAC propagation delays, lock side effects

Found something surprising? Write it up in `docs/` so the next person doesn't repeat it.

## 🏛️ Toward Regulated Industries

The long-term goal is production-grade modules that meet the requirements of clients in strictly regulated industries. The habits that get us there are already built in:

- 🔍 **Everything is code and reviewed**, giving a clear audit trail
- 🔑 **No standing secrets** to manage or rotate
- 🧱 **Least privilege by default**, with exceptions documented in ADRs
- 🛑 **Protected state** with versioning, soft delete, and delete locks
- 🧭 **Network isolation is a planned hardening step** (state storage starts with a public endpoint, Entra-authenticated, in sandbox subscriptions)

> ⚠️ **Not production-ready yet.** This repository is an experimental, sandbox-first project and makes no compliance claims today. Production-grade, compliance-aligned modules are the destination, not the starting point.

## 🗺️ Roadmap

- [ ] Bootstrap `state-backend` module and `bootstrap.sh`
- [ ] Migrate state into each subscription's storage account
- [ ] Bootstrap `deploy-identity` module and OIDC smoke test
- [ ] `tf.sh` wrapper with the new-instance guard
- [ ] First stack: minimal resource-group stack to prove isolated state
- [ ] AI landing zone stack (AI Foundry and supporting services)
- [ ] Additional stacks: AKS, APIM, networking, monitoring
- [ ] Read-only plan identity for pull-request plans
- [ ] Private networking option for state storage
- [ ] Hardened, compliance-aligned module variants for regulated clients

## 🤝 Contributing

Contributions are welcome, especially from fellow Solution Engineers with client scars to share.

### How to Contribute

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/amazing-stack`)
3. Follow [`AGENTS.md`](AGENTS.md) and the relevant spec in `docs/`
4. Run `terraform fmt`, `terraform validate`, and the linters
5. Open a pull request with a plan summary and any new ADR

### ⚠️ This Repo Is Public

Treat every file, commit message, issue, and pull request as public.

- Never commit secrets, state files, plan files, or real tool output
- Never include customer data or confidential information
- Use `*.example.yaml` placeholders, never real identifiers

### Areas We'd Love Help With

- New stacks (AKS, APIM, networking, monitoring, AI Foundry variants)
- Notes on bottlenecks, quota behavior, and regional differences
- Policy and governance patterns for regulated industries
- Test coverage for the wrapper scripts
- Documentation that makes onboarding faster

## 🙏 Acknowledgments

This project builds on excellent open-source and platform work:

- [Terraform](https://www.terraform.io/) for infrastructure as code
- The [AzureRM provider](https://registry.terraform.io/providers/hashicorp/azurerm/latest) for Azure resource management
- [GitHub Actions](https://docs.github.com/actions) and OIDC federation for keyless pipelines
- The Solution Engineering community for the hard questions

## ❓ Questions or Issues?

- Open an issue for bugs or ideas
- Start with [`docs/build-order.md`](docs/build-order.md) to see what is ready
- Read [`AGENTS.md`](AGENTS.md) before changing anything structural

---

**Built with ☁️ by Solution Engineers, for Solution Engineers.**
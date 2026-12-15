# AGENTS.md

Instructions for AI coding agents working in this repository. This file is where shared
guidance goes. `CLAUDE.md` is a one-line import of it. `.github/copilot-instructions.md` is
the deliberate exception: it restates a subset of these rules as review triggers, because
Copilot ranks that file above this one and will not otherwise honour them — so a rule changed
here must be changed there too.

## Project

Two independently versioned Helm charts, published to a chart registry (classic and OCI)
and installed by external customers: `istari-platform` (umbrella chart for the Istari Digital
Platform control plane, with two pinned subchart dependencies), and
`istari-zitadel-configurator` (configures a Zitadel instance). Each carries its own version,
publish workflow under `.github/workflows/`, and release tag series, so commands and version
rules are per chart, never repo-global.
**This repo is public.**

## Setup

```bash
pre-commit install
pre-commit install-hooks
```

See `README.md` for tool installation. `helm` and `helm-docs` must be on `PATH`; every
other hook tool is provisioned by `pre-commit` itself.

## Commands

The full gate — exactly what CI runs (`.github/workflows/pre-commit.yaml`), covering both
charts at once, plus the docs-only and per-chart forms:

```bash
pre-commit run --all-files
pre-commit run helm-docs --all-files   # regenerate chart READMEs; rescans every chart
```

```bash
helm lint <chart>
helm template release-name <chart>   # umbrella chart needs subcharts staged, see below
```

### Rendering the umbrella chart

`helm template istari-platform` fails until the pinned subcharts are staged, with
`missing in charts/ directory`. Stage them with
`helm dependency update istari-platform`, which needs credentialed access to the chart
repository named in `istari-platform/Chart.yaml`. Both `charts/` and `Chart.lock` are
gitignored, so this leaves nothing committable.

`helm lint istari-platform` **passes without the subcharts** — it downgrades them to a
warning — so lint alone never proves the umbrella chart renders.

## Layout

Only the parts that are easy to get wrong:

- `istari-platform/templates/<service>/` — one directory per service, each with a
  `_names.tpl` and `_labels.tpl` defining `<service>.fullname`, `.selectorLabels`, and
  `.labels`. `shared/` follows the same shape without being a service; `jaeger/` holds only
  a PVC. Naming and label helpers go in those two files; a service needing a logic helper
  gets its own `_helpers.tpl` in its directory, as `api-gateway/_helpers.tpl` does for
  `api-gateway.routes` and `api-gateway.tracing.enabled`. Reserve the chart-wide
  `templates/_helpers.tpl` for helpers more than one service uses.
- `istari-platform/templates/validations.yaml` — deliberately has no leading underscore,
  so Helm evaluates it on every render and its `fail` calls cannot be skipped by disabling
  a service. It emits no manifest. Chart-wide preconditions go here; service-local ones go
  in that service's template.
- `istari-zitadel-configurator/terraform/` — real Terraform, executed in-cluster by the
  chart's hook Job. Not a workspace you plan or apply locally.

## Conventions

### Public artifacts

Everything this repo emits is public: PR titles and descriptions, commit messages, review
comments, and the committed files. Keep out internal hostnames, environment names, customer
names, security posture, and internal tooling detail. Incident and customer specifics belong
in the issue tracker, referenced by ticket ID only.

The published registry host and repository paths in chart metadata and image references are
the deliberate exception — customers pull from them, so they belong in the charts and are not
a leak.

### Pull requests

Every pull request title leads with its ticket ID: `<PROJECT-KEY>-<number>: Subject`, e.g.
`INF-1242: Add the thing`. Keys in use here are `INF`, `OPS`, `CPD`, `DGR`, `DPLAT`.

**Open every PR you create as a draft** (`gt submit --draft`, `gh pr create --draft`) — a
release PR that bumps a `Chart.yaml` most of all, since its publish is irreversible — unless
the user asks otherwise. The user's request is the only exception; a release PR is never one.
`--draft` only applies when a PR is first created; re-submitting does not turn a ready PR back
into a draft.

Copilot and CodeRabbit review this repo automatically, so drafting spares the human reviewers
(`.github/CODEOWNERS`) the bot round-trip — code-owner requests fire when a PR is marked ready,
not on a draft. The rulesets have Copilot review drafts and re-review on every push. CodeRabbit
reviews a draft too, but only when the PR targets `main`; a stacked PR based on another branch
gets `Review skipped` and no CodeRabbit gate.

Address every AI comment — fix it, or reply and decline it — and don't request human reviewers
while the PR is a draft. Pushing a fix triggers a re-review that can raise new comments, so
addressing comments is not by itself the signal to mark ready. Mark it ready, without waiting
for a human, once every AI comment is addressed **and** each reviewer's latest review of the
head commit is clean, or it has not reviewed the head commit within 15 minutes of the push:

- Copilot's review overview reads `### 🟢 Approval recommended` when clean. A
  `🟡 Changes recommended` review counts as clean once each of its comments is fixed or
  declined. `🔵 Needs a closer look` flags what only a human can verify — address what you can,
  list the rest under a "For human review" heading in the PR description, then treat it as
  clean. Match a review to the head commit by its `commit_id`, not by reading the text.
- CodeRabbit's summary comment (edited in place, not reposted) reads
  `No actionable comments were generated in the recent review.` when clean, or `Review skipped`
  on a stacked PR — which counts as clean at once, with nothing to wait 15 minutes for, since
  no CodeRabbit review is coming. An `Actionable comments posted: N` summary is clean once each
  comment is fixed or declined. Its `Reviewing files that changed ... between <base> and <sha>.`
  line names the commit it reviewed; replies don't trigger a re-review, so don't wait for one.

Mark one PR ready at a time with `gh pr ready <number>` — it takes exactly that PR out of
draft. Every `gt submit --publish` variant also publishes the branch's downstack ancestors
(even `--no-stack`, which only skips descendants), including ones whose comments are still open.

### Comments

These govern explanatory comments in templates, scripts, Terraform, and non-template YAML —
not the `# --` / `# @default --` lines above `values.yaml` keys, which are the helm-docs interface
(see below). They apply to comments a change adds or edits, not to a sweep of existing ones.

- Comment to explain *why*, for a human skimming the file; don't restate what the code already
  says. The chart's existing multi-line why-comments are fine — the target is new redundant or
  filler comments, not a trim of what is there.
- Ticket IDs belong in a comment only to track planned future work (e.g.
  `# TODO(INF-1234): ...`). Don't cite the ticket that introduced a change — `git blame` finds
  it. Don't strip existing ticket references as drive-by cleanup.
- When a PR completes the work a `TODO` / ticket comment describes, delete that comment in the
  same PR.

### Documenting values

`helm-docs` builds each README from `values.yaml`. Document a key with a `# --` comment
on the line above it. When the literal default is unhelpful, add
`# @default -- <description>`. A new key with no `# --` comment renders as an
undocumented row.

Never hand-edit `*/README.md`. Change `README.md.gotmpl` or the `values.yaml` comments
and re-run the docs hook.

### YAML hooks and Helm templates

`check-yaml` and `yamlfmt` both exclude `^([^/]+/templates/.*\.ya?ml)$`, because `{{ }}` is
not valid YAML. A template placed outside `<chart>/templates/` loses that exclusion and will
fail the YAML parse. Every YAML file must use the `.yaml` extension; a local hook fails the
commit on `.yml`. `yamlfmt` runs with `indentless_arrays=true`, `pad_line_comments=2`,
`retain_line_breaks=true` — match that in non-template YAML rather than fighting it.

### Defaults live in values.yaml

`values.yaml` is the source of truth for defaults. Do not add new `dig` or `default`
fallbacks for a key `values.yaml` already defines — the fallback becomes a second, invisible
default that drifts from the documented one. Reserve them for user-supplied structures with
no default. The many existing occurrences predate this rule: leave them unless you are
already changing that logic.

### Environment secrets

Give a **new** service a single `extraEnvSecrets: []` list and no `secretName`, the way
`apiGateway` does. This is the intended direction, not a description of the chart as it
stands: five of the seven services still pair `secretName` with `extraEnvSecrets`, that
pairing is what their templates and values comments document, and it is correct for them.
Do not retrofit them, and do not treat the pair as a defect when you meet it.

### Fail loudly at render time

When a values combination cannot produce a working release, `fail` during rendering with a
message naming the offending keys and what to set instead, rather than installing and
misbehaving later. This covers what the chart's own templates consume; see "Where validation
lives" for what identity-service checks instead.

Do not guard image versions. The default image tags in `values.yaml` are the supported ones and
customers run them, so a render-time check that a pinned `*.tag` is new enough for a feature,
or a README note saying which tag a value needs, is noise. Bump the default tag in the same PR
and leave it at that.

### Where validation lives

The consumer of a value validates it.

1. The chart validates the values its templates consume to decide which Kubernetes objects to
   render and how components are wired: required values such as `common.mainFqdn`, component
   dependencies such as identity-service requiring the provisioner Job, which hook Job renders,
   and Kubernetes API constraints such as label values.
2. identity-service validates every setting it reads from its environment: presence, format,
   allowed values, combinations, and defaults computed from other settings. The chart passes
   these through unmodified and does not duplicate the checks.
3. For Jobs, the chart decides whether a Job renders, its hook phase and ordering, and its
   Secrets and RBAC. The Job's logic and input validation live in the command it runs.
4. When both the chart and identity-service consume a value, identity-service owns its
   validation, and the chart validates only what its templates need.

### Write the README for the people who run the chart

The README and the `values.yaml` comments are read by the customers who install and upgrade
the chart. Give them the procedure and what they will see happen, and stop. Leave out which
key material a change touches, how the chart achieves something internally, and how to pair it
with tools the chart does not ship (such as a Secret-watching controller); someone who runs
such a tool already knows how to use it. The chart exists so that customers need not learn the
services' environment variables and internals; documentation that teaches them anyway defeats
it.

Every command the README shows follows the public customer install docs, the Istari Platform
install page of the [official Istari Documentation](https://docs.istaridigital.com/): release
`istari`, the chart pulled as `istari-platform-<version>.tgz` from
`oci://istaridigital.jfrog.io/customer-charts/istari-platform`, values in `istari-values.yaml`.
Never base a command on how our own environments deploy the chart; the internal repositories and
aliases mean nothing to a customer.

### What belongs in the chart vs. the service

The chart supplies **deployment-specific** values — hostnames, URLs, service-discovery
addresses, toggles — and derives them from a single source (`common.mainFqdn`) so a customer
sets a domain **once** rather than in many env vars. Fixed protocol constants that are identical
in every deployment — for example a service's own OIDC client id — belong as **defaults baked
into the service image**, not injected by the chart; the chart is not the place to compensate
for a service that fails to default its own constants. Prefer chart-native config (a service's
own ConfigMap) over values routed through a generated Secret, and reserve Secrets for genuinely
generated material (keys, passwords). When those sources overlap, keep the chart's ConfigMap
first in `envFrom` so user-supplied sources and explicit `env` still override it.

### Domain configuration

Platform hostnames live under `common`: `mainFqdn` is the platform host (the frontend FQDN),
and other hosts default to subdomains of it (`api.<mainFqdn>`, `mcp.<mainFqdn>`), each
overridable with a scheme-less `*FqdnOverride`. Everything under `common` is scheme-less — add
`https://` only where a URL is emitted. The `istari-platform.apiGatewayUrl` helper deliberately
derives the gateway URL from `common.mainFqdn`: the one sanctioned exception to the
never-derive-one-value's-default-from-another rule, because the whole domain surface is meant to
flow from `mainFqdn`. Put new domain/host config here, not in individual service sections — the
hosts feed multiple services (the API host becomes every service's `ISTARI_DIGITAL_API_URL`, and
the mcp host their `ISTARI_DIGITAL_MCP_SERVICE_URL`, from which identity defaults its redirect
allowlist), so a service section is the misleading home.

## Boundaries

### A chart version bump is a release, not an edit

This is the most consequential change an agent can make here. A push to `main` that
touches `{chart}/Chart.yaml` triggers that chart's publish workflow, which lints,
refuses to overwrite an already-published version, packages, audits, uploads to both the
classic and OCI registries, verifies the upload by pulling it back, and then pushes a
git tag `{chart-name}-{version}`.

- **Published versions are immutable.** A wrong number cannot be reclaimed; the only
  remedy is another bump.
- Bump in the same PR as the change it releases, and say so in the PR body. Never bump
  speculatively, to "make CI green", or as cleanup.
- Bumping a subchart also means updating its pin in `istari-platform/Chart.yaml` — itself
  a release of the umbrella chart, and only valid once the subchart is published.
- Any change to `Chart.yaml` fires the workflow, not just `version` — an edit to
  `description`, `icon`, or `maintainers` alone will trigger a publish that then fails on
  the already-published version.

### Which digit to bump

`values.yaml` is a public API: customers keep their own values files against it. **Renaming
or removing a values key is a breaking change and takes a major bump** — that is why
renaming the `identityService` key went 3.31.0 → 4.0.0, and renaming the `router` component
to `api-gateway` went 4.1.0 → 5.0.0. New keys with safe defaults are a minor bump; template
or default-value fixes that leave the interface intact are a patch.

### Paths git will silently ignore

`.gitignore` deliberately mixes anchored and unanchored patterns, and the comments there
say which is which. `Chart.lock` and `charts/` are unanchored so they match at **any**
depth, because Helm writes them inside every chart directory; `*.old` is a filename
pattern. `/manual/` and
`/scripts/` are anchored to the repo root precisely so they do not also swallow new files
in a chart's own `scripts/` directory. Preserve that distinction when editing `.gitignore`.

The failure mode is silent — an ignored file never appears in `git status`. Run
`git check-ignore -v <path>` when adding a file whose name or parent directory matches
anything in `.gitignore`.

### Live external state

`istari-zitadel-configurator` runs as a `post-install`/`post-upgrade` hook Job applying
Terraform against a live Zitadel instance, with state in a Kubernetes Secret.
`configurator.plan_only` stops after `terraform plan`; `override.enabled` substitutes
operator-supplied plan and entrypoint Secrets. Changes under its `terraform/` alter
identity-provider state on the next `helm upgrade` and need human review.

## Verification

There is no unit or integration test suite. A change is verified when:

1. `pre-commit run --all-files` is clean. This already runs `helm lint` on every chart via
   the `helmlint` hook, so a separate lint pass is only useful for reading one chart's
   output.
2. `helm template <release> <chart>` renders cleanly with default values for every chart
   touched. If you cannot stage the umbrella chart's subcharts, do not claim it verified —
   say which chart went unrendered and why.

One thing these steps do not cover, so do not describe a change to it as verified:
`istari-zitadel-configurator/terraform/` (no Terraform hook exists).

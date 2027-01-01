# AGENTS.md

Guidance for AI agents and contributors working in this repo.

## Purpose
Chef cookbook providing the `node_management_enroll` custom resource (actions `:enroll`, `:reenroll`) that enrolls nodes into Chef 360. Supports Chef Infra Client 17.3 through 18.x and Habitat 1.6 / 2.x.

## Layout
- `resources/` - `node_management_enroll_{linux,mac,windows}.rb` plus `shared/` partials
- `libraries/` - helper modules (e.g. Habitat origin/channel helpers)
- `attributes/`, `templates/`, `files/` - defaults and templates (keep existing names; non-breaking)
- `spec/` - ChefSpec (`spec/spec_helper.rb`, `spec/unit/resources/`)
- `test/cookbooks/test/` - Kitchen test cookbook; `test/integration/` - InSpec
- `kitchen.yml` (Vagrant), `kitchen.dokken.yml` (Dokken), one `Policyfile.rb` with named run lists

## Conventions
- Resource-driven: logic lives in custom resources, not recipes (no `recipes/` dir).
- Ruby: 2-space indent, `# frozen_string_literal: true` in new files.
- Lint with cookstyle only. Never use rubocop-chef.
- Non-breaking within 1.x: keep resource/property names, defaults, actions, node['enroll'] keys.
- release-please manages releases: do NOT edit `version` in metadata.rb or CHANGELOG.md.
- Commits are signed off (`git commit -s`), conventional-commit style.
- Public text (PRs, issues, comments) ends with only the footer: `*Assisted by AI*`.
- Never commit secrets/tokens.

## Test commands
```sh
export PATH=/opt/homebrew/bin:$PATH   # Chef Workstation
cookstyle
chef exec rspec spec/unit/libraries   # then: spec/run_each.sh (runs every spec file in its own process)
KITCHEN_LOCAL_YAML=kitchen.dokken.yml kitchen test            # Dokken (Linux)
kitchen test                                                  # Vagrant
```
ChefSpec: run each platform spec in its own process (`spec/run_each.sh`) because Chef loads resource files once per process, freezing the `platform?()` branches to the first platform converged.
Suites (`default` = partial enroll, `full`) select Policyfile named run lists at the suite level in the kitchen files. Dokken covers Linux only; Windows and macOS are covered by ChefSpec.

## Habitat facts (verified on public Builder, 2026-12-28)
- Habitat 1.6: `hab`, `hab-sup`, `hab-launcher`, `windows-service` in origin `core`, channel `stable`.
- Habitat 2.x: those packages are in origin `chef`; default channel `base` (also in `stable`). `core/cacerts` stays in `core` (`stable` and `base`).
- The auth token is needed only on public SaaS Builder (`https://bldr.habitat.sh`) for `chef/*` (2.x) and core `base*` channels; not for 1.x/`stable` core or `chef-platform` `stable`. Any other builder URL = no token. The cookbook sets `HAB_AUTH_TOKEN` only on CLI installs (public builder only); the Supervisor never gets it (agent loaded with `--strategy none`).
- `chef-platform/node-management-agent`: `stable` channel only (no `base`).
- Builder API: `/v1/depot/channels/<o>/<ch>/pkgs/<p>/latest` defaults to linux target; add `?target=x86_64-windows` for Windows.
- Do not use chef's `habitat_sup`/`habitat_install` (hardcode `core/*`); `chef_client_hab_ca_cert` is Chef 19.1+ only.

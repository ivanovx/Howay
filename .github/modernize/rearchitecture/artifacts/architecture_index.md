# Architecture Implementation Guide

This index is not the full contract. Do not implement from this file alone; follow the artifact paths below.

## Global artifacts

- `unit_graph.yaml`
  - Who reads: all workers.
  - Use for: runtime entry points, source anchors, public signatures, and cross-unit dependencies.
  - How to consume: find the assigned unit; source anchors prove behavior exists and are not, by themselves, implementation scope.
- `wire_contracts.yaml`
  - Who reads: workers changing routes, browser behavior, or public context APIs.
  - Use for: existing paths, verbs, payload/response shape, auth, and error behavior.
  - How to consume: filter by the assigned unit; current contracts are the baseline because no target technology was specified.
- `shared_modules.yaml`
  - Who reads: workers touching shared routing, layouts, persistence, or user identity.
  - Use for: shared boundary and accessible-field whitelist.
  - How to consume: filter rows whose `used_by_units` includes the assigned unit; `shared_refs.used_fields` must stay within the module field list.
- `cross_unit_state.yaml`
  - Who reads: workers changing session, implicit state, or per-user event delivery.
  - Use for: cross-unit implicit state flows.
  - How to consume: filter `flows` by writer/reader unit; the current analysis found no cross-unit implicit flow.
- `project-structure.md`, `tech-stack.md`, `data-model.md`
  - Who reads: all workers and planners.
  - Use for: application layering/entry points, current dependencies/configuration, and the persisted schema.
  - How to consume: use these as source-grounded context, not as redesign decisions.

## Unit: `home-page`

- External trigger: `GET /`.
- Must read:
  - `units/home-page/behavior.yaml` — side effects, branches, and concurrency.
  - `units/home-page/bindings.yaml` — route and browser-pipeline binding.
  - `units/home-page/unit_decomposition.yaml` — candidate splits only; `commit: false`.
- Relevant global rows:
  - `wire_contracts.yaml`: `unit == home-page`.
  - `shared_modules.yaml`: rows with `home-page` in `used_by_units`.
- Before DONE report: artifact paths read, preserved route/render behavior, unresolved items, and verification evidence.

## Unit: `account-access`

- External trigger: registration, login/magic-link, settings, password update, and logout routes.
- Must read:
  - `units/account-access/behavior.yaml` — account writes, session changes, redirects, validation and error behavior.
  - `units/account-access/bindings.yaml` — routes, auth/sudo-mode bindings, cookie/session policy.
  - `units/account-access/unit_decomposition.yaml` — candidate splits only; `commit: false`.
- Relevant global rows:
  - `wire_contracts.yaml`: `unit == account-access`.
  - `shared_modules.yaml`: rows with `account-access` in `used_by_units`.
- Before DONE report: artifact paths read, implemented `must_preserve` items, unresolved/deferred contracts, and tests/build/runtime evidence.

## Unit: `mail-processing`

- External trigger: current public `Postbox.Mail` context API. SMTP ingress and mail UI are not currently wired.
- Must read:
  - `units/mail-processing/behavior.yaml` — screening, storage, transactions, error paths, and per-user write serialization.
  - `units/mail-processing/bindings.yaml` — parser/storage implementations and runtime configuration.
  - `units/mail-processing/unit_decomposition.yaml` — candidate splits only; `commit: false`.
- Relevant global rows:
  - `wire_contracts.yaml`: `unit == mail-processing`.
  - `shared_modules.yaml`: rows with `mail-processing` in `used_by_units`.
- Before DONE report: artifact paths read, preserved ingest/moderation behavior, unresolved SMTP/UI/storage items, and tests/build/runtime evidence.

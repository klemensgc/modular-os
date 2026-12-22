---
type: project
status: confirmed
updated: 2026-12-01
people: [priya-halden]
where:
  - ~/code/infra
  - ~/code/infra/runbooks/
sources:
  - {client: claude-code, date: 2026-10-28, folder: ~/code/infra}
  - {client: codex, date: 2026-12-01, folder: ~/code/infra}
---

## State

- One cloud account with a production and a staging environment. Postgres databases for Ledger and Harbor, plus a separate staging database.
- Priya Halden owns hosting, the databases, the deploy pipeline and the on-call rota. She is the only person with admin rights to the cloud account.
- Every deploy goes through the pipeline. Freeze windows are in rules/release-freeze.md.

## Open questions

- A second person with admin rights to the cloud account has not been chosen.

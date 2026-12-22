---
type: rule
status: confirmed
updated: 2026-10-01
people: []
where:
  - ~/code/infra/runbooks/deploys.md
sources:
  - {client: claude-code, date: 2026-10-01, folder: ~/code/infra}
---

## State

- No production deploys from Thursday 15:00 until Monday 09:00, Central European Time. This applies to every service.
- The only exception is a hotfix for a live outage. It is deployed by the on-call engineer and noted in the incident log.
- Deploys to staging are allowed at any time.

## Open questions

- None.

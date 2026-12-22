---
type: project
status: confirmed
updated: 2026-11-20
people: [greta-lund, priya-halden]
where:
  - ~/code/atlas
  - ~/code/atlas/metrics.md
sources:
  - {client: codex, date: 2026-11-16, folder: ~/code/atlas}
  - {client: claude-code, date: 2026-11-20, folder: ~/code/atlas}
---

## State

- Atlas is the internal analytics warehouse with dashboards for the shops and for the team. Reporting is done in SQL.
- Lead: Greta Lund, since 2026-11-16. She decides which events are collected from Harbor, Ledger and Spoke, and she owns the metric definitions, for example "active shop".
- Priya Halden hosts the warehouse and runs the nightly loads. She does not define metrics or choose events.
- The first dashboard (shop revenue per week) is planned for January 2027.

## Open questions

- The definition of "active shop" is still a draft.

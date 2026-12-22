---
type: project
status: confirmed
updated: 2026-12-08
people: [tomas-rehn, priya-halden]
where:
  - ~/code/ledger
  - ~/code/ledger/src/invoices/
  - ~/code/ledger/docs/RELEASING.md
sources:
  - {client: claude-code, date: 2026-10-14, folder: ~/code/ledger}
  - {client: claude-code, date: 2026-11-02, folder: ~/code/ledger}
  - {client: codex, date: 2026-12-08, folder: ~/code/ledger}
---

## State

- Ledger is the billing service. It creates invoices for repair jobs, renders invoice PDFs and charges cards through the PayRill payment provider.
- Code owner: Tomas Rehn. He wrote the invoice and PDF modules and the PayRill integration, and reviews all payment code.
- Release sign-off: Priya Halden signs off every Ledger production release since 2026-12-08. This replaces the earlier arrangement in which Tomas Rehn signed off his own releases. The change followed the double-charge incident of 2026-12-04. Confirmed by the owner of this Mac in conversation on 2026-12-08.
- Release in preparation: 4.2 (invoice numbering per shop).

## Open questions

- The retry policy for failed card payments is not written down anywhere.

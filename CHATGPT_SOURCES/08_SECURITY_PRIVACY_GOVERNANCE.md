# Security, Privacy & Governance

Principles: least privilege, authenticated access, site scoping, server-side enforcement, auditability, secret hygiene and environment separation.

Never place service-role keys, passwords, signing keys or private credentials in source, docs, prompts, commits or ChatGPT source packs. Use placeholders and approved secret stores.

User approval state and active state are security boundaries. RLS/RPC changes require adversarial tests for cross-site access, role escalation and unauthorized writes.

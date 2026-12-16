# Environments & Release

Separate local/development, staging and Production. Current historical docs identify a staging Supabase environment; agents must verify live configuration before acting because environment facts can change.

No autonomous Production deployment, store release, database promotion, credential rotation, domain change or protected-branch merge. These require explicit user authorization.

Release work must include preflight, migration/order verification, secrets/signing checks, rollback/restore readiness and post-release validation.

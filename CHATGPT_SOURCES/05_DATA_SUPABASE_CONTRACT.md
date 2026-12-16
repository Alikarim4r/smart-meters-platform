# Data & Supabase Contract

Supabase is the authoritative backend for the active platform. Treat migrations as an ordered immutable history once applied; add new migrations rather than editing historical production/staging truth.

Critical domains include organizations/zones/sites, profiles and site access, meters/categories/units/sources, readings and audit logs, COP, utility network, conservation, policy/settings and storage metadata.

Before database work: inspect latest migrations, RLS helpers, RPC signatures, tests and environment target. Never hard-code real site/building identifiers into reusable migrations.

Any destructive database operation or Production apply requires explicit user approval and a verified backup/restore path.

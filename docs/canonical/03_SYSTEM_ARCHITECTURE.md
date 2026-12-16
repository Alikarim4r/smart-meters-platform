# System Architecture

Client layer: Flutter apps `apps/entry_app`, `apps/admin_app`, `apps/dashboard_app`; shared package `packages/smart_meters_core`. Web surfaces live in `web_portal` / deploy output.

Backend: Supabase Auth, Postgres, RLS, Storage and RPCs. Local/offline state in entry flows must remain isolated by user and environment.

Core flow: authenticated client → RLS/RPC boundary → organizations/sites/meters/readings/network/conservation data. Photos use controlled Storage buckets.

Architecture changes must be traced from schema/RLS through repositories/domain services to UI and tests. Do not infer current schema solely from old design documents; inspect migrations and current code.

# Smart Meters data recovery (2026-12-17)

## Why
The hosted Supabase project that served production was deleted. No live copy remained.

## Source used
- A `supabase db dump` taken from the old production database on 2026-07-29 (git ref of the app at the time: `74e4449`, migrations 001–055).
- Files: `schema.sql`, `data.sql`, `roles.sql`. SHA-256 checksums were verified on the owner's Mac and again on the server after transfer.
- No newer copy was found on the owner's Mac, Windows PC or the Contabo server. **Anything entered after 2026-07-29 is not recoverable from these sources.**

## Target
- The private, self-hosted Supabase stack for Smart Meters on the Contabo server (no published ports, not connected to any domain).
- Before any change, a full `pg_dumpall` of the empty database was saved on the server.

## Method
1. Removed old session material from the dump before restoring: `auth.sessions`, `auth.refresh_tokens`, `auth.flow_state`, `auth.mfa_amr_claims`. Users keep their accounts and passwords but must sign in again.
2. A first restore attempt ran out of the database container's 1 GB memory on one very large multi-row INSERT. The transaction rolled back and the database recovered with nothing changed.
3. The data file was split into INSERT batches of 500 rows (no row changed), then `schema.sql` + data were restored in a single transaction with `ON_ERROR_STOP`.
4. Migrations 056 through the latest on `handover/consolidation-20261216` (65 files) were first run in a transaction that was rolled back, then applied for real in one transaction. None of them drops tables or columns or deletes rows.
5. Backups kept on the server: before restore, after restore (before migrations), after migrations.

## Verification
- Every one of the 47 tables in the dump has exactly the row count of the dump after restore (0 mismatches).
- Key counts: meters 35, meter_readings 43,845 (2020-02-17 to 2026-07-29), sites 4, organizations 1, profiles and auth users 14, zones 8, user_site_access 18, reading_audit_logs 167,441.
- These match `restore_counts.txt` from the July restore test.
- After migrations: 100 public tables, all with RLS enabled. Readings and meters unchanged. Reference tables (units, measurement units, meter units) and storage buckets gained rows that the newer migrations seed.

## Known gaps
- Photo files: the dump holds 7 storage object records (4 reading photos) but not the files themselves. Those images are not recoverable from these sources.
- The database has no `supabase_migrations.schema_migrations` table, so the Supabase CLI cannot see which migrations ran. Applied state is: 001–055 from the dump, then 056 to `20261006115344` applied on 2026-12-17.
- Password-reset and invite email: the stack has no mail provider yet, so these emails are not sent. It needs a free-tier mail key from the owner, placed on the server without passing through chat or Git.
- Google Play subscription checks: `google-play-verify` is now served (see below) but fails closed until a Play service-account key is placed in `functions.secrets.env` on the server.

## Domain switch and API route (2026-12-17, owner approved)
- The web app at `meters.alielhassan.com` was rebuilt against this database and deployed. Old site archive: `/opt/meters-web-staging/site.pre-restore-20261217.tgz`.
- The API is exposed only at `https://meters.alielhassan.com/sb/(rest|auth|storage|realtime|functions)/v1` through the Traefik file `/data/coolify/proxy/dynamic/meters-api.yaml` (rate limited). Rollback: delete that file.
- Persistent routing: Kong also joins the external `coolify` network, declared in `compose.private.yml`, so the route survives a proxy restart. The proxy no longer joins the stack's internal network. Backup: `compose.private.yml.pre-coolify-net-20261217`.

## Edge functions (2026-12-17)
- `functions` service added to `compose.private.yml` (`supabase/edge-runtime:v1.74.0`, 256 MB, JWT verification on, an `egress` network for Google's API). Code: `google-play-verify` and `_shared/google_play` from this branch, mounted read-only. Backups: `compose.private.yml.pre-functions-20261217`, `meters-api.yaml.pre-functions-20261217`.
- Secrets file: `/opt/meters-private-sb/functions.secrets.env` (mode 600, empty). Add `GOOGLE_PLAY_SERVICE_ACCOUNT_JSON=...` there, then `docker compose -f compose.private.yml up -d --no-deps functions`.
- Checked: without an API key 401; with the public key and an empty body the function answers 400 `INVALID_ORGANIZATION_ID`, so requests reach the code. Auth health 200, site 200.

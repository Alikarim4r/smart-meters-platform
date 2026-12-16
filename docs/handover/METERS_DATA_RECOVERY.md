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
- The domain still serves the old web build. Switching it to this database (HTTPS route to the private API, rebuilt web app with the new URL and public key) needs the owner's approval.

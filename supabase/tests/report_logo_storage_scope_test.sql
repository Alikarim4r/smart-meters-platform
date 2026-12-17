-- pgTAP: report-logo Storage authorization is organization/scope bound.
begin;
select plan(14);

do $$
declare
  v_user uuid := gen_random_uuid();
  v_email text := 'logo-scope-' || gen_random_uuid()::text || '@example.test';
  v_org_a uuid := gen_random_uuid();
  v_org_b uuid := gen_random_uuid();
  v_site_a uuid := gen_random_uuid();
  v_site_b uuid := gen_random_uuid();
begin
  insert into auth.users (
    id, instance_id, aud, role, email, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
  ) values (
    v_user, '00000000-0000-0000-0000-000000000000', 'authenticated',
    'authenticated', v_email, now(), '{}'::jsonb, '{}'::jsonb, now(), now()
  );

  insert into public.profiles (
    id, full_name, email, role, is_active, approval_status
  ) values (
    v_user, 'Logo Scope Admin', v_email, 'site_admin', true, 'approved'
  )
  on conflict (id) do update
    set role = 'site_admin',
        is_active = true,
        approval_status = 'approved';

  insert into public.organizations (id, name_en, name_ar)
  values
    (v_org_a, 'Org A', 'جهة أ'),
    (v_org_b, 'Org B', 'جهة ب');

  insert into public.sites (id, organization_id, name_en, name_ar)
  values
    (v_site_a, v_org_a, 'Site A', 'موقع أ'),
    (v_site_b, v_org_b, 'Site B', 'موقع ب');

  insert into public.user_site_access (
    user_id, site_id, role, can_read, can_write, can_manage_meters
  ) values (
    v_user, v_site_a, 'site_admin', true, true, true
  );

  perform set_config('test.logo_user', v_user::text, true);
  perform set_config('test.logo_org_a', v_org_a::text, true);
  perform set_config('test.logo_org_b', v_org_b::text, true);
  perform set_config('test.logo_site_a', v_site_a::text, true);
  perform set_config('test.logo_site_b', v_site_b::text, true);
end;
$$;

set local role authenticated;
select set_config(
  'request.jwt.claims',
  json_build_object(
    'sub', current_setting('test.logo_user'),
    'role', 'authenticated'
  )::text,
  true
);

select ok(
  public.can_read_report_logo_path(
    current_setting('test.logo_org_a') || '/secondary.png'
  ),
  'site-scoped admin can read inherited org logo in own organization'
);

select ok(
  not public.can_read_report_logo_path(
    current_setting('test.logo_org_b') || '/secondary.png'
  ),
  'site-scoped admin cannot read org logo in another organization'
);

select ok(
  not public.can_write_report_logo_path(
    current_setting('test.logo_org_a') || '/secondary.png'
  ),
  'site-only admin cannot replace organization-wide secondary logo'
);

select ok(
  not public.can_write_report_logo_path(
    current_setting('test.logo_org_b') || '/secondary.png'
  ),
  'site-scoped admin cannot write another organization secondary logo'
);

select ok(
  public.can_write_report_logo_path(
    current_setting('test.logo_org_a') || '/sites/' ||
    current_setting('test.logo_site_a') || '.png'
  ),
  'site-scoped admin can write own site logo'
);

select ok(
  public.can_read_report_logo_path(
    current_setting('test.logo_org_a') || '/sites/' ||
    current_setting('test.logo_site_a') || '.png'
  ),
  'site-scoped admin can read own site logo'
);

select ok(
  not public.can_write_report_logo_path(
    current_setting('test.logo_org_b') || '/sites/' ||
    current_setting('test.logo_site_b') || '.png'
  ),
  'site-scoped admin cannot write another organization site logo'
);

select ok(
  not public.can_read_report_logo_path(
    current_setting('test.logo_org_b') || '/sites/' ||
    current_setting('test.logo_site_b') || '.png'
  ),
  'site-scoped admin cannot read another organization site logo'
);

select ok(
  not public.can_write_report_logo_path(
    current_setting('test.logo_org_a') || '/primary.png'
  ),
  'non-owner cannot write organization primary logo'
);

select ok(
  not public.can_write_report_logo_path('NOT-A-UUID/secondary.png'),
  'malformed organization path fails closed'
);

reset role;

select ok(
  exists (
    select 1 from pg_policies
    where schemaname = 'storage'
      and tablename = 'objects'
      and policyname = 'report_logos_insert'
      and with_check ~* 'can_write_report_logo_path'
  ),
  'report logo INSERT uses scope-aware authorization helper'
);

select ok(
  exists (
    select 1 from pg_policies
    where schemaname = 'storage'
      and tablename = 'objects'
      and policyname = 'report_logos_update'
      and qual ~* 'can_write_report_logo_path'
      and with_check ~* 'can_write_report_logo_path'
  ),
  'report logo UPDATE checks both existing and replacement paths'
);

select ok(
  exists (
    select 1 from pg_policies
    where schemaname = 'storage'
      and tablename = 'objects'
      and policyname = 'report_logos_delete'
      and qual ~* 'can_write_report_logo_path'
  ),
  'report logo DELETE uses scope-aware authorization helper'
);

select ok(
  exists (
    select 1 from pg_policies
    where schemaname = 'storage'
      and tablename = 'objects'
      and policyname = 'report_logos_select'
      and qual ~* 'can_read_report_logo_path'
  ),
  'report logo SELECT uses scope-aware authorization helper'
);

select * from finish();
rollback;

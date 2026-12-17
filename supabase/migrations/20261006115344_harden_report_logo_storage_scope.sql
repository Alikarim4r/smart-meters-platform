-- Harden report-logo Storage RLS by organization/scope.
-- Exact paths:
--   {organization_id}/primary.png
--   {organization_id}/secondary.png
--   {organization_id}/sites/{site_id}.png
--   {organization_id}/zones/{zone_id}.png

create or replace function public.can_read_report_logo_path(p_path text)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_org uuid;
begin
  if not public.is_approved_active_user() then
    return false;
  end if;

  begin
    v_org := public.storage_path_organization_id(p_path);
  exception
    when invalid_text_representation then
      return false;
  end;

  if v_org is null
     or not exists (select 1 from public.organizations o where o.id = v_org) then
    return false;
  end if;

  -- Org-level logos are readable by users who have any legitimate scope in
  -- the organization because they are inherited by site reports.
  if p_path in (
    v_org::text || '/primary.png',
    v_org::text || '/secondary.png'
  ) then
    return public.is_platform_owner()
      or public.user_can_manage_organization(v_org)
      or exists (
        select 1
        from public.sites s
        where s.organization_id = v_org
          and public.has_site_access(s.id)
      )
      or exists (
        select 1
        from public.zones z
        where z.organization_id = v_org
          and public.has_zone_access(z.id)
      );
  end if;

  return exists (
      select 1
      from public.sites s
      where s.organization_id = v_org
        and p_path = v_org::text || '/sites/' || s.id::text || '.png'
        and public.has_site_access(s.id)
    )
    or exists (
      select 1
      from public.zones z
      where z.organization_id = v_org
        and p_path = v_org::text || '/zones/' || z.id::text || '.png'
        and public.has_zone_access(z.id)
    );
end;
$$;

revoke all on function public.can_read_report_logo_path(text)
  from public, anon;
grant execute on function public.can_read_report_logo_path(text)
  to authenticated;

create or replace function public.can_write_report_logo_path(p_path text)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_org uuid;
begin
  if not public.is_approved_active_user() then
    return false;
  end if;

  begin
    v_org := public.storage_path_organization_id(p_path);
  exception
    when invalid_text_representation then
      return false;
  end;

  if v_org is null
     or not exists (select 1 from public.organizations o where o.id = v_org) then
    return false;
  end if;

  -- Primary organization logo is a platform-owner boundary.
  if p_path = v_org::text || '/primary.png' then
    return public.is_platform_owner();
  end if;

  -- Organization default secondary logo requires organization-level manage
  -- authority. A site/zone administrator must use that exact scoped path.
  if p_path = v_org::text || '/secondary.png' then
    return public.user_can_manage_organization(v_org);
  end if;

  return exists (
      select 1
      from public.sites s
      where s.organization_id = v_org
        and p_path = v_org::text || '/sites/' || s.id::text || '.png'
        and public.can_manage_site(s.id)
    )
    or exists (
      select 1
      from public.zones z
      where z.organization_id = v_org
        and p_path = v_org::text || '/zones/' || z.id::text || '.png'
        and public.user_can_manage_zone(z.id)
    );
end;
$$;

revoke all on function public.can_write_report_logo_path(text)
  from public, anon;
grant execute on function public.can_write_report_logo_path(text)
  to authenticated;

drop policy if exists report_logos_select on storage.objects;
create policy report_logos_select
  on storage.objects for select
  to authenticated
  using (
    bucket_id = 'report-logos'
    and public.can_read_report_logo_path(name)
  );

drop policy if exists report_logos_insert on storage.objects;
create policy report_logos_insert
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'report-logos'
    and public.can_write_report_logo_path(name)
  );

drop policy if exists report_logos_update on storage.objects;
create policy report_logos_update
  on storage.objects for update
  to authenticated
  using (
    bucket_id = 'report-logos'
    and public.can_write_report_logo_path(name)
  )
  with check (
    bucket_id = 'report-logos'
    and public.can_write_report_logo_path(name)
  );

drop policy if exists report_logos_delete on storage.objects;
create policy report_logos_delete
  on storage.objects for delete
  to authenticated
  using (
    bucket_id = 'report-logos'
    and public.can_write_report_logo_path(name)
  );

comment on function public.can_read_report_logo_path(text) is
  'Scope-aware authorization for report-logo Storage reads.';
comment on function public.can_write_report_logo_path(text) is
  'Scope-aware authorization for report-logo Storage writes; org defaults require org authority and primary is platform-owner only.';

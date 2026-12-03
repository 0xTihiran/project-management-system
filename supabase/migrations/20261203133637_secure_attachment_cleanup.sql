-- Server-only cleanup claim. Keep reservations and historical attachments.
create or replace function public.claim_abandoned_attachment_uploads(p_limit integer default 50)
returns table(upload_id uuid, storage_path text)
language plpgsql security definer set search_path = ''
as $$
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Service role required' using errcode = '42501';
  end if;
  return query
  with candidates as (
    select r.id
    from private.attachment_upload_reservations r
    where r.finalized_at is null
      and (r.expires_at < clock_timestamp() - interval '1 hour'
        or r.cancelled_at < clock_timestamp() - interval '1 hour')
      and not exists (select 1 from public.attachments a where a.id = r.id or a.storage_path = r.storage_path)
      and exists (select 1 from storage.objects o where o.bucket_id = 'project-attachments' and o.name = r.storage_path)
    order by r.expires_at, r.id
    limit greatest(1, least(coalesce(p_limit,50),100))
    for update of r skip locked
  ), claimed as (
    update private.attachment_upload_reservations r
    set cancelled_at = coalesce(r.cancelled_at, clock_timestamp())
    from candidates c
    where r.id = c.id and r.finalized_at is null
    returning r.id, r.storage_path
  )
  select c.id, c.storage_path from claimed c;
end;
$$;
revoke all on function public.claim_abandoned_attachment_uploads(integer) from public, anon, authenticated;
grant execute on function public.claim_abandoned_attachment_uploads(integer) to service_role;

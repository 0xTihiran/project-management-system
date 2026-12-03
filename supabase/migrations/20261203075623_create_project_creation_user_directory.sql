create or replace function public.get_project_creation_users(
    p_search text default null,
    p_limit integer default 50,
    p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
    v_user_id uuid;
    v_search text;
    v_result jsonb;
begin
    v_user_id := private.require_pm_role();
    v_search := nullif(btrim(p_search), '');

    if p_limit is null
       or p_limit not between 1 and 100
       or p_offset is null
       or p_offset < 0
       or length(v_search) > 250
    then
        raise exception 'Invalid directory parameters'
            using errcode = '22023';
    end if;

    with eligible as materialized (
        select
            p.id as user_id,
            p.full_name,
            p.role,
            p.department,
            p.designation
        from public.profiles p
        where p.is_active = true
          and p.id <> v_user_id
          and (
              v_search is null
              or strpos(lower(p.full_name), lower(v_search)) > 0
              or strpos(
                  lower(coalesce(p.department, '')),
                  lower(v_search)
              ) > 0
          )
    ),
    paginated as (
        select *
        from eligible
        order by lower(full_name), user_id
        limit p_limit
        offset p_offset
    )
    select jsonb_build_object(
        'users',
        coalesce(
            (
                select jsonb_agg(
                    to_jsonb(p)
                    order by lower(p.full_name), p.user_id
                )
                from paginated p
            ),
            '[]'::jsonb
        ),
        'total_count', (select count(*) from eligible),
        'limit', p_limit,
        'offset', p_offset,
        'has_more',
        (select count(*) from eligible)
            > p_offset::bigint + p_limit
    )
    into v_result;

    return v_result;
end;
$function$;

revoke all on function
    public.get_project_creation_users(text, integer, integer)
from public, anon, authenticated;

grant execute on function
    public.get_project_creation_users(text, integer, integer)
to authenticated;
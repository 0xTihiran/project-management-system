
create function private.get_changed_fields(
    p_before jsonb,
    p_after jsonb
)
returns text[]
language sql
immutable
set search_path = ''
as $$
    select coalesce(
        array_agg(k order by k),
        array[]::text[]
    )
    from (
        select jsonb_object_keys(
            coalesce(p_before, '{}'::jsonb)
            ||
            coalesce(p_after, '{}'::jsonb)
        ) as k
    ) fields
    where
        (p_before -> k)
        is distinct from
        (p_after -> k)
      and k not in (
          'updated_at',
          'updated_by'
      );
$$;



create function private.write_audit_log(
    p_project_id uuid,
    p_entity_type public.audit_entity_type,
    p_entity_id uuid,
    p_entity_name text,
    p_action_type public.audit_action_type,
    p_before_data jsonb,
    p_after_data jsonb,
    p_hierarchy_path text default null,
    p_original_planned_dates jsonb default null,
    p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_actor_id uuid;
    v_actor_name text;
    v_actor_role public.user_role;
    v_project_name text;
    v_audit_id uuid;
begin
    v_actor_id := private.require_active_user();

    select
        p.full_name,
        p.role
    into
        v_actor_name,
        v_actor_role
    from public.profiles p
    where p.id = v_actor_id;

    select p.name
    into v_project_name
    from public.projects p
    where p.id = p_project_id;

    if not found then
        raise exception
            'Audit project record not found';
    end if;

    insert into public.audit_logs (
        project_id,
        project_name,
        entity_type,
        entity_id,
        entity_name,
        hierarchy_path,
        action_type,
        changed_fields,
        before_data,
        after_data,
        original_planned_dates,
        reason,
        performed_by,
        performed_by_name,
        performed_by_role
    )
    values (
        p_project_id,
        v_project_name,
        p_entity_type,
        p_entity_id,
        p_entity_name,
        p_hierarchy_path,
        p_action_type,
        private.get_changed_fields(
            p_before_data,
            p_after_data
        ),
        p_before_data,
        p_after_data,
        p_original_planned_dates,
        p_reason,
        v_actor_id,
        v_actor_name,
        v_actor_role
    )
    returning id into v_audit_id;

    return v_audit_id;
end;
$$;


create function private.audit_project_changes()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_action public.audit_action_type;
    v_before jsonb;
    v_after jsonb;
    v_reason text;
    v_changed_fields text[];
begin
    v_after := to_jsonb(new);

    if tg_op = 'INSERT' then

        v_action := 'project_created';
        v_before := null;

    else

        v_before := to_jsonb(old);

        v_changed_fields :=
            private.get_changed_fields(
                v_before,
                v_after
            );

        if cardinality(v_changed_fields) = 0 then
            return new;
        end if;

        if new.is_deleted
           and not old.is_deleted
        then

            v_action := 'project_deleted';
            v_reason := new.deletion_reason;

        elsif new.status = 'completed'
              and old.status <> 'completed'
        then

            v_action := 'project_completed';

        elsif v_changed_fields =
              array['status']::text[]
        then

            v_action := 'status_changed';

        elsif v_changed_fields <@
              array[
                  'actual_start_date',
                  'actual_completion_date'
              ]::text[]
        then

            v_action := 'actual_date_changed';

        else

            v_action := 'project_updated';

        end if;

    end if;

    perform private.write_audit_log(
        new.id,
        'project',
        new.id,
        new.name,
        v_action,
        v_before,
        v_after,
        null,
        jsonb_build_object(
            'planned_start_date',
            new.planned_start_date,
            'planned_completion_date',
            new.planned_completion_date
        ),
        v_reason
    );

    return new;
end;
$$;

create trigger trg_10_audit_project
after insert or update on public.projects
for each row
execute function
    private.audit_project_changes();



create function private.audit_activity_changes()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_action public.audit_action_type;
    v_before jsonb;
    v_after jsonb;
    v_reason text;
    v_path text;
    v_changed_fields text[];
begin
    v_after := to_jsonb(new);

    v_path :=
        private.get_activity_hierarchy_path(
            new.id
        );

    if tg_op = 'INSERT' then

        v_action := 'activity_created';
        v_before := null;

    else

        v_before := to_jsonb(old);

        v_changed_fields :=
            private.get_changed_fields(
                v_before,
                v_after
            );

        if cardinality(v_changed_fields) = 0 then
            return new;
        end if;

        if new.is_deleted
           and not old.is_deleted
        then

            v_action := 'activity_deleted';
            v_reason := new.deletion_reason;

        elsif new.parent_id
              is distinct from old.parent_id
        then

            v_action := 'activity_moved';

        elsif v_changed_fields =
              array['sort_order']::text[]
        then

            v_action := 'activity_reordered';

        elsif v_changed_fields =
              array['status']::text[]
        then

            v_action := 'status_changed';

        elsif v_changed_fields =
              array['progress']::text[]
        then

            v_action := 'progress_changed';

        elsif v_changed_fields =
              array['actual_completion_date']::text[]
        then

            v_action := 'actual_date_changed';

        else

            v_action := 'activity_updated';

        end if;

    end if;

    perform private.write_audit_log(
        new.project_id,
        'activity',
        new.id,
        new.name,
        v_action,
        v_before,
        v_after,
        v_path,
        jsonb_build_object(
            'planned_completion_date',
            new.planned_completion_date
        ),
        v_reason
    );

    return new;
end;
$$;

create trigger trg_10_audit_activity
after insert or update on public.activities
for each row
execute function
    private.audit_activity_changes();



create function private.audit_baseline_creation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_name text;
    v_path text;
begin
    if new.activity_id is null then

        select p.name
        into v_name
        from public.projects p
        where p.id = new.project_id;

    else

        select a.name
        into v_name
        from public.activities a
        where a.id = new.activity_id;

        v_path :=
            private.get_activity_hierarchy_path(
                new.activity_id
            );

    end if;

    perform private.write_audit_log(
        new.project_id,
        'baseline',
        new.id,
        v_name || ' - ' || new.date_type::text,
        'baseline_locked',
        null,
        to_jsonb(new),
        v_path,
        jsonb_build_object(
            new.date_type::text,
            new.planned_date
        ),
        null
    );

    return new;
end;
$$;

create trigger trg_10_audit_baseline
after insert on public.planned_baselines
for each row
execute function
    private.audit_baseline_creation();



create function private.audit_supporting_record()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_before jsonb;
    v_after jsonb;
    v_record jsonb;

    v_project_id uuid;
    v_entity_id uuid;
    v_activity_id uuid;

    v_entity_type public.audit_entity_type;
    v_action public.audit_action_type;

    v_entity_name text;
    v_path text;
    v_reason text;
begin
    if tg_op <> 'INSERT' then
        v_before := to_jsonb(old);
    end if;

    if tg_op <> 'DELETE' then
        v_after := to_jsonb(new);
    end if;

    if tg_op = 'UPDATE'
       and cardinality(
           private.get_changed_fields(
               v_before,
               v_after
           )
       ) = 0
    then
        return new;
    end if;

    v_record := coalesce(v_after, v_before);

    v_project_id :=
        (v_record ->> 'project_id')::uuid;

    v_entity_id := coalesce(
        (v_record ->> 'id')::uuid,
        v_project_id
    );

    v_activity_id :=
        (v_record ->> 'activity_id')::uuid;

    if v_activity_id is not null then
        v_path :=
            private.get_activity_hierarchy_path(
                v_activity_id
            );
    end if;

    v_reason := v_record ->> 'deletion_reason';

    case tg_table_name

        when 'project_members' then

            v_entity_type := 'team_member';

            select p.full_name
            into v_entity_name
            from public.profiles p
            where p.id =
                (v_record ->> 'user_id')::uuid;

            if tg_op = 'INSERT'
               or (
                   v_before ->> 'is_active' = 'false'
                   and v_after ->> 'is_active' = 'true'
               )
            then
                v_action := 'team_member_assigned';

            elsif v_after ->> 'is_active' = 'false'
            then
                v_action := 'team_member_removed';

            else
                v_action := 'record_updated';
            end if;

        when 'project_reminder_settings' then

            v_entity_type := 'reminder';
            v_entity_name := 'Project reminder settings';
            v_action := 'reminder_updated';

        when 'attachments' then

            v_entity_type := 'attachment';

            v_entity_name :=
                v_record ->> 'original_file_name';

            if tg_op = 'INSERT' then
                v_action := 'attachment_added';

            elsif v_after ->> 'is_deleted' = 'true'
            then
                v_action := 'attachment_removed';

            else
                v_action := 'record_updated';
            end if;

        when 'custom_field_definitions' then

            v_entity_type := 'custom_field';

            v_entity_name :=
                v_record ->> 'field_label';

            v_action := 'custom_field_updated';

        when 'custom_field_values' then

            v_entity_type := 'custom_field';

            select d.field_label
            into v_entity_name
            from public.custom_field_definitions d
            where d.id =
                (v_record ->> 'field_definition_id')::uuid;

            v_action := 'custom_field_updated';

        when 'project_closure_details' then

            v_entity_type := 'closure';
            v_entity_name := 'Project closure details';
            v_action := 'closure_details_updated';

        when 'activity_dependencies' then

            v_entity_type := 'dependency';

            select
                p.name || ' -> ' || s.name
            into v_entity_name
            from public.activities p
            cross join public.activities s
            where p.id =
                (v_record ->> 'predecessor_id')::uuid
              and s.id =
                (v_record ->> 'successor_id')::uuid;

            if tg_op = 'INSERT' then
                v_action := 'dependency_created';

            elsif v_after ->> 'is_active' = 'false'
            then
                v_action := 'dependency_removed';

            else
                v_action := 'dependency_updated';
            end if;

        else

            raise exception
                'Unsupported audit table: %',
                tg_table_name;

    end case;

    perform private.write_audit_log(
        v_project_id,
        v_entity_type,
        v_entity_id,
        coalesce(v_entity_name, tg_table_name),
        v_action,
        v_before,
        v_after,
        v_path,
        case
            when tg_table_name = 'custom_field_values'
             and v_record ->> 'is_locked' = 'true'
            then jsonb_build_object(
                'planned_date',
                v_record -> 'field_value'
            )
            else null
        end,
        v_reason
    );

    if tg_op = 'DELETE' then
        return old;
    end if;

    return new;
end;
$$;

do $$
declare
    v_table text;
begin
    foreach v_table in array array[
        'project_members',
        'project_reminder_settings',
        'attachments',
        'custom_field_definitions',
        'custom_field_values',
        'project_closure_details',
        'activity_dependencies'
    ]
    loop
        execute format(
            'create trigger trg_10_audit_supporting_record
             after insert or update or delete
             on public.%I
             for each row
             execute function
                 private.audit_supporting_record()',
            v_table
        );
    end loop;
end;
$$;

revoke all on all functions in schema private
    from public, anon, authenticated;

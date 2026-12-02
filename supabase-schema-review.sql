


SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;


CREATE SCHEMA IF NOT EXISTS "private";


ALTER SCHEMA "private" OWNER TO "postgres";


CREATE SCHEMA IF NOT EXISTS "public";


ALTER SCHEMA "public" OWNER TO "pg_database_owner";


COMMENT ON SCHEMA "public" IS 'standard public schema';



CREATE TYPE "public"."activity_status" AS ENUM (
    'not_started',
    'in_progress',
    'under_review',
    'on_hold',
    'blocked',
    'completed',
    'cancelled'
);


ALTER TYPE "public"."activity_status" OWNER TO "postgres";


CREATE TYPE "public"."audit_action_type" AS ENUM (
    'project_created',
    'project_updated',
    'project_deleted',
    'activity_created',
    'activity_updated',
    'activity_deleted',
    'activity_moved',
    'activity_reordered',
    'baseline_locked',
    'status_changed',
    'actual_date_changed',
    'progress_changed',
    'team_member_assigned',
    'team_member_removed',
    'reminder_updated',
    'attachment_added',
    'attachment_removed',
    'custom_field_updated',
    'project_completed',
    'closure_details_updated',
    'report_generated',
    'dependency_created',
    'dependency_updated',
    'dependency_removed',
    'record_created',
    'record_updated',
    'record_deleted'
);


ALTER TYPE "public"."audit_action_type" OWNER TO "postgres";


CREATE TYPE "public"."audit_entity_type" AS ENUM (
    'project',
    'activity',
    'baseline',
    'team_member',
    'reminder',
    'attachment',
    'custom_field',
    'closure',
    'report',
    'dependency'
);


ALTER TYPE "public"."audit_entity_type" OWNER TO "postgres";


CREATE TYPE "public"."baseline_date_type" AS ENUM (
    'planned_start',
    'planned_completion'
);


ALTER TYPE "public"."baseline_date_type" OWNER TO "postgres";


CREATE TYPE "public"."custom_field_scope" AS ENUM (
    'project',
    'activity',
    'both'
);


ALTER TYPE "public"."custom_field_scope" OWNER TO "postgres";


CREATE TYPE "public"."custom_field_type" AS ENUM (
    'text',
    'textarea',
    'number',
    'date',
    'planned_date',
    'select',
    'multi_select',
    'checkbox',
    'url',
    'file',
    'percentage'
);


ALTER TYPE "public"."custom_field_type" OWNER TO "postgres";


CREATE TYPE "public"."dependency_type" AS ENUM (
    'finish_to_start',
    'start_to_start',
    'finish_to_finish',
    'start_to_finish'
);


ALTER TYPE "public"."dependency_type" OWNER TO "postgres";


CREATE TYPE "public"."notification_type" AS ENUM (
    'project_due_soon',
    'project_due_today',
    'project_overdue'
);


ALTER TYPE "public"."notification_type" OWNER TO "postgres";


CREATE TYPE "public"."priority_level" AS ENUM (
    'low',
    'medium',
    'high',
    'critical'
);


ALTER TYPE "public"."priority_level" OWNER TO "postgres";


CREATE TYPE "public"."project_status" AS ENUM (
    'not_started',
    'in_progress',
    'under_review',
    'on_hold',
    'blocked',
    'completed',
    'cancelled'
);


ALTER TYPE "public"."project_status" OWNER TO "postgres";


CREATE TYPE "public"."project_view_mode" AS ENUM (
    'grid',
    'list'
);


ALTER TYPE "public"."project_view_mode" OWNER TO "postgres";


CREATE TYPE "public"."schedule_health" AS ENUM (
    'on_track',
    'due_soon',
    'due_today',
    'overdue',
    'completed',
    'cancelled'
);


ALTER TYPE "public"."schedule_health" OWNER TO "postgres";


CREATE TYPE "public"."theme_mode" AS ENUM (
    'light',
    'dark',
    'system'
);


ALTER TYPE "public"."theme_mode" OWNER TO "postgres";


CREATE TYPE "public"."user_role" AS ENUM (
    'project_manager',
    'technical_evaluation_team'
);


ALTER TYPE "public"."user_role" OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."application_today"() RETURNS "date"
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
    select (
        current_timestamp
        at time zone 'Asia/Colombo'
    )::date;
$$;


ALTER FUNCTION "private"."application_today"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."audit_activity_changes"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "private"."audit_activity_changes"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."audit_baseline_creation"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "private"."audit_baseline_creation"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."audit_project_changes"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "private"."audit_project_changes"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."audit_supporting_record"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "private"."audit_supporting_record"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."begin_project_mutation"("p_project_id" "uuid") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_user_id uuid;
begin
    -- Initial authorization.

    v_user_id :=
        private.require_project_manager(
            p_project_id
        );

    -- Serialize mutations for this project.

    perform private.lock_project_structure(
        p_project_id
    );

    -- Recheck authorization after acquiring the lock.

    v_user_id :=
        private.require_project_manager(
            p_project_id
        );

    perform private.require_active_project(
        p_project_id
    );

    return v_user_id;
end;
$$;


ALTER FUNCTION "private"."begin_project_mutation"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."calculate_activity_progress"("p_project_id" "uuid", "p_activity_id" "uuid") RETURNS numeric
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
    with recursive eligible as materialized (

        select *
        from private.get_eligible_activities(
            p_project_id
        )

    ),

    descendants as (

        select
            a.id,
            a.parent_id,
            a.status,
            a.progress
        from eligible a
        where a.id = p_activity_id

        union all

        select
            child.id,
            child.parent_id,
            child.status,
            child.progress
        from eligible child
        join descendants parent
            on child.parent_id = parent.id

    ),

    leaf_activities as (

        select d.*
        from descendants d
        where not exists (
            select 1
            from descendants child
            where child.parent_id = d.id
        )

    )

    select coalesce(
        round(
            avg(
                case
                    when status = 'completed'
                        then 100::numeric
                    else progress::numeric
                end
            ),
            2
        ),
        0::numeric
    )
    from leaf_activities;
$$;


ALTER FUNCTION "private"."calculate_activity_progress"("p_project_id" "uuid", "p_activity_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."calculate_days_remaining"("p_planned_completion_date" "date") RETURNS integer
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
    select
        p_planned_completion_date
        - private.application_today();
$$;


ALTER FUNCTION "private"."calculate_days_remaining"("p_planned_completion_date" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."calculate_portfolio_progress"() RETURNS numeric
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
    select coalesce(
        round(
            avg(
                private.calculate_project_progress(
                    p.id
                )
            ),
            2
        ),
        0::numeric
    )
    from public.projects p
    where p.is_deleted = false
      and p.status <> 'cancelled'
      and private.can_access_project(p.id);
$$;


ALTER FUNCTION "private"."calculate_portfolio_progress"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."calculate_project_progress"("p_project_id" "uuid") RETURNS numeric
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_status public.project_status;
    v_progress numeric;
begin
    select p.status
    into v_status
    from public.projects p
    where p.id = p_project_id
      and p.is_deleted = false;

    if not found then
        return 0;
    end if;

    if v_status = 'completed' then
        return 100;
    end if;

    if v_status = 'cancelled' then
        return 0;
    end if;

    select coalesce(
        round(
            avg(
                case
                    when a.status = 'completed'
                        then 100::numeric
                    else a.progress::numeric
                end
            ),
            2
        ),
        0::numeric
    )
    into v_progress
    from private.get_project_leaf_activities(
        p_project_id
    ) a;

    return v_progress;
end;
$$;


ALTER FUNCTION "private"."calculate_project_progress"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."calculate_schedule_health"("p_status" "text", "p_planned_completion_date" "date", "p_reminder_days" integer DEFAULT 7, "p_today" "date" DEFAULT "private"."application_today"()) RETURNS "public"."schedule_health"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare
    v_days_remaining integer;
begin
    if p_status is null then
        raise exception
            'Record status is required'
            using errcode = '22023';
    end if;

    if p_status = 'completed' then
        return 'completed'::public.schedule_health;
    end if;

    if p_status = 'cancelled' then
        return 'cancelled'::public.schedule_health;
    end if;

    if p_planned_completion_date is null
       or p_today is null
    then
        raise exception
            'Schedule calculation requires valid dates'
            using errcode = '22023';
    end if;

    if p_reminder_days is null
       or p_reminder_days < 1
       or p_reminder_days > 365
    then
        raise exception
            'Reminder period must be between 1 and 365 days'
            using errcode = '22023';
    end if;

    v_days_remaining :=
        p_planned_completion_date - p_today;

    if v_days_remaining < 0 then

        return 'overdue'::public.schedule_health;

    elsif v_days_remaining = 0 then

        return 'due_today'::public.schedule_health;

    elsif v_days_remaining <= p_reminder_days then

        return 'due_soon'::public.schedule_health;

    else

        return 'on_track'::public.schedule_health;

    end if;
end;
$$;


ALTER FUNCTION "private"."calculate_schedule_health"("p_status" "text", "p_planned_completion_date" "date", "p_reminder_days" integer, "p_today" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."can_access_project"("p_project_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
    select exists (
        select 1
        from public.projects pr
        join public.profiles pf
            on pf.id = auth.uid()
        where pr.id = p_project_id
          and pr.is_deleted = false
          and pf.is_active = true
          and (
              pr.project_manager_id = pf.id
              or exists (
                  select 1
                  from public.project_members pm
                  where pm.project_id = pr.id
                    and pm.user_id = pf.id
                    and pm.is_active = true
              )
          )
    );
$$;


ALTER FUNCTION "private"."can_access_project"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."can_manage_project"("p_project_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
    select
        private.is_project_manager()
        and private.can_access_project(
            p_project_id
        );
$$;


ALTER FUNCTION "private"."can_manage_project"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."create_activity_baseline"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
    insert into public.planned_baselines (
        project_id,
        activity_id,
        date_type,
        planned_date,
        locked_by
    )
    values (
        new.project_id,
        new.id,
        'planned_completion',
        new.planned_completion_date,
        new.created_by
    );

    return new;
end;
$$;


ALTER FUNCTION "private"."create_activity_baseline"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."create_project_baselines"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
    insert into public.planned_baselines (
        project_id,
        date_type,
        planned_date,
        locked_by
    )
    values
    (
        new.id,
        'planned_start',
        new.planned_start_date,
        new.created_by
    ),
    (
        new.id,
        'planned_completion',
        new.planned_completion_date,
        new.created_by
    );

    return new;
end;
$$;


ALTER FUNCTION "private"."create_project_baselines"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."current_user_role"() RETURNS "public"."user_role"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
    select p.role
    from public.profiles p
    where p.id = auth.uid()
      and p.is_active = true;
$$;


ALTER FUNCTION "private"."current_user_role"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_activity_hierarchy_path"("p_activity_id" "uuid") RETURNS "text"
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
    with recursive hierarchy as (
        select
            a.id,
            a.parent_id,
            a.name,
            a.project_id,
            0 as depth,
            array[a.id] as visited
        from public.activities a
        where a.id = p_activity_id

        union all

        select
            p.id,
            p.parent_id,
            p.name,
            p.project_id,
            h.depth + 1,
            h.visited || p.id
        from public.activities p
        join hierarchy h
            on p.id = h.parent_id
           and p.project_id = h.project_id
        where not p.id = any(h.visited)
    )
    select string_agg(
        name,
        ' / ' order by depth desc
    )
    from hierarchy;
$$;


ALTER FUNCTION "private"."get_activity_hierarchy_path"("p_activity_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_activity_schedule_health"("p_project_id" "uuid", "p_activity_id" "uuid") RETURNS "public"."schedule_health"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
    select private.calculate_schedule_health(
        a.status::text,
        a.planned_completion_date::date,
        coalesce(r.reminder_days, 7)::integer,
        private.application_today()::date
    )
    from public.activities a
    join public.projects p
        on p.id = a.project_id
    left join public.project_reminder_settings r
        on r.project_id = a.project_id
    where a.id = p_activity_id
      and a.project_id = p_project_id
      and a.is_deleted = false
      and p.is_deleted = false;
$$;


ALTER FUNCTION "private"."get_activity_schedule_health"("p_project_id" "uuid", "p_activity_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_audit_reason"() RETURNS "text"
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
    select nullif(
        current_setting(
            'pms.audit_reason',
            true
        ),
        ''
    );
$$;


ALTER FUNCTION "private"."get_audit_reason"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_changed_fields"("p_before" "jsonb", "p_after" "jsonb") RETURNS "text"[]
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "private"."get_changed_fields"("p_before" "jsonb", "p_after" "jsonb") OWNER TO "postgres";

SET default_tablespace = '';

SET default_table_access_method = "heap";


CREATE TABLE IF NOT EXISTS "public"."activities" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "project_id" "uuid" NOT NULL,
    "parent_id" "uuid",
    "name" "text" NOT NULL,
    "description" "text",
    "sort_order" integer DEFAULT 0 NOT NULL,
    "owner_id" "uuid",
    "department" "text",
    "priority" "public"."priority_level" DEFAULT 'medium'::"public"."priority_level" NOT NULL,
    "status" "public"."activity_status" DEFAULT 'not_started'::"public"."activity_status" NOT NULL,
    "progress" numeric(5,2) DEFAULT 0 NOT NULL,
    "planned_completion_date" "date" NOT NULL,
    "actual_completion_date" "date",
    "remarks" "text",
    "is_deleted" boolean DEFAULT false NOT NULL,
    "deleted_at" timestamp with time zone,
    "deleted_by" "uuid",
    "deletion_reason" "text",
    "created_by" "uuid" NOT NULL,
    "updated_by" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "activities_completed_actual_date" CHECK ((("status" <> 'completed'::"public"."activity_status") OR ("actual_completion_date" IS NOT NULL))),
    CONSTRAINT "activities_completed_progress" CHECK ((("status" <> 'completed'::"public"."activity_status") OR ("progress" = (100)::numeric))),
    CONSTRAINT "activities_name_not_empty" CHECK (("char_length"("btrim"("name")) > 0)),
    CONSTRAINT "activities_no_self_parent" CHECK ((("parent_id" IS NULL) OR ("parent_id" <> "id"))),
    CONSTRAINT "activities_valid_deletion" CHECK (((("is_deleted" = false) AND ("deleted_at" IS NULL) AND ("deleted_by" IS NULL) AND ("deletion_reason" IS NULL)) OR (("is_deleted" = true) AND ("deleted_at" IS NOT NULL) AND ("deleted_by" IS NOT NULL) AND ("deletion_reason" IS NOT NULL) AND ("char_length"("btrim"("deletion_reason")) > 0)))),
    CONSTRAINT "activities_valid_progress" CHECK ((("progress" >= (0)::numeric) AND ("progress" <= (100)::numeric))),
    CONSTRAINT "activities_valid_sort_order" CHECK (("sort_order" >= 0))
);


ALTER TABLE "public"."activities" OWNER TO "postgres";


COMMENT ON TABLE "public"."activities" IS 'Recursive project stages and nested sub-parts.';



COMMENT ON COLUMN "public"."activities"."parent_id" IS 'Null identifies a main stage. Non-null identifies a nested sub-part.';



COMMENT ON COLUMN "public"."activities"."sort_order" IS 'Display order among activities sharing the same parent.';



COMMENT ON COLUMN "public"."activities"."progress" IS 'Manually recorded activity progress. Parent progress is calculated from descendants.';



COMMENT ON COLUMN "public"."activities"."planned_completion_date" IS 'Original planned completion date. Must become immutable after creation.';



CREATE OR REPLACE FUNCTION "private"."get_eligible_activities"("p_project_id" "uuid") RETURNS SETOF "public"."activities"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
    with recursive activity_tree as (

        select a.*
        from public.activities a
        join public.projects p
            on p.id = a.project_id
        where a.project_id = p_project_id
          and a.parent_id is null
          and a.is_deleted = false
          and a.status <> 'cancelled'
          and p.is_deleted = false

        union all

        select child.*
        from public.activities child
        join activity_tree parent
            on child.parent_id = parent.id
           and child.project_id = parent.project_id
        where child.is_deleted = false
          and child.status <> 'cancelled'

    )
    select *
    from activity_tree;
$$;


ALTER FUNCTION "private"."get_eligible_activities"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_project_leaf_activities"("p_project_id" "uuid") RETURNS SETOF "public"."activities"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
    with eligible as materialized (
        select *
        from private.get_eligible_activities(
            p_project_id
        )
    )
    select a.*
    from eligible a
    where not exists (
        select 1
        from eligible child
        where child.parent_id = a.id
    );
$$;


ALTER FUNCTION "private"."get_project_leaf_activities"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_project_schedule_health"("p_project_id" "uuid") RETURNS "public"."schedule_health"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
    select private.calculate_schedule_health(
        p.status::text,
        p.planned_completion_date::date,
        coalesce(r.reminder_days, 7)::integer,
        private.application_today()::date
    )
    from public.projects p
    left join public.project_reminder_settings r
        on r.project_id = p.id
    where p.id = p_project_id
      and p.is_deleted = false;
$$;


ALTER FUNCTION "private"."get_project_schedule_health"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."is_project_manager"() RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
    select coalesce(
        private.current_user_role()
            = 'project_manager'::public.user_role,
        false
    );
$$;


ALTER FUNCTION "private"."is_project_manager"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."lock_project_structure"("p_project_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
    perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(
            p_project_id::text,
            0
        )
    );
end;
$$;


ALTER FUNCTION "private"."lock_project_structure"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."populate_audit_context"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
    if new.reason is null then
        new.reason :=
            private.get_audit_reason();
    end if;

    new.performed_at :=
        clock_timestamp();

    new.transaction_id :=
        txid_current();

    return new;
end;
$$;


ALTER FUNCTION "private"."populate_audit_context"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."prevent_destructive_operation"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
    raise exception
        'Operation % is prohibited on protected table %',
        tg_op,
        tg_table_name
        using errcode = '42501';

    return null;
end;
$$;


ALTER FUNCTION "private"."prevent_destructive_operation"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."protect_activity_creator"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
    if new.created_by
       is distinct from old.created_by
    then
        raise exception
            'Activity creator cannot change'
            using errcode = '23514';
    end if;

    return new;
end;
$$;


ALTER FUNCTION "private"."protect_activity_creator"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."protect_activity_planned_dates"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
    if new.planned_completion_date
        is distinct from old.planned_completion_date
    then
        raise exception
            'Activity planned completion date is permanently locked'
            using errcode = '23514';
    end if;

    return new;
end;
$$;


ALTER FUNCTION "private"."protect_activity_planned_dates"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."protect_baseline_records"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
    raise exception
        'Original planned baseline records are immutable'
        using errcode = '42501';

    return null;
end;
$$;


ALTER FUNCTION "private"."protect_baseline_records"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."protect_custom_field_definition"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
    v_has_locked_values boolean;
begin
    select exists (
        select 1
        from public.custom_field_values v
        where v.field_definition_id = old.id
          and v.is_locked = true
    )
    into v_has_locked_values;

    if tg_op = 'DELETE' then

        if v_has_locked_values then
            raise exception
                'Definition contains immutable planned dates'
                using errcode = '42501';
        end if;

        return old;
    end if;

    if new.id is distinct from old.id
       or new.project_id
          is distinct from old.project_id
    then
        raise exception
            'Custom field definition identity cannot change'
            using errcode = '23514';
    end if;

    if new.field_type is distinct from old.field_type
       and exists (
           select 1
           from public.custom_field_values v
           where v.field_definition_id = old.id
       )
    then
        raise exception
            'Cannot change the type of a field containing values'
            using errcode = '23514';
    end if;

    if v_has_locked_values then

        if new.field_key is distinct from old.field_key
           or new.field_type
              is distinct from old.field_type
           or new.field_scope
              is distinct from old.field_scope
           or new.is_active
              is distinct from old.is_active
        then
            raise exception
                'Cannot change the identity or availability of a locked planned-date field'
                using errcode = '42501';
        end if;

    end if;

    return new;
end;
$$;


ALTER FUNCTION "private"."protect_custom_field_definition"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."protect_custom_field_value"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $_$
declare
    v_field_type public.custom_field_type;
    v_field_scope public.custom_field_scope;
    v_is_active boolean;
    v_date_text text;
    v_date date;
begin
    if tg_op = 'DELETE' then
        if old.is_locked then
            raise exception
                'Locked planned-date values cannot be deleted'
                using errcode = '42501';
        end if;

        return old;
    end if;

    if tg_op = 'UPDATE' then

        if new.id is distinct from old.id
           or new.project_id
              is distinct from old.project_id
           or new.activity_id
              is distinct from old.activity_id
           or new.field_definition_id
              is distinct from old.field_definition_id
        then
            raise exception
                'Custom field value identity cannot change'
                using errcode = '23514';
        end if;

        if old.is_locked then
            raise exception
                'Saved custom planned date is permanently locked'
                using errcode = '42501';
        end if;

    end if;

    select
        d.field_type,
        d.field_scope,
        d.is_active
    into
        v_field_type,
        v_field_scope,
        v_is_active
    from public.custom_field_definitions d
    where d.id = new.field_definition_id
      and d.project_id = new.project_id
    for update;

    if not found or not v_is_active then
        raise exception
            'Active custom field definition required'
            using errcode = '23514';
    end if;

    if v_field_scope = 'project'
       and new.activity_id is not null
    then
        raise exception
            'Field is restricted to project records'
            using errcode = '23514';
    end if;

    if v_field_scope = 'activity'
       and new.activity_id is null
    then
        raise exception
            'Field is restricted to activity records'
            using errcode = '23514';
    end if;

    if v_field_type = 'planned_date' then

        if jsonb_typeof(new.field_value) <> 'string'
        then
            raise exception
                'Planned date must be a JSON string'
                using errcode = '23514';
        end if;

        v_date_text := new.field_value #>> '{}';

        if v_date_text !~
            '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
        then
            raise exception
                'Planned date must use YYYY-MM-DD format'
                using errcode = '23514';
        end if;

        v_date := v_date_text::date;

        new.is_locked := true;
        new.locked_at := clock_timestamp();
        new.locked_by := new.updated_by;

    else

        new.is_locked := false;
        new.locked_at := null;
        new.locked_by := null;

    end if;

    return new;
end;
$_$;


ALTER FUNCTION "private"."protect_custom_field_value"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."protect_deleted_record"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
    if old.is_deleted = true then
        raise exception
            'Deleted records cannot be modified or restored'
            using errcode = '42501';
    end if;

    if new.is_deleted = true then
        new.deleted_at := clock_timestamp();
    end if;

    return new;
end;
$$;


ALTER FUNCTION "private"."protect_deleted_record"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."protect_project_identity"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
    if new.id is distinct from old.id
       or new.created_by
          is distinct from old.created_by
    then
        raise exception
            'Project identity and creator cannot change'
            using errcode = '23514';
    end if;

    return new;
end;
$$;


ALTER FUNCTION "private"."protect_project_identity"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."protect_project_planned_dates"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
    if new.planned_start_date
        is distinct from old.planned_start_date
    then
        raise exception
            'Project planned start date is permanently locked'
            using errcode = '23514';
    end if;

    if new.planned_completion_date
        is distinct from old.planned_completion_date
    then
        raise exception
            'Project planned completion date is permanently locked'
            using errcode = '23514';
    end if;

    return new;
end;
$$;


ALTER FUNCTION "private"."protect_project_planned_dates"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."require_active_activity"("p_project_id" "uuid", "p_activity_id" "uuid") RETURNS "public"."activities"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_activity public.activities%rowtype;
begin
    select a.*
    into v_activity
    from public.activities a
    join public.projects p
        on p.id = a.project_id
    where a.id = p_activity_id
      and a.project_id = p_project_id
      and a.is_deleted = false
      and p.is_deleted = false;

    if not found then
        raise exception
            'Active activity not found in this project'
            using errcode = 'P0002';
    end if;

    return v_activity;
end;
$$;


ALTER FUNCTION "private"."require_active_activity"("p_project_id" "uuid", "p_activity_id" "uuid") OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."projects" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "project_code" "text" NOT NULL,
    "name" "text" NOT NULL,
    "description" "text",
    "objectives" "text",
    "scope" "text",
    "department" "text",
    "category" "text",
    "project_manager_id" "uuid" NOT NULL,
    "priority" "public"."priority_level" DEFAULT 'medium'::"public"."priority_level" NOT NULL,
    "status" "public"."project_status" DEFAULT 'not_started'::"public"."project_status" NOT NULL,
    "planned_start_date" "date" NOT NULL,
    "planned_completion_date" "date" NOT NULL,
    "actual_start_date" "date",
    "actual_completion_date" "date",
    "remarks" "text",
    "is_deleted" boolean DEFAULT false NOT NULL,
    "deleted_at" timestamp with time zone,
    "deleted_by" "uuid",
    "deletion_reason" "text",
    "created_by" "uuid" NOT NULL,
    "updated_by" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "projects_code_not_empty" CHECK (("char_length"("btrim"("project_code")) > 0)),
    CONSTRAINT "projects_completed_actual_date" CHECK ((("status" <> 'completed'::"public"."project_status") OR ("actual_completion_date" IS NOT NULL))),
    CONSTRAINT "projects_name_not_empty" CHECK (("char_length"("btrim"("name")) > 0)),
    CONSTRAINT "projects_valid_actual_dates" CHECK ((("actual_completion_date" IS NULL) OR ("actual_start_date" IS NULL) OR ("actual_completion_date" >= "actual_start_date"))),
    CONSTRAINT "projects_valid_deletion" CHECK (((("is_deleted" = false) AND ("deleted_at" IS NULL) AND ("deleted_by" IS NULL) AND ("deletion_reason" IS NULL)) OR (("is_deleted" = true) AND ("deleted_at" IS NOT NULL) AND ("deleted_by" IS NOT NULL) AND ("deletion_reason" IS NOT NULL) AND ("char_length"("btrim"("deletion_reason")) > 0)))),
    CONSTRAINT "projects_valid_planned_dates" CHECK (("planned_completion_date" >= "planned_start_date"))
);


ALTER TABLE "public"."projects" OWNER TO "postgres";


COMMENT ON TABLE "public"."projects" IS 'Main PMS project records with planned dates and soft deletion.';



COMMENT ON COLUMN "public"."projects"."planned_start_date" IS 'Original planned start date. Must become immutable after creation.';



COMMENT ON COLUMN "public"."projects"."planned_completion_date" IS 'Original planned completion date. Must become immutable after creation.';



COMMENT ON COLUMN "public"."projects"."is_deleted" IS 'Soft deletion flag. Deleted projects are excluded from operational views.';



CREATE OR REPLACE FUNCTION "private"."require_active_project"("p_project_id" "uuid") RETURNS "public"."projects"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_project public.projects%rowtype;
begin
    select *
    into v_project
    from public.projects
    where id = p_project_id
      and is_deleted = false;

    if not found then
        raise exception
            'Active project not found'
            using errcode = 'P0002';
    end if;

    return v_project;
end;
$$;


ALTER FUNCTION "private"."require_active_project"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."require_active_user"() RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_user_id uuid := auth.uid();
begin
    if v_user_id is null then
        raise exception 'Authentication required'
            using errcode = '42501';
    end if;

    if not exists (
        select 1
        from public.profiles
        where id = v_user_id
          and is_active = true
    ) then
        raise exception 'Active user profile required'
            using errcode = '42501';
    end if;

    return v_user_id;
end;
$$;


ALTER FUNCTION "private"."require_active_user"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."require_deletion_reason"("p_reason" "text") RETURNS "text"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
declare
    v_reason text;
begin
    v_reason := btrim(
        coalesce(p_reason, '')
    );

    if char_length(v_reason) = 0 then
        raise exception
            'A deletion reason is required'
            using errcode = '22023';
    end if;

    if char_length(v_reason) > 2000 then
        raise exception
            'Deletion reason cannot exceed 2000 characters'
            using errcode = '22023';
    end if;

    return v_reason;
end;
$$;


ALTER FUNCTION "private"."require_deletion_reason"("p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."require_pm_role"() RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_user_id uuid;
begin
    v_user_id := private.require_active_user();

    if not private.is_project_manager() then
        raise exception
            'Project Manager permission required'
            using errcode = '42501';
    end if;

    return v_user_id;
end;
$$;


ALTER FUNCTION "private"."require_pm_role"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."require_project_manager"("p_project_id" "uuid") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_user_id uuid;
begin
    v_user_id :=
        private.require_active_user();

    if not private.can_manage_project(
        p_project_id
    ) then
        raise exception
            'Project management permission denied'
            using errcode = '42501';
    end if;

    return v_user_id;
end;
$$;


ALTER FUNCTION "private"."require_project_manager"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."require_record_name"("p_name" "text") RETURNS "text"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
declare
    v_name text;
begin
    v_name := btrim(
        coalesce(p_name, '')
    );

    if char_length(v_name) = 0 then
        raise exception
            'Record name is required'
            using errcode = '22023';
    end if;

    if char_length(v_name) > 250 then
        raise exception
            'Record name cannot exceed 250 characters'
            using errcode = '22023';
    end if;

    return v_name;
end;
$$;


ALTER FUNCTION "private"."require_record_name"("p_name" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."set_audit_reason"("p_reason" "text") RETURNS "void"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
    v_reason text;
begin
    v_reason := btrim(
        coalesce(p_reason, '')
    );

    if char_length(v_reason) > 2000 then
        raise exception
            'Audit reason cannot exceed 2000 characters'
            using errcode = '22023';
    end if;

    perform set_config(
        'pms.audit_reason',
        v_reason,
        true
    );
end;
$$;


ALTER FUNCTION "private"."set_audit_reason"("p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."set_record_timestamps"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
    if tg_op = 'INSERT' then
        new.created_at := clock_timestamp();
        new.updated_at := new.created_at;
    else
        new.created_at := old.created_at;
        new.updated_at := clock_timestamp();
    end if;

    return new;
end;
$$;


ALTER FUNCTION "private"."set_record_timestamps"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."set_updated_at"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
    new.updated_at := clock_timestamp();
    return new;
end;
$$;


ALTER FUNCTION "private"."set_updated_at"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_activity_dependency"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
    v_cycle_exists boolean;
    v_active_count integer;
begin
    perform private.lock_project_structure(
        new.project_id
    );

    if tg_op = 'UPDATE' then

        if new.id is distinct from old.id
           or new.project_id
              is distinct from old.project_id
        then
            raise exception
                'Dependency identity and project cannot change'
                using errcode = '23514';
        end if;

    end if;

    if not new.is_active then
        return new;
    end if;

    if new.predecessor_id = new.successor_id then
        raise exception
            'An activity cannot depend on itself'
            using errcode = '23514';
    end if;

    if not exists (
        select 1
        from public.projects p
        where p.id = new.project_id
          and p.is_deleted = false
    ) then
        raise exception
            'Dependency requires an active project'
            using errcode = '23514';
    end if;

    select count(*)
    into v_active_count
    from public.activities a
    where a.project_id = new.project_id
      and a.id in (
          new.predecessor_id,
          new.successor_id
      )
      and a.is_deleted = false;

    if v_active_count <> 2 then
        raise exception
            'Dependencies require two active activities in the same project'
            using errcode = '23514';
    end if;

    with recursive reachable as (
        select new.successor_id as activity_id

        union

        select d.successor_id
        from public.activity_dependencies d
        join reachable r
            on d.predecessor_id = r.activity_id
        where d.project_id = new.project_id
          and d.is_active = true
          and d.id <> new.id
    )
    select exists (
        select 1
        from reachable
        where activity_id = new.predecessor_id
    )
    into v_cycle_exists;

    if v_cycle_exists then
        raise exception
            'Circular activity dependency is not allowed'
            using errcode = '23514';
    end if;

    return new;
end;
$$;


ALTER FUNCTION "private"."validate_activity_dependency"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_activity_hierarchy"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
    v_parent_deleted boolean;
    v_cycle_exists boolean;
begin
    perform private.lock_project_structure(
        new.project_id
    );

    if tg_op = 'UPDATE' then

        if new.id is distinct from old.id
           or new.project_id
              is distinct from old.project_id
        then
            raise exception
                'Activity identity and project cannot change'
                using errcode = '23514';
        end if;

    end if;

    -- Soft deletion is handled separately.

    if new.is_deleted then
        return new;
    end if;

    if not exists (
        select 1
        from public.projects p
        where p.id = new.project_id
          and p.is_deleted = false
    ) then
        raise exception
            'Activity requires an active project'
            using errcode = '23514';
    end if;

    if new.parent_id is null then
        return new;
    end if;

    if new.parent_id = new.id then
        raise exception
            'An activity cannot be its own parent'
            using errcode = '23514';
    end if;

    select a.is_deleted
    into v_parent_deleted
    from public.activities a
    where a.id = new.parent_id
      and a.project_id = new.project_id;

    if not found then
        raise exception
            'Parent activity must belong to the same project'
            using errcode = '23514';
    end if;

    if v_parent_deleted then
        raise exception
            'Cannot assign an activity to a deleted parent'
            using errcode = '23514';
    end if;

    with recursive ancestors as (
        select
            a.id,
            a.parent_id
        from public.activities a
        where a.id = new.parent_id
          and a.project_id = new.project_id

        union

        select
            p.id,
            p.parent_id
        from public.activities p
        join ancestors an
            on p.id = an.parent_id
        where p.project_id = new.project_id
    )
    select exists (
        select 1
        from ancestors
        where id = new.id
    )
    into v_cycle_exists;

    if v_cycle_exists then
        raise exception
            'Circular activity hierarchy is not allowed'
            using errcode = '23514';
    end if;

    return new;
end;
$$;


ALTER FUNCTION "private"."validate_activity_hierarchy"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_actual_dates"("p_actual_start_date" "date", "p_actual_completion_date" "date") RETURNS "void"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare
    v_today date :=
        private.application_today();
begin
    if p_actual_start_date is not null
       and p_actual_start_date > v_today
    then
        raise exception
            'Actual start date cannot be in the future'
            using errcode = '22023';
    end if;

    if p_actual_completion_date is not null
       and p_actual_completion_date > v_today
    then
        raise exception
            'Actual completion date cannot be in the future'
            using errcode = '22023';
    end if;

    if p_actual_start_date is not null
       and p_actual_completion_date is not null
       and p_actual_completion_date <
           p_actual_start_date
    then
        raise exception
            'Actual completion date cannot precede actual start date'
            using errcode = '22023';
    end if;
end;
$$;


ALTER FUNCTION "private"."validate_actual_dates"("p_actual_start_date" "date", "p_actual_completion_date" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_baseline_insert"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
    v_expected_date date;
begin
    if new.activity_id is null then

        select
            case new.date_type
                when 'planned_start'
                    then p.planned_start_date
                when 'planned_completion'
                    then p.planned_completion_date
            end
        into v_expected_date
        from public.projects p
        where p.id = new.project_id;

    else

        select a.planned_completion_date
        into v_expected_date
        from public.activities a
        where a.id = new.activity_id
          and a.project_id = new.project_id;

    end if;

    if v_expected_date is null
       or new.planned_date
          is distinct from v_expected_date
    then
        raise exception
            'Baseline must match the original planned date'
            using errcode = '23514';
    end if;

    new.locked_at := clock_timestamp();

    return new;
end;
$$;


ALTER FUNCTION "private"."validate_baseline_insert"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_progress"("p_progress" numeric) RETURNS numeric
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
begin
    if p_progress is null
       or p_progress < 0
       or p_progress > 100
    then
        raise exception
            'Progress must be between 0 and 100'
            using errcode = '22023';
    end if;

    return round(p_progress, 2);
end;
$$;


ALTER FUNCTION "private"."validate_progress"("p_progress" numeric) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."write_audit_log"("p_project_id" "uuid", "p_entity_type" "public"."audit_entity_type", "p_entity_id" "uuid", "p_entity_name" "text", "p_action_type" "public"."audit_action_type", "p_before_data" "jsonb", "p_after_data" "jsonb", "p_hierarchy_path" "text" DEFAULT NULL::"text", "p_original_planned_dates" "jsonb" DEFAULT NULL::"jsonb", "p_reason" "text" DEFAULT NULL::"text") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "private"."write_audit_log"("p_project_id" "uuid", "p_entity_type" "public"."audit_entity_type", "p_entity_id" "uuid", "p_entity_name" "text", "p_action_type" "public"."audit_action_type", "p_before_data" "jsonb", "p_after_data" "jsonb", "p_hierarchy_path" "text", "p_original_planned_dates" "jsonb", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_activity_progress"("p_project_id" "uuid", "p_activity_id" "uuid") RETURNS numeric
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
    perform private.require_active_user();

    if not private.can_access_project(
        p_project_id
    ) then
        raise exception
            'Project access denied'
            using errcode = '42501';
    end if;

    perform private.require_active_activity(
        p_project_id,
        p_activity_id
    );

    return private.calculate_activity_progress(
        p_project_id,
        p_activity_id
    );
end;
$$;


ALTER FUNCTION "public"."get_activity_progress"("p_project_id" "uuid", "p_activity_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_project_progress"("p_project_id" "uuid") RETURNS numeric
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
    perform private.require_active_user();

    if not private.can_access_project(
        p_project_id
    ) then
        raise exception
            'Project access denied'
            using errcode = '42501';
    end if;

    return private.calculate_project_progress(
        p_project_id
    );
end;
$$;


ALTER FUNCTION "public"."get_project_progress"("p_project_id" "uuid") OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."activity_dependencies" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "project_id" "uuid" NOT NULL,
    "predecessor_id" "uuid" NOT NULL,
    "successor_id" "uuid" NOT NULL,
    "dependency_type" "public"."dependency_type" DEFAULT 'finish_to_start'::"public"."dependency_type" NOT NULL,
    "lag_days" integer DEFAULT 0 NOT NULL,
    "is_active" boolean DEFAULT true NOT NULL,
    "created_by" "uuid" NOT NULL,
    "updated_by" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "removed_at" timestamp with time zone,
    "removed_by" "uuid",
    CONSTRAINT "dependencies_no_self_reference" CHECK (("predecessor_id" <> "successor_id")),
    CONSTRAINT "dependencies_valid_removal" CHECK (((("is_active" = true) AND ("removed_at" IS NULL) AND ("removed_by" IS NULL)) OR (("is_active" = false) AND ("removed_at" IS NOT NULL) AND ("removed_by" IS NOT NULL))))
);


ALTER TABLE "public"."activity_dependencies" OWNER TO "postgres";


COMMENT ON TABLE "public"."activity_dependencies" IS 'Optional scheduling relationships between activities in the same project.';



CREATE TABLE IF NOT EXISTS "public"."attachments" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "project_id" "uuid" NOT NULL,
    "activity_id" "uuid",
    "original_file_name" "text" NOT NULL,
    "storage_bucket" "text" DEFAULT 'project-attachments'::"text" NOT NULL,
    "storage_path" "text" NOT NULL,
    "mime_type" "text" NOT NULL,
    "file_size_bytes" bigint NOT NULL,
    "description" "text",
    "uploaded_by" "uuid" NOT NULL,
    "uploaded_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "is_deleted" boolean DEFAULT false NOT NULL,
    "deleted_at" timestamp with time zone,
    "deleted_by" "uuid",
    "deletion_reason" "text",
    CONSTRAINT "attachments_valid_bucket" CHECK (("storage_bucket" = 'project-attachments'::"text")),
    CONSTRAINT "attachments_valid_deletion" CHECK (((("is_deleted" = false) AND ("deleted_at" IS NULL) AND ("deleted_by" IS NULL) AND ("deletion_reason" IS NULL)) OR (("is_deleted" = true) AND ("deleted_at" IS NOT NULL) AND ("deleted_by" IS NOT NULL) AND ("deletion_reason" IS NOT NULL) AND ("char_length"("btrim"("deletion_reason")) > 0)))),
    CONSTRAINT "attachments_valid_name" CHECK (("char_length"("btrim"("original_file_name")) > 0)),
    CONSTRAINT "attachments_valid_path" CHECK (((("activity_id" IS NULL) AND ("storage_path" = ((("project_id")::"text" || '/general/'::"text") || ("id")::"text"))) OR (("activity_id" IS NOT NULL) AND ("storage_path" = ((((("project_id")::"text" || '/activities/'::"text") || ("activity_id")::"text") || '/'::"text") || ("id")::"text"))))),
    CONSTRAINT "attachments_valid_size" CHECK (("file_size_bytes" > 0))
);


ALTER TABLE "public"."attachments" OWNER TO "postgres";


COMMENT ON TABLE "public"."attachments" IS 'Metadata for private project and activity documents.';



CREATE TABLE IF NOT EXISTS "public"."audit_logs" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "project_id" "uuid" NOT NULL,
    "project_name" "text" NOT NULL,
    "entity_type" "public"."audit_entity_type" NOT NULL,
    "entity_id" "uuid" NOT NULL,
    "entity_name" "text" NOT NULL,
    "hierarchy_path" "text",
    "action_type" "public"."audit_action_type" NOT NULL,
    "changed_fields" "text"[] DEFAULT ARRAY[]::"text"[] NOT NULL,
    "before_data" "jsonb",
    "after_data" "jsonb",
    "original_planned_dates" "jsonb",
    "reason" "text",
    "performed_by" "uuid" NOT NULL,
    "performed_by_name" "text" NOT NULL,
    "performed_by_role" "public"."user_role" NOT NULL,
    "performed_at" timestamp with time zone DEFAULT "clock_timestamp"() NOT NULL,
    "transaction_id" bigint DEFAULT "txid_current"() NOT NULL,
    CONSTRAINT "audit_logs_valid_snapshot" CHECK ((("before_data" IS NOT NULL) OR ("after_data" IS NOT NULL)))
);


ALTER TABLE "public"."audit_logs" OWNER TO "postgres";


COMMENT ON TABLE "public"."audit_logs" IS 'Append-only project change history with actor information and record snapshots.';



CREATE TABLE IF NOT EXISTS "public"."custom_field_definitions" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "project_id" "uuid" NOT NULL,
    "field_key" "text" NOT NULL,
    "field_label" "text" NOT NULL,
    "description" "text",
    "field_type" "public"."custom_field_type" NOT NULL,
    "field_scope" "public"."custom_field_scope" DEFAULT 'project'::"public"."custom_field_scope" NOT NULL,
    "is_required" boolean DEFAULT false NOT NULL,
    "options" "jsonb" DEFAULT '[]'::"jsonb" NOT NULL,
    "sort_order" integer DEFAULT 0 NOT NULL,
    "is_active" boolean DEFAULT true NOT NULL,
    "created_by" "uuid" NOT NULL,
    "updated_by" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "custom_definitions_valid_key" CHECK (("field_key" ~ '^[a-z][a-z0-9_]*$'::"text")),
    CONSTRAINT "custom_definitions_valid_label" CHECK (("char_length"("btrim"("field_label")) > 0)),
    CONSTRAINT "custom_definitions_valid_options" CHECK (
CASE
    WHEN ("jsonb_typeof"("options") <> 'array'::"text") THEN false
    WHEN ("field_type" = ANY (ARRAY['select'::"public"."custom_field_type", 'multi_select'::"public"."custom_field_type"])) THEN ("jsonb_array_length"("options") > 0)
    ELSE ("jsonb_array_length"("options") = 0)
END),
    CONSTRAINT "custom_definitions_valid_order" CHECK (("sort_order" >= 0))
);


ALTER TABLE "public"."custom_field_definitions" OWNER TO "postgres";


COMMENT ON TABLE "public"."custom_field_definitions" IS 'Project-specific definitions for additional structured fields.';



CREATE TABLE IF NOT EXISTS "public"."custom_field_values" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "project_id" "uuid" NOT NULL,
    "activity_id" "uuid",
    "field_definition_id" "uuid" NOT NULL,
    "field_value" "jsonb" NOT NULL,
    "is_locked" boolean DEFAULT false NOT NULL,
    "locked_at" timestamp with time zone,
    "locked_by" "uuid",
    "created_by" "uuid" NOT NULL,
    "updated_by" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "custom_values_not_json_null" CHECK (("field_value" <> 'null'::"jsonb")),
    CONSTRAINT "custom_values_valid_lock" CHECK (((("is_locked" = false) AND ("locked_at" IS NULL) AND ("locked_by" IS NULL)) OR (("is_locked" = true) AND ("locked_at" IS NOT NULL) AND ("locked_by" IS NOT NULL))))
);


ALTER TABLE "public"."custom_field_values" OWNER TO "postgres";


COMMENT ON TABLE "public"."custom_field_values" IS 'Structured custom field values for projects and activities.';



COMMENT ON COLUMN "public"."custom_field_values"."is_locked" IS 'Permanent lock for saved planned-date custom fields.';



CREATE TABLE IF NOT EXISTS "public"."notification_dismissals" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "project_id" "uuid" NOT NULL,
    "notification_type" "public"."notification_type" NOT NULL,
    "notification_date" "date" NOT NULL,
    "dismissed_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."notification_dismissals" OWNER TO "postgres";


COMMENT ON TABLE "public"."notification_dismissals" IS 'Personal daily dismissals of project deadline notifications.';



CREATE TABLE IF NOT EXISTS "public"."planned_baselines" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "project_id" "uuid" NOT NULL,
    "activity_id" "uuid",
    "date_type" "public"."baseline_date_type" NOT NULL,
    "planned_date" "date" NOT NULL,
    "locked_by" "uuid" NOT NULL,
    "locked_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "planned_baselines_activity_date_type" CHECK ((("activity_id" IS NULL) OR ("date_type" = 'planned_completion'::"public"."baseline_date_type")))
);


ALTER TABLE "public"."planned_baselines" OWNER TO "postgres";


COMMENT ON TABLE "public"."planned_baselines" IS 'Original planned dates retained permanently for schedule accountability.';



COMMENT ON COLUMN "public"."planned_baselines"."activity_id" IS 'Null indicates a project-level baseline.';



CREATE TABLE IF NOT EXISTS "public"."profiles" (
    "id" "uuid" NOT NULL,
    "full_name" "text" NOT NULL,
    "role" "public"."user_role" NOT NULL,
    "department" "text",
    "designation" "text",
    "phone" "text",
    "avatar_path" "text",
    "is_active" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "profiles_full_name_not_empty" CHECK (("char_length"("btrim"("full_name")) > 0))
);


ALTER TABLE "public"."profiles" OWNER TO "postgres";


COMMENT ON TABLE "public"."profiles" IS 'Application profiles for authorized Project Managers and TET users.';



COMMENT ON COLUMN "public"."profiles"."role" IS 'Application role assigned through controlled account provisioning.';



COMMENT ON COLUMN "public"."profiles"."is_active" IS 'Inactive accounts must not receive application access.';



CREATE TABLE IF NOT EXISTS "public"."project_closure_details" (
    "project_id" "uuid" NOT NULL,
    "executive_summary" "text",
    "achievements" "text",
    "challenges" "text",
    "lessons_learned" "text",
    "recommendations" "text",
    "final_remarks" "text",
    "closed_by" "uuid" NOT NULL,
    "closed_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_by" "uuid" NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."project_closure_details" OWNER TO "postgres";


COMMENT ON TABLE "public"."project_closure_details" IS 'Manually recorded project closure information for completed project reports.';



CREATE TABLE IF NOT EXISTS "public"."project_members" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "project_id" "uuid" NOT NULL,
    "user_id" "uuid" NOT NULL,
    "assigned_by" "uuid" NOT NULL,
    "assigned_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "is_active" boolean DEFAULT true NOT NULL,
    "removed_at" timestamp with time zone,
    "removed_by" "uuid",
    CONSTRAINT "project_members_valid_removal" CHECK (((("is_active" = true) AND ("removed_at" IS NULL) AND ("removed_by" IS NULL)) OR (("is_active" = false) AND ("removed_at" IS NOT NULL) AND ("removed_by" IS NOT NULL))))
);


ALTER TABLE "public"."project_members" OWNER TO "postgres";


COMMENT ON TABLE "public"."project_members" IS 'Controls additional authorized user membership for each project.';



COMMENT ON COLUMN "public"."project_members"."is_active" IS 'Inactive membership must not grant project access.';



CREATE TABLE IF NOT EXISTS "public"."project_reminder_settings" (
    "project_id" "uuid" NOT NULL,
    "is_enabled" boolean DEFAULT true NOT NULL,
    "reminder_days" integer DEFAULT 7 NOT NULL,
    "notify_due_soon" boolean DEFAULT true NOT NULL,
    "notify_due_today" boolean DEFAULT true NOT NULL,
    "notify_overdue" boolean DEFAULT true NOT NULL,
    "updated_by" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "reminder_settings_valid_days" CHECK ((("reminder_days" >= 1) AND ("reminder_days" <= 365)))
);


ALTER TABLE "public"."project_reminder_settings" OWNER TO "postgres";


COMMENT ON TABLE "public"."project_reminder_settings" IS 'Project-level deadline notification configuration.';



CREATE TABLE IF NOT EXISTS "public"."user_preferences" (
    "user_id" "uuid" NOT NULL,
    "theme" "public"."theme_mode" DEFAULT 'system'::"public"."theme_mode" NOT NULL,
    "project_view" "public"."project_view_mode" DEFAULT 'grid'::"public"."project_view_mode" NOT NULL,
    "sidebar_collapsed" boolean DEFAULT false NOT NULL,
    "deadline_popups_enabled" boolean DEFAULT true NOT NULL,
    "reduced_motion" boolean DEFAULT false NOT NULL,
    "page_size" integer DEFAULT 12 NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "user_preferences_valid_page_size" CHECK (("page_size" = ANY (ARRAY[12, 24, 48])))
);


ALTER TABLE "public"."user_preferences" OWNER TO "postgres";


COMMENT ON TABLE "public"."user_preferences" IS 'Personal appearance, accessibility and notification preferences.';



ALTER TABLE ONLY "public"."activities"
    ADD CONSTRAINT "activities_id_project_unique" UNIQUE ("id", "project_id");



ALTER TABLE ONLY "public"."activities"
    ADD CONSTRAINT "activities_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."activity_dependencies"
    ADD CONSTRAINT "activity_dependencies_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."attachments"
    ADD CONSTRAINT "attachments_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."attachments"
    ADD CONSTRAINT "attachments_unique_storage_path" UNIQUE ("storage_bucket", "storage_path");



ALTER TABLE ONLY "public"."audit_logs"
    ADD CONSTRAINT "audit_logs_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."custom_field_definitions"
    ADD CONSTRAINT "custom_definitions_id_project_unique" UNIQUE ("id", "project_id");



ALTER TABLE ONLY "public"."custom_field_definitions"
    ADD CONSTRAINT "custom_definitions_unique_key" UNIQUE ("project_id", "field_key");



ALTER TABLE ONLY "public"."custom_field_definitions"
    ADD CONSTRAINT "custom_field_definitions_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."custom_field_values"
    ADD CONSTRAINT "custom_field_values_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."notification_dismissals"
    ADD CONSTRAINT "notification_dismissals_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."notification_dismissals"
    ADD CONSTRAINT "notification_dismissals_unique" UNIQUE ("user_id", "project_id", "notification_type", "notification_date");



ALTER TABLE ONLY "public"."planned_baselines"
    ADD CONSTRAINT "planned_baselines_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."project_closure_details"
    ADD CONSTRAINT "project_closure_details_pkey" PRIMARY KEY ("project_id");



ALTER TABLE ONLY "public"."project_members"
    ADD CONSTRAINT "project_members_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."project_members"
    ADD CONSTRAINT "project_members_unique_user" UNIQUE ("project_id", "user_id");



ALTER TABLE ONLY "public"."project_reminder_settings"
    ADD CONSTRAINT "project_reminder_settings_pkey" PRIMARY KEY ("project_id");



ALTER TABLE ONLY "public"."projects"
    ADD CONSTRAINT "projects_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."projects"
    ADD CONSTRAINT "projects_project_code_key" UNIQUE ("project_code");



ALTER TABLE ONLY "public"."user_preferences"
    ADD CONSTRAINT "user_preferences_pkey" PRIMARY KEY ("user_id");



CREATE INDEX "activities_active_deadline_idx" ON "public"."activities" USING "btree" ("project_id", "planned_completion_date") WHERE (("is_deleted" = false) AND ("status" <> ALL (ARRAY['completed'::"public"."activity_status", 'cancelled'::"public"."activity_status"])));



CREATE INDEX "activities_active_status_idx" ON "public"."activities" USING "btree" ("project_id", "status") WHERE ("is_deleted" = false);



CREATE INDEX "activities_active_tree_idx" ON "public"."activities" USING "btree" ("project_id", "parent_id", "sort_order", "id") WHERE ("is_deleted" = false);



CREATE INDEX "activities_deleted_at_idx" ON "public"."activities" USING "btree" ("project_id", "deleted_at" DESC) WHERE ("is_deleted" = true);



CREATE INDEX "activities_owner_idx" ON "public"."activities" USING "btree" ("owner_id");



CREATE INDEX "activities_parent_fk_idx" ON "public"."activities" USING "btree" ("parent_id", "project_id");



CREATE INDEX "activities_project_idx" ON "public"."activities" USING "btree" ("project_id");



CREATE INDEX "attachments_active_activity_idx" ON "public"."attachments" USING "btree" ("activity_id") WHERE ("is_deleted" = false);



CREATE INDEX "attachments_active_project_idx" ON "public"."attachments" USING "btree" ("project_id") WHERE ("is_deleted" = false);



CREATE INDEX "attachments_uploaded_by_idx" ON "public"."attachments" USING "btree" ("uploaded_by");



CREATE INDEX "audit_logs_action_idx" ON "public"."audit_logs" USING "btree" ("action_type", "performed_at" DESC);



CREATE INDEX "audit_logs_actor_idx" ON "public"."audit_logs" USING "btree" ("performed_by", "performed_at" DESC);



CREATE INDEX "audit_logs_date_idx" ON "public"."audit_logs" USING "btree" ("performed_at" DESC);



CREATE INDEX "audit_logs_entity_idx" ON "public"."audit_logs" USING "btree" ("entity_type", "entity_id", "performed_at" DESC);



CREATE INDEX "audit_logs_project_date_idx" ON "public"."audit_logs" USING "btree" ("project_id", "performed_at" DESC);



CREATE INDEX "audit_logs_transaction_idx" ON "public"."audit_logs" USING "btree" ("transaction_id");



CREATE INDEX "custom_definitions_active_project_idx" ON "public"."custom_field_definitions" USING "btree" ("project_id", "sort_order") WHERE ("is_active" = true);



CREATE UNIQUE INDEX "custom_values_activity_unique_idx" ON "public"."custom_field_values" USING "btree" ("activity_id", "field_definition_id") WHERE ("activity_id" IS NOT NULL);



CREATE INDEX "custom_values_definition_idx" ON "public"."custom_field_values" USING "btree" ("field_definition_id");



CREATE INDEX "custom_values_project_idx" ON "public"."custom_field_values" USING "btree" ("project_id");



CREATE UNIQUE INDEX "custom_values_project_unique_idx" ON "public"."custom_field_values" USING "btree" ("project_id", "field_definition_id") WHERE ("activity_id" IS NULL);



CREATE UNIQUE INDEX "dependencies_active_pair_idx" ON "public"."activity_dependencies" USING "btree" ("predecessor_id", "successor_id", "dependency_type") WHERE ("is_active" = true);



CREATE INDEX "dependencies_predecessor_idx" ON "public"."activity_dependencies" USING "btree" ("predecessor_id");



CREATE INDEX "dependencies_project_idx" ON "public"."activity_dependencies" USING "btree" ("project_id");



CREATE INDEX "dependencies_successor_idx" ON "public"."activity_dependencies" USING "btree" ("successor_id");



CREATE INDEX "notification_dismissals_project_idx" ON "public"."notification_dismissals" USING "btree" ("project_id");



CREATE INDEX "notification_dismissals_user_date_idx" ON "public"."notification_dismissals" USING "btree" ("user_id", "notification_date" DESC);



CREATE UNIQUE INDEX "planned_baselines_activity_unique_idx" ON "public"."planned_baselines" USING "btree" ("activity_id", "date_type") WHERE ("activity_id" IS NOT NULL);



CREATE INDEX "planned_baselines_project_idx" ON "public"."planned_baselines" USING "btree" ("project_id");



CREATE UNIQUE INDEX "planned_baselines_project_unique_idx" ON "public"."planned_baselines" USING "btree" ("project_id", "date_type") WHERE ("activity_id" IS NULL);



CREATE INDEX "profiles_active_role_idx" ON "public"."profiles" USING "btree" ("role") WHERE ("is_active" = true);



CREATE INDEX "project_closure_closed_by_idx" ON "public"."project_closure_details" USING "btree" ("closed_by");



CREATE INDEX "project_members_active_user_idx" ON "public"."project_members" USING "btree" ("user_id", "project_id") WHERE ("is_active" = true);



CREATE INDEX "project_reminders_enabled_idx" ON "public"."project_reminder_settings" USING "btree" ("reminder_days", "project_id") WHERE ("is_enabled" = true);



CREATE INDEX "projects_active_deadline_idx" ON "public"."projects" USING "btree" ("planned_completion_date") WHERE (("is_deleted" = false) AND ("status" <> ALL (ARRAY['completed'::"public"."project_status", 'cancelled'::"public"."project_status"])));



CREATE INDEX "projects_active_department_idx" ON "public"."projects" USING "btree" ("department") WHERE ("is_deleted" = false);



CREATE INDEX "projects_active_status_idx" ON "public"."projects" USING "btree" ("status") WHERE ("is_deleted" = false);



CREATE INDEX "projects_active_updated_idx" ON "public"."projects" USING "btree" ("updated_at" DESC) WHERE ("is_deleted" = false);



CREATE INDEX "projects_deleted_at_idx" ON "public"."projects" USING "btree" ("deleted_at" DESC) WHERE ("is_deleted" = true);



CREATE INDEX "projects_manager_idx" ON "public"."projects" USING "btree" ("project_manager_id");



CREATE OR REPLACE TRIGGER "trg_05_populate_audit_context" BEFORE INSERT ON "public"."audit_logs" FOR EACH ROW EXECUTE FUNCTION "private"."populate_audit_context"();



CREATE OR REPLACE TRIGGER "trg_05_protect_activity_creator" BEFORE UPDATE ON "public"."activities" FOR EACH ROW EXECUTE FUNCTION "private"."protect_activity_creator"();



CREATE OR REPLACE TRIGGER "trg_05_protect_deleted_record" BEFORE UPDATE ON "public"."activities" FOR EACH ROW EXECUTE FUNCTION "private"."protect_deleted_record"();



CREATE OR REPLACE TRIGGER "trg_05_protect_deleted_record" BEFORE UPDATE ON "public"."attachments" FOR EACH ROW EXECUTE FUNCTION "private"."protect_deleted_record"();



CREATE OR REPLACE TRIGGER "trg_05_protect_deleted_record" BEFORE UPDATE ON "public"."projects" FOR EACH ROW EXECUTE FUNCTION "private"."protect_deleted_record"();



CREATE OR REPLACE TRIGGER "trg_05_protect_project_identity" BEFORE UPDATE ON "public"."projects" FOR EACH ROW EXECUTE FUNCTION "private"."protect_project_identity"();



CREATE OR REPLACE TRIGGER "trg_10_activity_planned_dates" BEFORE UPDATE ON "public"."activities" FOR EACH ROW EXECUTE FUNCTION "private"."protect_activity_planned_dates"();



CREATE OR REPLACE TRIGGER "trg_10_audit_activity" AFTER INSERT OR UPDATE ON "public"."activities" FOR EACH ROW EXECUTE FUNCTION "private"."audit_activity_changes"();



CREATE OR REPLACE TRIGGER "trg_10_audit_baseline" AFTER INSERT ON "public"."planned_baselines" FOR EACH ROW EXECUTE FUNCTION "private"."audit_baseline_creation"();



CREATE OR REPLACE TRIGGER "trg_10_audit_project" AFTER INSERT OR UPDATE ON "public"."projects" FOR EACH ROW EXECUTE FUNCTION "private"."audit_project_changes"();



CREATE OR REPLACE TRIGGER "trg_10_audit_supporting_record" AFTER INSERT OR DELETE OR UPDATE ON "public"."activity_dependencies" FOR EACH ROW EXECUTE FUNCTION "private"."audit_supporting_record"();



CREATE OR REPLACE TRIGGER "trg_10_audit_supporting_record" AFTER INSERT OR DELETE OR UPDATE ON "public"."attachments" FOR EACH ROW EXECUTE FUNCTION "private"."audit_supporting_record"();



CREATE OR REPLACE TRIGGER "trg_10_audit_supporting_record" AFTER INSERT OR DELETE OR UPDATE ON "public"."custom_field_definitions" FOR EACH ROW EXECUTE FUNCTION "private"."audit_supporting_record"();



CREATE OR REPLACE TRIGGER "trg_10_audit_supporting_record" AFTER INSERT OR DELETE OR UPDATE ON "public"."custom_field_values" FOR EACH ROW EXECUTE FUNCTION "private"."audit_supporting_record"();



CREATE OR REPLACE TRIGGER "trg_10_audit_supporting_record" AFTER INSERT OR DELETE OR UPDATE ON "public"."project_closure_details" FOR EACH ROW EXECUTE FUNCTION "private"."audit_supporting_record"();



CREATE OR REPLACE TRIGGER "trg_10_audit_supporting_record" AFTER INSERT OR DELETE OR UPDATE ON "public"."project_members" FOR EACH ROW EXECUTE FUNCTION "private"."audit_supporting_record"();



CREATE OR REPLACE TRIGGER "trg_10_audit_supporting_record" AFTER INSERT OR DELETE OR UPDATE ON "public"."project_reminder_settings" FOR EACH ROW EXECUTE FUNCTION "private"."audit_supporting_record"();



CREATE OR REPLACE TRIGGER "trg_10_prevent_hard_delete" BEFORE DELETE ON "public"."activities" FOR EACH ROW EXECUTE FUNCTION "private"."prevent_destructive_operation"();



CREATE OR REPLACE TRIGGER "trg_10_prevent_hard_delete" BEFORE DELETE ON "public"."activity_dependencies" FOR EACH ROW EXECUTE FUNCTION "private"."prevent_destructive_operation"();



CREATE OR REPLACE TRIGGER "trg_10_prevent_hard_delete" BEFORE DELETE ON "public"."attachments" FOR EACH ROW EXECUTE FUNCTION "private"."prevent_destructive_operation"();



CREATE OR REPLACE TRIGGER "trg_10_prevent_hard_delete" BEFORE DELETE ON "public"."project_members" FOR EACH ROW EXECUTE FUNCTION "private"."prevent_destructive_operation"();



CREATE OR REPLACE TRIGGER "trg_10_prevent_hard_delete" BEFORE DELETE ON "public"."projects" FOR EACH ROW EXECUTE FUNCTION "private"."prevent_destructive_operation"();



CREATE OR REPLACE TRIGGER "trg_10_prevent_truncate" BEFORE TRUNCATE ON "public"."activities" FOR EACH STATEMENT EXECUTE FUNCTION "private"."prevent_destructive_operation"();



CREATE OR REPLACE TRIGGER "trg_10_prevent_truncate" BEFORE TRUNCATE ON "public"."activity_dependencies" FOR EACH STATEMENT EXECUTE FUNCTION "private"."prevent_destructive_operation"();



CREATE OR REPLACE TRIGGER "trg_10_prevent_truncate" BEFORE TRUNCATE ON "public"."attachments" FOR EACH STATEMENT EXECUTE FUNCTION "private"."prevent_destructive_operation"();



CREATE OR REPLACE TRIGGER "trg_10_prevent_truncate" BEFORE TRUNCATE ON "public"."project_members" FOR EACH STATEMENT EXECUTE FUNCTION "private"."prevent_destructive_operation"();



CREATE OR REPLACE TRIGGER "trg_10_prevent_truncate" BEFORE TRUNCATE ON "public"."projects" FOR EACH STATEMENT EXECUTE FUNCTION "private"."prevent_destructive_operation"();



CREATE OR REPLACE TRIGGER "trg_10_project_planned_dates" BEFORE UPDATE ON "public"."projects" FOR EACH ROW EXECUTE FUNCTION "private"."protect_project_planned_dates"();



CREATE OR REPLACE TRIGGER "trg_10_protect_audit_records" BEFORE DELETE OR UPDATE ON "public"."audit_logs" FOR EACH ROW EXECUTE FUNCTION "private"."prevent_destructive_operation"();



CREATE OR REPLACE TRIGGER "trg_10_protect_audit_truncate" BEFORE TRUNCATE ON "public"."audit_logs" FOR EACH STATEMENT EXECUTE FUNCTION "private"."prevent_destructive_operation"();



CREATE OR REPLACE TRIGGER "trg_10_protect_baseline_truncate" BEFORE TRUNCATE ON "public"."planned_baselines" FOR EACH STATEMENT EXECUTE FUNCTION "private"."protect_baseline_records"();



CREATE OR REPLACE TRIGGER "trg_10_protect_baselines" BEFORE DELETE OR UPDATE ON "public"."planned_baselines" FOR EACH ROW EXECUTE FUNCTION "private"."protect_baseline_records"();



CREATE OR REPLACE TRIGGER "trg_10_protect_custom_definition" BEFORE DELETE OR UPDATE ON "public"."custom_field_definitions" FOR EACH ROW EXECUTE FUNCTION "private"."protect_custom_field_definition"();



CREATE OR REPLACE TRIGGER "trg_10_protect_custom_value" BEFORE INSERT OR DELETE OR UPDATE ON "public"."custom_field_values" FOR EACH ROW EXECUTE FUNCTION "private"."protect_custom_field_value"();



CREATE OR REPLACE TRIGGER "trg_10_protect_custom_values_truncate" BEFORE TRUNCATE ON "public"."custom_field_values" FOR EACH STATEMENT EXECUTE FUNCTION "private"."protect_baseline_records"();



CREATE OR REPLACE TRIGGER "trg_10_validate_baseline" BEFORE INSERT ON "public"."planned_baselines" FOR EACH ROW EXECUTE FUNCTION "private"."validate_baseline_insert"();



CREATE OR REPLACE TRIGGER "trg_20_create_activity_baseline" AFTER INSERT ON "public"."activities" FOR EACH ROW EXECUTE FUNCTION "private"."create_activity_baseline"();



CREATE OR REPLACE TRIGGER "trg_20_create_project_baselines" AFTER INSERT ON "public"."projects" FOR EACH ROW EXECUTE FUNCTION "private"."create_project_baselines"();



CREATE OR REPLACE TRIGGER "trg_20_validate_activity_hierarchy" BEFORE INSERT OR UPDATE ON "public"."activities" FOR EACH ROW EXECUTE FUNCTION "private"."validate_activity_hierarchy"();



CREATE OR REPLACE TRIGGER "trg_20_validate_dependency" BEFORE INSERT OR UPDATE ON "public"."activity_dependencies" FOR EACH ROW EXECUTE FUNCTION "private"."validate_activity_dependency"();



CREATE OR REPLACE TRIGGER "trg_90_closure_timestamp" BEFORE INSERT OR UPDATE ON "public"."project_closure_details" FOR EACH ROW EXECUTE FUNCTION "private"."set_updated_at"();



CREATE OR REPLACE TRIGGER "trg_90_record_timestamps" BEFORE INSERT OR UPDATE ON "public"."activities" FOR EACH ROW EXECUTE FUNCTION "private"."set_record_timestamps"();



CREATE OR REPLACE TRIGGER "trg_90_record_timestamps" BEFORE INSERT OR UPDATE ON "public"."activity_dependencies" FOR EACH ROW EXECUTE FUNCTION "private"."set_record_timestamps"();



CREATE OR REPLACE TRIGGER "trg_90_record_timestamps" BEFORE INSERT OR UPDATE ON "public"."custom_field_definitions" FOR EACH ROW EXECUTE FUNCTION "private"."set_record_timestamps"();



CREATE OR REPLACE TRIGGER "trg_90_record_timestamps" BEFORE INSERT OR UPDATE ON "public"."custom_field_values" FOR EACH ROW EXECUTE FUNCTION "private"."set_record_timestamps"();



CREATE OR REPLACE TRIGGER "trg_90_record_timestamps" BEFORE INSERT OR UPDATE ON "public"."profiles" FOR EACH ROW EXECUTE FUNCTION "private"."set_record_timestamps"();



CREATE OR REPLACE TRIGGER "trg_90_record_timestamps" BEFORE INSERT OR UPDATE ON "public"."project_reminder_settings" FOR EACH ROW EXECUTE FUNCTION "private"."set_record_timestamps"();



CREATE OR REPLACE TRIGGER "trg_90_record_timestamps" BEFORE INSERT OR UPDATE ON "public"."projects" FOR EACH ROW EXECUTE FUNCTION "private"."set_record_timestamps"();



CREATE OR REPLACE TRIGGER "trg_90_record_timestamps" BEFORE INSERT OR UPDATE ON "public"."user_preferences" FOR EACH ROW EXECUTE FUNCTION "private"."set_record_timestamps"();



ALTER TABLE ONLY "public"."activities"
    ADD CONSTRAINT "activities_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."activities"
    ADD CONSTRAINT "activities_deleted_by_fkey" FOREIGN KEY ("deleted_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."activities"
    ADD CONSTRAINT "activities_owner_id_fkey" FOREIGN KEY ("owner_id") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."activities"
    ADD CONSTRAINT "activities_parent_project_fk" FOREIGN KEY ("parent_id", "project_id") REFERENCES "public"."activities"("id", "project_id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."activities"
    ADD CONSTRAINT "activities_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."activities"
    ADD CONSTRAINT "activities_updated_by_fkey" FOREIGN KEY ("updated_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."activity_dependencies"
    ADD CONSTRAINT "activity_dependencies_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."activity_dependencies"
    ADD CONSTRAINT "activity_dependencies_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."activity_dependencies"
    ADD CONSTRAINT "activity_dependencies_removed_by_fkey" FOREIGN KEY ("removed_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."activity_dependencies"
    ADD CONSTRAINT "activity_dependencies_updated_by_fkey" FOREIGN KEY ("updated_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."attachments"
    ADD CONSTRAINT "attachments_activity_fk" FOREIGN KEY ("activity_id", "project_id") REFERENCES "public"."activities"("id", "project_id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."attachments"
    ADD CONSTRAINT "attachments_deleted_by_fkey" FOREIGN KEY ("deleted_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."attachments"
    ADD CONSTRAINT "attachments_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."attachments"
    ADD CONSTRAINT "attachments_uploaded_by_fkey" FOREIGN KEY ("uploaded_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."audit_logs"
    ADD CONSTRAINT "audit_logs_performed_by_fkey" FOREIGN KEY ("performed_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."audit_logs"
    ADD CONSTRAINT "audit_logs_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."custom_field_definitions"
    ADD CONSTRAINT "custom_field_definitions_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."custom_field_definitions"
    ADD CONSTRAINT "custom_field_definitions_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."custom_field_definitions"
    ADD CONSTRAINT "custom_field_definitions_updated_by_fkey" FOREIGN KEY ("updated_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."custom_field_values"
    ADD CONSTRAINT "custom_field_values_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."custom_field_values"
    ADD CONSTRAINT "custom_field_values_locked_by_fkey" FOREIGN KEY ("locked_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."custom_field_values"
    ADD CONSTRAINT "custom_field_values_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."custom_field_values"
    ADD CONSTRAINT "custom_field_values_updated_by_fkey" FOREIGN KEY ("updated_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."custom_field_values"
    ADD CONSTRAINT "custom_values_activity_fk" FOREIGN KEY ("activity_id", "project_id") REFERENCES "public"."activities"("id", "project_id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."custom_field_values"
    ADD CONSTRAINT "custom_values_definition_fk" FOREIGN KEY ("field_definition_id", "project_id") REFERENCES "public"."custom_field_definitions"("id", "project_id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."activity_dependencies"
    ADD CONSTRAINT "dependencies_predecessor_fk" FOREIGN KEY ("predecessor_id", "project_id") REFERENCES "public"."activities"("id", "project_id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."activity_dependencies"
    ADD CONSTRAINT "dependencies_successor_fk" FOREIGN KEY ("successor_id", "project_id") REFERENCES "public"."activities"("id", "project_id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."notification_dismissals"
    ADD CONSTRAINT "notification_dismissals_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."notification_dismissals"
    ADD CONSTRAINT "notification_dismissals_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."planned_baselines"
    ADD CONSTRAINT "planned_baselines_activity_fk" FOREIGN KEY ("activity_id", "project_id") REFERENCES "public"."activities"("id", "project_id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."planned_baselines"
    ADD CONSTRAINT "planned_baselines_locked_by_fkey" FOREIGN KEY ("locked_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."planned_baselines"
    ADD CONSTRAINT "planned_baselines_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_id_fkey" FOREIGN KEY ("id") REFERENCES "auth"."users"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."project_closure_details"
    ADD CONSTRAINT "project_closure_details_closed_by_fkey" FOREIGN KEY ("closed_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."project_closure_details"
    ADD CONSTRAINT "project_closure_details_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."project_closure_details"
    ADD CONSTRAINT "project_closure_details_updated_by_fkey" FOREIGN KEY ("updated_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."project_members"
    ADD CONSTRAINT "project_members_assigned_by_fkey" FOREIGN KEY ("assigned_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."project_members"
    ADD CONSTRAINT "project_members_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."project_members"
    ADD CONSTRAINT "project_members_removed_by_fkey" FOREIGN KEY ("removed_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."project_members"
    ADD CONSTRAINT "project_members_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."project_reminder_settings"
    ADD CONSTRAINT "project_reminder_settings_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."project_reminder_settings"
    ADD CONSTRAINT "project_reminder_settings_updated_by_fkey" FOREIGN KEY ("updated_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."projects"
    ADD CONSTRAINT "projects_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."projects"
    ADD CONSTRAINT "projects_deleted_by_fkey" FOREIGN KEY ("deleted_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."projects"
    ADD CONSTRAINT "projects_project_manager_id_fkey" FOREIGN KEY ("project_manager_id") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."projects"
    ADD CONSTRAINT "projects_updated_by_fkey" FOREIGN KEY ("updated_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."user_preferences"
    ADD CONSTRAINT "user_preferences_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE "public"."activities" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."activity_dependencies" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."attachments" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."audit_logs" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."custom_field_definitions" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."custom_field_values" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."notification_dismissals" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."planned_baselines" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."profiles" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."project_closure_details" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."project_members" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."project_reminder_settings" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."projects" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."user_preferences" ENABLE ROW LEVEL SECURITY;


GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role";



REVOKE ALL ON FUNCTION "private"."application_today"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."audit_activity_changes"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."audit_baseline_creation"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."audit_project_changes"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."audit_supporting_record"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."begin_project_mutation"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."calculate_activity_progress"("p_project_id" "uuid", "p_activity_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."calculate_days_remaining"("p_planned_completion_date" "date") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."calculate_portfolio_progress"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."calculate_project_progress"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."calculate_schedule_health"("p_status" "text", "p_planned_completion_date" "date", "p_reminder_days" integer, "p_today" "date") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."can_access_project"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."can_manage_project"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."create_activity_baseline"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."create_project_baselines"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."current_user_role"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_activity_hierarchy_path"("p_activity_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_activity_schedule_health"("p_project_id" "uuid", "p_activity_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_audit_reason"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_changed_fields"("p_before" "jsonb", "p_after" "jsonb") FROM PUBLIC;



GRANT ALL ON TABLE "public"."activities" TO "service_role";



REVOKE ALL ON FUNCTION "private"."get_eligible_activities"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_project_leaf_activities"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_project_schedule_health"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."is_project_manager"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."lock_project_structure"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."populate_audit_context"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."prevent_destructive_operation"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_activity_creator"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_activity_planned_dates"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_baseline_records"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_custom_field_definition"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_custom_field_value"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_deleted_record"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_project_identity"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_project_planned_dates"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."require_active_activity"("p_project_id" "uuid", "p_activity_id" "uuid") FROM PUBLIC;



GRANT ALL ON TABLE "public"."projects" TO "service_role";



REVOKE ALL ON FUNCTION "private"."require_active_project"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."require_active_user"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."require_deletion_reason"("p_reason" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."require_pm_role"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."require_project_manager"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."require_record_name"("p_name" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."set_audit_reason"("p_reason" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."set_record_timestamps"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."set_updated_at"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_activity_dependency"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_activity_hierarchy"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_actual_dates"("p_actual_start_date" "date", "p_actual_completion_date" "date") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_baseline_insert"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_progress"("p_progress" numeric) FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."write_audit_log"("p_project_id" "uuid", "p_entity_type" "public"."audit_entity_type", "p_entity_id" "uuid", "p_entity_name" "text", "p_action_type" "public"."audit_action_type", "p_before_data" "jsonb", "p_after_data" "jsonb", "p_hierarchy_path" "text", "p_original_planned_dates" "jsonb", "p_reason" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."get_activity_progress"("p_project_id" "uuid", "p_activity_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_activity_progress"("p_project_id" "uuid", "p_activity_id" "uuid") TO "service_role";



REVOKE ALL ON FUNCTION "public"."get_project_progress"("p_project_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_project_progress"("p_project_id" "uuid") TO "service_role";



GRANT ALL ON TABLE "public"."activity_dependencies" TO "service_role";



GRANT ALL ON TABLE "public"."attachments" TO "service_role";



GRANT ALL ON TABLE "public"."audit_logs" TO "service_role";



GRANT ALL ON TABLE "public"."custom_field_definitions" TO "service_role";



GRANT ALL ON TABLE "public"."custom_field_values" TO "service_role";



GRANT ALL ON TABLE "public"."notification_dismissals" TO "service_role";



GRANT ALL ON TABLE "public"."planned_baselines" TO "service_role";



GRANT ALL ON TABLE "public"."profiles" TO "service_role";



GRANT ALL ON TABLE "public"."project_closure_details" TO "service_role";



GRANT ALL ON TABLE "public"."project_members" TO "service_role";



GRANT ALL ON TABLE "public"."project_reminder_settings" TO "service_role";



GRANT ALL ON TABLE "public"."user_preferences" TO "service_role";



ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "service_role";








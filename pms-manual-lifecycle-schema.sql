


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


COMMENT ON SCHEMA "private" IS 'Internal PMS database functions and supporting objects. Application roles have no direct schema access.';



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


CREATE OR REPLACE FUNCTION "private"."apply_activity_sibling_order"("p_project_id" "uuid", "p_parent_id" "uuid", "p_ordered_ids" "uuid"[], "p_user_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
    v_current_ids uuid[];
begin

    if p_ordered_ids is null then

        raise exception
            'Sibling ordering is required'
            using errcode = '22023';

    end if;

    v_current_ids :=
        private.get_activity_sibling_order(
            p_project_id,
            p_parent_id
        );

    -- Require every active sibling exactly once.

    if cardinality(p_ordered_ids)
           is distinct from cardinality(v_current_ids)

       or array_position(
           p_ordered_ids,
           null::uuid
       ) is not null

       or not (
           p_ordered_ids @> v_current_ids
           and p_ordered_ids <@ v_current_ids
       )

    then

        raise exception
            'Sibling ordering must contain every active sibling exactly once'
            using errcode = '22023';

    end if;

    -- Update only records whose position changed.

    update public.activities a

    set
        sort_order = (x.position - 1)::integer,
        updated_by = p_user_id

    from unnest(p_ordered_ids)
        with ordinality as x(activity_id, position)

    where a.id = x.activity_id
      and a.project_id = p_project_id

      and a.parent_id
          is not distinct from p_parent_id

      and a.is_deleted = false

      and a.sort_order
          is distinct from (x.position - 1)::integer;

end;
$$;


ALTER FUNCTION "private"."apply_activity_sibling_order"("p_project_id" "uuid", "p_parent_id" "uuid", "p_ordered_ids" "uuid"[], "p_user_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "private"."apply_activity_sibling_order"("p_project_id" "uuid", "p_parent_id" "uuid", "p_ordered_ids" "uuid"[], "p_user_id" "uuid") IS 'Applies contiguous zero-based ordering to a validated active sibling group.';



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


CREATE OR REPLACE FUNCTION "private"."audit_project_report_generation"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_actor uuid;

    v_after jsonb;

begin

    v_actor := private.require_active_user();


    if v_actor is distinct from new.generated_by then

        raise exception
            using
                errcode = '42501',
                message = 'Report generation actor mismatch';

    end if;


    v_after := jsonb_build_object(

        'report_id', new.id,

        'project_id', new.project_id,

        'project_code', new.project_code,

        'project_name', new.project_name,

        'report_reference', new.report_reference,

        'report_type', new.report_type,

        'report_title', new.report_title,

        'content_hash', new.content_hash,

        'content_size_bytes', new.content_size_bytes,

        'data_schema_version', new.data_schema_version,

        'generated_by', new.generated_by,

        'generated_by_name', new.generated_by_name,

        'generated_by_role', new.generated_by_role,

        'generated_at', new.generated_at,

        'generation_reason', new.generation_reason,

        'overall_progress',

            new.report_data #>
                '{summary,overall_progress}',

        'planned_completion_date',

            new.report_data #>
                '{summary,planned_completion_date}',

        'actual_completion_date',

            new.report_data #>
                '{summary,actual_completion_date}',

        'completion_variance_days',

            new.report_data #>
                '{summary,completion_variance_days}',

        'is_immutable', true

    );


    perform private.write_audit_log(

        new.project_id,

        'report',

        new.id,

        new.report_reference,

        'report_generated',

        null,

        v_after,

        null,

        jsonb_build_object(

            'planned_start_date',

                new.report_data #>
                    '{summary,planned_start_date}',

            'planned_completion_date',

                new.report_data #>
                    '{summary,planned_completion_date}'

        ),

        coalesce(

            new.generation_reason,

            'Completed project report generated'

        )

    );


    -- Confirm that the audit event was recorded.
    -- Any failure aborts the entire report transaction.

    if not exists (

        select 1

        from public.audit_logs a

        where a.project_id = new.project_id

          and a.entity_type = 'report'

          and a.entity_id = new.id

          and a.action_type = 'report_generated'

          and a.performed_by = new.generated_by

          and a.after_data ->> 'report_reference'
              = new.report_reference

          and a.after_data ->> 'content_hash'
              = new.content_hash

    ) then

        raise exception
            using
                errcode = '23514',
                message = 'Report generation audit recording failed';

    end if;


    return new;

end;
$$;


ALTER FUNCTION "private"."audit_project_report_generation"() OWNER TO "postgres";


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

SET default_tablespace = '';

SET default_table_access_method = "heap";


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



CREATE OR REPLACE FUNCTION "private"."build_attachment_response"("p_attachment" "public"."attachments") RETURNS "jsonb"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    select jsonb_build_object(

        'attachment_id', p_attachment.id,

        'project_id', p_attachment.project_id,

        'activity_id', p_attachment.activity_id,

        'original_file_name',
            p_attachment.original_file_name,

        'storage_bucket',
            p_attachment.storage_bucket,

        'storage_path',
            p_attachment.storage_path,

        'mime_type',
            p_attachment.mime_type,

        'file_size_bytes',
            p_attachment.file_size_bytes,

        'description',
            p_attachment.description,

        'uploaded_by',
            p_attachment.uploaded_by,

        'uploaded_by_name', (

            select p.full_name

            from public.profiles p

            where p.id = p_attachment.uploaded_by

        ),

        'uploaded_at',
            p_attachment.uploaded_at,

        'is_deleted',
            p_attachment.is_deleted,

        'snapshot_token',

            encode(

                sha256(

                    convert_to(
                        to_jsonb(p_attachment)::text,
                        'UTF8'
                    )

                ),

                'hex'

            ),

        'can_manage',

            private.can_manage_project(
                p_attachment.project_id
            )

    );

$$;


ALTER FUNCTION "private"."build_attachment_response"("p_attachment" "public"."attachments") OWNER TO "postgres";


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


COMMENT ON TABLE "public"."audit_logs" IS 'Append-only application Audit History. Direct application mutation is prohibited.';



CREATE OR REPLACE FUNCTION "private"."build_audit_entry_response"("p_entry" "public"."audit_logs", "p_include_details" boolean DEFAULT false) RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare

    v_result jsonb;

    v_changes jsonb;

begin

    v_result := jsonb_build_object(

        'audit_id', p_entry.id,

        'project_id', p_entry.project_id,

        'project_name', p_entry.project_name,

        'entity_type', p_entry.entity_type,

        'entity_id', p_entry.entity_id,

        'entity_name', p_entry.entity_name,

        'hierarchy_path', p_entry.hierarchy_path,

        'action_type', p_entry.action_type,

        'changed_fields',

            coalesce(
                to_jsonb(p_entry.changed_fields),
                '[]'::jsonb
            ),

        'reason', p_entry.reason,

        'performed_by', p_entry.performed_by,

        'performed_by_name',
            p_entry.performed_by_name,

        'performed_by_role',
            p_entry.performed_by_role,

        'performed_at', p_entry.performed_at,

        'transaction_id', p_entry.transaction_id,

        'is_immutable', true

    );


    if coalesce(p_include_details, false) then

        select coalesce(

            jsonb_agg(

                jsonb_build_object(

                    'field', f.field_name,

                    'before',

                        p_entry.before_data
                            -> f.field_name,

                    'after',

                        p_entry.after_data
                            -> f.field_name,

                    'before_exists',

                        coalesce(
                            p_entry.before_data
                                ? f.field_name,
                            false
                        ),

                    'after_exists',

                        coalesce(
                            p_entry.after_data
                                ? f.field_name,
                            false
                        )

                )

                order by f.field_order

            ),

            '[]'::jsonb

        )

        into v_changes

        from unnest(

            coalesce(
                p_entry.changed_fields,
                array[]::text[]
            )

        ) with ordinality

            as f(field_name, field_order);


        v_result := v_result || jsonb_build_object(

            'before_data', p_entry.before_data,

            'after_data', p_entry.after_data,

            'original_planned_dates',
                p_entry.original_planned_dates,

            'field_changes', v_changes

        );

    end if;


    return v_result;

end;
$$;


ALTER FUNCTION "private"."build_audit_entry_response"("p_entry" "public"."audit_logs", "p_include_details" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."build_complete_report_payload"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_report jsonb;

begin

    v_report :=
        private.build_completed_project_report_data(
            p_project_id
        );


    return v_report || jsonb_build_object(

        'summary',

            private.build_report_summary(
                v_report
            ),

        'graphs',

            private.build_report_graph_datasets(
                v_report
            )

    );

end;
$$;


ALTER FUNCTION "private"."build_complete_report_payload"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."build_completed_project_report_data"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project public.projects;

    v_information jsonb;
    v_team jsonb;
    v_closure jsonb;
    v_custom_fields jsonb;
    v_attachments jsonb;
    v_activities jsonb;
    v_variance jsonb;

begin

    v_project :=
        private.require_active_project(p_project_id);

    if v_project.status <> 'completed' then

        raise exception
            using
                errcode = '22023',
                message =
                    'Reports are available only for completed projects';

    end if;


    perform private.validate_formal_completion_integrity(
        p_project_id
    );


    v_information :=
        private.get_report_project_information(
            p_project_id
        );

    v_team :=
        private.get_report_team_members(
            p_project_id
        );

    v_closure :=
        private.get_report_closure_details(
            p_project_id
        );

    v_custom_fields :=
        private.get_report_custom_fields(
            p_project_id,
            null::uuid
        );

    v_attachments :=
        private.get_report_attachments(
            p_project_id,
            null::uuid
        );

    v_activities :=
        private.get_report_activity_details(
            p_project_id
        );

    v_variance :=
        private.get_schedule_variance_summary(
            p_project_id
        );


    return jsonb_build_object(

        'report_type',
            'completed_project',

        'project_id',
            p_project_id,

        'project',
            v_information,

        'team',
            v_team,

        'closure',
            v_closure,

        'custom_fields',
            v_custom_fields,

        'attachments',
            v_attachments,

        'activities',
            v_activities,

        'schedule_variance',
            v_variance,

        'metadata',

            jsonb_build_object(

                'data_schema_version', 1,

                'timezone', 'Asia/Colombo',

                'calculation_basis', 'calendar_days',

                'planned_date_source',
                    'locked_planned_baselines',

                'activity_count',
                    jsonb_array_length(v_activities),

                'activity_structure',
                    'ordered_flat_hierarchy',

                'includes_cancelled_activities', true,

                'includes_deleted_activities', false

            )

    );

end;
$$;


ALTER FUNCTION "private"."build_completed_project_report_data"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."build_custom_field_value_mutation_response"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_created" boolean, "p_changed" boolean) RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare

    v_definition public.custom_field_definitions%rowtype;

    v_value public.custom_field_values%rowtype;

begin

    perform private.validate_custom_field_target(
        p_project_id,
        p_activity_id,
        p_definition_id
    );


    v_definition :=
        private.require_custom_field_definition(
            p_project_id,
            p_definition_id,
            true
        );


    select v.*

    into strict v_value

    from public.custom_field_values v

    where v.project_id = p_project_id

      and v.field_definition_id =
          p_definition_id

      and v.activity_id
          is not distinct from p_activity_id;


    return jsonb_build_object(

        'project_id',
            p_project_id,

        'activity_id',
            p_activity_id,

        'definition_id',
            p_definition_id,

        'value_id',
            v_value.id,

        'field_key',
            v_definition.field_key,

        'field_label',
            v_definition.field_label,

        'field_type',
            v_definition.field_type,

        'field_scope',
            v_definition.field_scope,

        'is_required',
            v_definition.is_required,

        'field_value',
            v_value.field_value,

        'has_value',
            true,

        'created',
            p_created,

        'changed',
            p_changed,

        'is_locked',
            v_value.is_locked,

        'locked_at',
            v_value.locked_at,

        'locked_by',
            v_value.locked_by,

        'created_at',
            v_value.created_at,

        'created_by',
            v_value.created_by,

        'updated_at',
            v_value.updated_at,

        'updated_by',
            v_value.updated_by,

        'value_snapshot_token',

            private.get_custom_field_value_snapshot(
                p_project_id,
                p_activity_id,
                p_definition_id
            ),

        'definition_snapshot_token',

            private.get_custom_field_definition_snapshot(
                p_project_id,
                p_definition_id
            )

    );

end;
$$;


ALTER FUNCTION "private"."build_custom_field_value_mutation_response"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_created" boolean, "p_changed" boolean) OWNER TO "postgres";


COMMENT ON FUNCTION "private"."build_custom_field_value_mutation_response"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_created" boolean, "p_changed" boolean) IS 'Returns saved custom field values, lock metadata, mutation outcome and refreshed concurrency tokens.';



CREATE OR REPLACE FUNCTION "private"."build_custom_field_value_removal_response"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_removed" boolean, "p_removed_value_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare
    v_response jsonb;
begin

    v_response :=
        private.build_custom_field_value_response(
            p_project_id,
            p_activity_id,
            p_definition_id,
            true
        );

    return v_response || jsonb_build_object(

        'removed', p_removed,

        'changed', p_removed,

        'removed_value_id', p_removed_value_id,

        'value_snapshot_token',
            v_response ->> 'snapshot_token',

        'definition_snapshot_token',
            private.get_custom_field_definition_snapshot(
                p_project_id,
                p_definition_id
            )

    );

end;
$$;


ALTER FUNCTION "private"."build_custom_field_value_removal_response"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_removed" boolean, "p_removed_value_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."build_custom_field_value_response"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_can_manage" boolean) RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare

    v_definition public.custom_field_definitions%rowtype;

    v_value public.custom_field_values%rowtype;

    v_has_value boolean;
    v_is_locked boolean;
    v_is_populated boolean;

    v_attachment jsonb;
    v_snapshot_token text;

begin

    perform private.validate_custom_field_target(
        p_project_id,
        p_activity_id,
        p_definition_id
    );

    v_definition :=
        private.require_custom_field_definition(
            p_project_id,
            p_definition_id,
            true
        );


    select v.*
    into v_value

    from public.custom_field_values v

    where v.project_id = p_project_id

      and v.field_definition_id =
          p_definition_id

      and v.activity_id
          is not distinct from p_activity_id;


    v_has_value := found;

    v_is_locked := coalesce(
        v_value.is_locked,
        false
    );

    v_is_populated :=
        private.is_custom_field_value_present(
            v_value.field_value
        );


    -- Resolve file attachment information.

    if v_definition.field_type = 'file'
       and v_has_value then

        select jsonb_build_object(

            'id', a.id,

            'original_file_name',
                a.original_file_name,

            'mime_type', a.mime_type,

            'file_size_bytes',
                a.file_size_bytes,

            'uploaded_at', a.uploaded_at,

            'is_available',
                not a.is_deleted

        )

        into v_attachment

        from public.attachments a

        where a.project_id = p_project_id

          and a.activity_id
              is not distinct from p_activity_id

          and a.id =
              (v_value.field_value #>> '{}')::uuid;


        v_is_populated :=
            v_is_populated

            and coalesce(

                (v_attachment ->> 'is_available')
                    ::boolean,

                false

            );

    end if;


    -- Editing tokens are returned only to PMs.

    if p_can_manage then

        v_snapshot_token :=
            private.get_custom_field_value_snapshot(
                p_project_id,
                p_activity_id,
                p_definition_id
            );

    end if;


    return jsonb_build_object(

        'definition_id', v_definition.id,

        'project_id', p_project_id,

        'activity_id', p_activity_id,

        'field_key', v_definition.field_key,

        'field_label', v_definition.field_label,

        'description', v_definition.description,

        'field_type', v_definition.field_type,

        'field_scope', v_definition.field_scope,

        'is_required', v_definition.is_required,

        'options', v_definition.options,

        'sort_order', v_definition.sort_order,

        'is_active', v_definition.is_active,

        'value_id', v_value.id,

        'field_value', v_value.field_value,

        'has_value', v_has_value,

        'is_populated', v_is_populated,

        'is_missing_required',

            v_definition.is_required
            and not v_is_populated,

        'is_locked', v_is_locked,

        'locked_at', v_value.locked_at,

        'locked_by', v_value.locked_by,

        'value_created_at', v_value.created_at,

        'value_updated_at', v_value.updated_at,

        'attachment', v_attachment,

        'can_edit',

            coalesce(p_can_manage, false)
            and not v_is_locked,

        'can_clear',

            coalesce(p_can_manage, false)
            and v_has_value
            and not v_is_locked
            and not v_definition.is_required,

        'snapshot_token', v_snapshot_token

    );

end;
$$;


ALTER FUNCTION "private"."build_custom_field_value_response"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_can_manage" boolean) OWNER TO "postgres";


COMMENT ON FUNCTION "private"."build_custom_field_value_response"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_can_manage" boolean) IS 'Builds typed custom field responses with lock metadata, attachment availability and authorized concurrency tokens.';



CREATE TABLE IF NOT EXISTS "public"."project_reports" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "project_id" "uuid" NOT NULL,
    "report_reference" "text" NOT NULL,
    "report_type" "text" DEFAULT 'completed_project'::"text" NOT NULL,
    "project_code" "text" NOT NULL,
    "project_name" "text" NOT NULL,
    "report_title" "text" NOT NULL,
    "report_data" "jsonb" NOT NULL,
    "content_hash" "text" NOT NULL,
    "content_size_bytes" bigint NOT NULL,
    "data_schema_version" integer DEFAULT 1 NOT NULL,
    "generated_by" "uuid" NOT NULL,
    "generated_by_name" "text" NOT NULL,
    "generated_by_role" "public"."user_role" NOT NULL,
    "generated_at" timestamp with time zone DEFAULT "clock_timestamp"() NOT NULL,
    "generation_reason" "text",
    CONSTRAINT "project_reports_code_present" CHECK (("length"("btrim"("project_code")) > 0)),
    CONSTRAINT "project_reports_content_size_valid" CHECK (("content_size_bytes" > 0)),
    CONSTRAINT "project_reports_data_object" CHECK (("jsonb_typeof"("report_data") = 'object'::"text")),
    CONSTRAINT "project_reports_generator_name_present" CHECK (("length"("btrim"("generated_by_name")) > 0)),
    CONSTRAINT "project_reports_generator_role_valid" CHECK (("generated_by_role" = 'project_manager'::"public"."user_role")),
    CONSTRAINT "project_reports_hash_format" CHECK (("content_hash" ~ '^[0-9a-f]{64}$'::"text")),
    CONSTRAINT "project_reports_name_present" CHECK (("length"("btrim"("project_name")) > 0)),
    CONSTRAINT "project_reports_reason_valid" CHECK ((("generation_reason" IS NULL) OR (("length"("btrim"("generation_reason")) > 0) AND ("length"("generation_reason") <= 2000)))),
    CONSTRAINT "project_reports_reference_format" CHECK (("report_reference" ~ '^RPT-[0-9]{8}-[0-9]{12}$'::"text")),
    CONSTRAINT "project_reports_schema_valid" CHECK (("data_schema_version" > 0)),
    CONSTRAINT "project_reports_title_present" CHECK (("length"("btrim"("report_title")) > 0)),
    CONSTRAINT "project_reports_type_valid" CHECK (("report_type" = 'completed_project'::"text"))
);


ALTER TABLE "public"."project_reports" OWNER TO "postgres";


COMMENT ON TABLE "public"."project_reports" IS 'Immutable completed project report snapshots. Access is controlled through authorized reporting RPCs.';



CREATE OR REPLACE FUNCTION "private"."build_project_report_response"("p_report" "public"."project_reports", "p_include_data" boolean DEFAULT false) RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare

    v_result jsonb;

    v_audit_id uuid;

begin

    select a.id

    into v_audit_id

    from public.audit_logs a

    where a.project_id = p_report.project_id

      and a.entity_type = 'report'

      and a.entity_id = p_report.id

      and a.action_type = 'report_generated';


    v_result := jsonb_build_object(

        'report_id', p_report.id,

        'project_id', p_report.project_id,

        'report_reference',
            p_report.report_reference,

        'report_type',
            p_report.report_type,

        'report_title',
            p_report.report_title,

        'project_code',
            p_report.project_code,

        'project_name',
            p_report.project_name,

        'generated_by',
            p_report.generated_by,

        'generated_by_name',
            p_report.generated_by_name,

        'generated_by_role',
            p_report.generated_by_role,

        'generated_at',
            p_report.generated_at,

        'generation_reason',
            p_report.generation_reason,

        'content_hash',
            p_report.content_hash,

        'content_size_bytes',
            p_report.content_size_bytes,

        'data_schema_version',
            p_report.data_schema_version,

        'is_immutable', true,

        'generation_audit_id', v_audit_id,

        'has_generation_audit',
            v_audit_id is not null

    );


    if p_include_data then

        v_result := v_result || jsonb_build_object(

            'report_data',

            p_report.report_data

        );

    end if;


    return v_result;

end;
$$;


ALTER FUNCTION "private"."build_project_report_response"("p_report" "public"."project_reports", "p_include_data" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."build_report_completion_distribution"("p_report" "jsonb", "p_scope" "text" DEFAULT 'leaf_activities'::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
declare

    v_statistics jsonb;

    v_total bigint;
    v_data jsonb;

begin

    if p_scope is null

       or p_scope not in (

           'main_stages',
           'leaf_activities',
           'nested_subparts',
           'all_activities'

       )

    then

        raise exception
            using
                errcode = '22023',
                message =
                    'Invalid completion distribution scope';

    end if;


    v_statistics :=

        p_report #>
        array[
            'schedule_variance',
            'activity_statistics',
            p_scope
        ];


    v_total :=
        (v_statistics ->> 'total_count')::bigint;


    with categories as (

        select *

        from (

            values

                (
                    1,
                    'early',
                    'Early',
                    'early_count'
                ),

                (
                    2,
                    'on_time',
                    'On time',
                    'on_time_count'
                ),

                (
                    3,
                    'delayed',
                    'Delayed',
                    'delayed_count'
                ),

                (
                    4,
                    'not_applicable',
                    'Not applicable',
                    'unavailable_count'
                )

        ) c(
            sort_order,
            category,
            label,
            count_key
        )

    ),

    distribution as (

        select

            c.*,

            coalesce(

                (
                    v_statistics ->> c.count_key
                )::bigint,

                0

            ) as category_count

        from categories c

    )

    select jsonb_agg(

        jsonb_build_object(

            'category', d.category,

            'label', d.label,

            'count', d.category_count,

            'percentage',

                case

                    when v_total = 0 then null

                    else round(

                        d.category_count::numeric
                        * 100 / v_total,

                        2

                    )

                end

        )

        order by d.sort_order

    )

    into v_data

    from distribution d;


    return jsonb_build_object(

        'chart_type', 'donut',

        'scope', p_scope,

        'total_count', v_total,

        'data', v_data

    );

end;
$$;


ALTER FUNCTION "private"."build_report_completion_distribution"("p_report" "jsonb", "p_scope" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."build_report_graph_datasets"("p_report" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
declare

    v_status_distribution jsonb;

    v_variance jsonb;

begin

    v_variance :=
        p_report #> '{schedule_variance,project_variance}';


    -- Preserve all existing activity statuses.
    -- This includes activities under cancelled branches.

    with status_categories as (

        select *

        from (

            values

                (1, 'not_started'),
                (2, 'in_progress'),
                (3, 'under_review'),
                (4, 'on_hold'),
                (5, 'blocked'),
                (6, 'completed'),
                (7, 'cancelled')

        ) s(sort_order, status)

    ),

    activity_counts as (

        select

            a.value ->> 'status' as status,

            count(*) as activity_count

        from jsonb_array_elements(
            p_report -> 'activities'
        ) a(value)

        group by a.value ->> 'status'

    )

    select jsonb_agg(

        jsonb_build_object(

            'status', s.status,

            'count',
                coalesce(a.activity_count, 0)

        )

        order by s.sort_order

    )

    into v_status_distribution

    from status_categories s

    left join activity_counts a
        on a.status = s.status;


    return jsonb_build_object(

        'stage_completion_dates',

            private.build_report_stage_date_graph(
                p_report
            ),

        'stage_variance',

            private.build_report_variance_graph(
                p_report,
                'main_stages'
            ),

        'leaf_activity_variance',

            private.build_report_variance_graph(
                p_report,
                'leaf_activities'
            ),

        'nested_subpart_variance',

            private.build_report_variance_graph(
                p_report,
                'nested_subparts'
            ),

        'completion_distribution',

            private.build_report_completion_distribution(
                p_report,
                'leaf_activities'
            ),

        'stage_completion_distribution',

            private.build_report_completion_distribution(
                p_report,
                'main_stages'
            ),

        'activity_status_distribution',

            jsonb_build_object(

                'chart_type', 'bar',

                'data', v_status_distribution

            ),

        'project_duration_comparison',

            jsonb_build_object(

                'chart_type', 'bar',

                'unit', 'calendar_days',

                'data', jsonb_build_array(

                    jsonb_build_object(

                        'category', 'planned',

                        'label', 'Planned duration',

                        'days',
                            v_variance
                                -> 'planned_duration_days'

                    ),

                    jsonb_build_object(

                        'category', 'actual',

                        'label', 'Actual duration',

                        'days',
                            v_variance
                                -> 'actual_duration_days'

                    )

                ),

                'variance_days',

                    v_variance
                        -> 'duration_variance_days'

            )

    );

end;
$$;


ALTER FUNCTION "private"."build_report_graph_datasets"("p_report" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."build_report_stage_date_graph"("p_report" "jsonb") RETURNS "jsonb"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$

    with stages as (

        select

            a.value,

            row_number() over (
                order by a.ordinality
            ) as stage_number

        from jsonb_array_elements(
            p_report -> 'activities'
        ) with ordinality a(value, ordinality)

        where
            (a.value ->> 'is_main_stage')::boolean

        and
            (a.value ->> 'is_variance_eligible')::boolean

    )

    select jsonb_build_object(

        'chart_type', 'line',

        'x_axis', 'stage_sequence',

        'y_axis', 'completion_date',

        'date_format', 'YYYY-MM-DD',

        'connect_missing_values', false,

        'series', jsonb_build_array(

            jsonb_build_object(
                'key', 'planned_completion_date',
                'label', 'Planned completion'
            ),

            jsonb_build_object(
                'key', 'actual_completion_date',
                'label', 'Actual completion'
            )

        ),

        'data', coalesce(

            jsonb_agg(

                jsonb_build_object(

                    'stage_number', s.stage_number,

                    'activity_id',
                        s.value -> 'activity_id',

                    'stage_name',
                        s.value -> 'name',

                    'planned_completion_date',
                        s.value -> 'planned_completion_date',

                    'actual_completion_date',
                        s.value -> 'actual_completion_date',

                    'variance_days',
                        s.value -> 'variance_days',

                    'variance_status',
                        s.value -> 'variance_status'

                )

                order by s.stage_number

            ),

            '[]'::jsonb

        )

    )

    from stages s;

$$;


ALTER FUNCTION "private"."build_report_stage_date_graph"("p_report" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."build_report_summary"("p_report" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
declare

    v_project jsonb;
    v_variance jsonb;
    v_leaf_statistics jsonb;

    v_total bigint;
    v_stages bigint;
    v_subparts bigint;
    v_completed bigint;
    v_cancelled bigint;
    v_cancelled_branch bigint;
    v_eligible bigint;
    v_eligible_completed bigint;

begin

    v_project := p_report -> 'project';

    v_variance :=
        p_report #> '{schedule_variance,project_variance}';

    v_leaf_statistics :=
        p_report #>
        '{schedule_variance,activity_statistics,leaf_activities}';


    select

        count(*),

        count(*) filter (
            where (a.value ->> 'is_main_stage')::boolean
        ),

        count(*) filter (
            where not
                (a.value ->> 'is_main_stage')::boolean
        ),

        count(*) filter (
            where a.value ->> 'status' = 'completed'
        ),

        count(*) filter (
            where a.value ->> 'status' = 'cancelled'
        ),

        count(*) filter (
            where
                (a.value ->> 'is_cancelled_branch')::boolean
        ),

        count(*) filter (
            where
                (a.value ->> 'is_variance_eligible')::boolean
        ),

        count(*) filter (
            where
                (a.value ->> 'is_variance_eligible')::boolean
            and a.value ->> 'status' = 'completed'
        )

    into

        v_total,
        v_stages,
        v_subparts,
        v_completed,
        v_cancelled,
        v_cancelled_branch,
        v_eligible,
        v_eligible_completed

    from jsonb_array_elements(
        p_report -> 'activities'
    ) a(value);


    return jsonb_build_object(

        'project_id', p_report -> 'project_id',

        'project_code', v_project -> 'project_code',

        'project_name', v_project -> 'name',

        'status', v_project -> 'status',

        'overall_progress',
            v_project -> 'overall_progress',

        'total_activities', v_total,

        'total_stages', v_stages,

        'total_subparts', v_subparts,

        'completed_activities', v_completed,

        'cancelled_activities', v_cancelled,

        'cancelled_branch_activities',
            v_cancelled_branch,

        'eligible_activities', v_eligible,

        'eligible_completed_activities',
            v_eligible_completed,

        'eligible_completion_percentage',

            case

                when v_eligible = 0 then null

                else round(
                    v_eligible_completed::numeric
                    * 100 / v_eligible,
                    2
                )

            end,

        'total_team_members',
            p_report #> '{team,total_team_count}',

        'planned_start_date',
            v_variance -> 'planned_start_date',

        'actual_start_date',
            v_variance -> 'actual_start_date',

        'planned_completion_date',
            v_variance -> 'planned_completion_date',

        'actual_completion_date',
            v_variance -> 'actual_completion_date',

        'start_variance_days',
            v_variance -> 'start_variance_days',

        'completion_variance_days',
            v_variance -> 'completion_variance_days',

        'completion_variance_status',
            v_variance -> 'completion_variance_status',

        'planned_duration_days',
            v_variance -> 'planned_duration_days',

        'actual_duration_days',
            v_variance -> 'actual_duration_days',

        'duration_variance_days',
            v_variance -> 'duration_variance_days',

        'total_leaf_activities',
            v_leaf_statistics -> 'total_count',

        'early_leaf_activities',
            v_leaf_statistics -> 'early_count',

        'on_time_leaf_activities',
            v_leaf_statistics -> 'on_time_count',

        'delayed_leaf_activities',
            v_leaf_statistics -> 'delayed_count',

        'average_leaf_variance_days',
            v_leaf_statistics -> 'average_variance_days',

        'maximum_leaf_delay_days',
            v_leaf_statistics -> 'maximum_delay_days',

        'maximum_leaf_early_days',
            v_leaf_statistics -> 'maximum_early_days',

        'on_time_or_early_percentage',

            v_leaf_statistics
                -> 'on_time_or_early_percentage',

        'closed_at',
            p_report #> '{closure,closed_at}',

        'closed_by_name',
            p_report #> '{closure,closed_by_name}'

    );

end;
$$;


ALTER FUNCTION "private"."build_report_summary"("p_report" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."build_report_variance_graph"("p_report" "jsonb", "p_scope" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
declare

    v_data jsonb;

begin

    if p_scope is null

       or p_scope not in (

           'main_stages',
           'leaf_activities',
           'nested_subparts',
           'all_activities'

       )

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid report variance graph scope';

    end if;


    with report_activities as (

        select

            a.value,
            a.ordinality

        from jsonb_array_elements(
            p_report -> 'activities'
        ) with ordinality a(value, ordinality)

        where
            (a.value ->> 'is_variance_eligible')::boolean

    ),

    filtered_activities as (

        select a.*

        from report_activities a

        where

            p_scope = 'all_activities'

            or (

                p_scope = 'main_stages'

                and
                    (a.value ->> 'is_main_stage')::boolean

            )

            or (

                p_scope = 'leaf_activities'

                and not exists (

                    select 1

                    from report_activities c

                    where c.value ->> 'parent_id'
                        = a.value ->> 'activity_id'

                )

            )

            or (

                p_scope = 'nested_subparts'

                and not
                    (a.value ->> 'is_main_stage')::boolean

            )

    )

    select coalesce(

        jsonb_agg(

            jsonb_build_object(

                'activity_id',
                    a.value -> 'activity_id',

                'name',
                    a.value -> 'name',

                'hierarchy_path',
                    a.value -> 'hierarchy_path',

                'hierarchy_depth',
                    a.value -> 'hierarchy_depth',

                'hierarchy_order',
                    a.value -> 'hierarchy_order',

                'planned_completion_date',
                    a.value -> 'planned_completion_date',

                'actual_completion_date',
                    a.value -> 'actual_completion_date',

                'variance_days',
                    a.value -> 'variance_days',

                'variance_status',
                    a.value -> 'variance_status'

            )

            order by a.ordinality

        ),

        '[]'::jsonb

    )

    into v_data

    from filtered_activities a;


    return jsonb_build_object(

        'chart_type', 'bar',

        'scope', p_scope,

        'orientation', 'horizontal',

        'value_key', 'variance_days',

        'unit', 'calendar_days',

        'zero_reference', 0,

        'data', v_data

    );

end;
$$;


ALTER FUNCTION "private"."build_report_variance_graph"("p_report" "jsonb", "p_scope" "text") OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "private"."calculate_report_content_hash"("p_report_data" "jsonb") RETURNS "text"
    LANGUAGE "sql" IMMUTABLE STRICT
    SET "search_path" TO ''
    AS $$

    select encode(

        sha256(

            convert_to(
                p_report_data::text,
                'UTF8'
            )

        ),

        'hex'

    );

$$;


ALTER FUNCTION "private"."calculate_report_content_hash"("p_report_data" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."calculate_report_content_size"("p_report_data" "jsonb") RETURNS bigint
    LANGUAGE "sql" IMMUTABLE STRICT
    SET "search_path" TO ''
    AS $$

    select octet_length(

        convert_to(
            p_report_data::text,
            'UTF8'
        )

    )::bigint;

$$;


ALTER FUNCTION "private"."calculate_report_content_size"("p_report_data" "jsonb") OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "private"."calculate_schedule_variance"("p_planned_date" "date", "p_actual_date" "date") RETURNS integer
    LANGUAGE "sql" IMMUTABLE STRICT
    SET "search_path" TO ''
    AS $$

    select p_actual_date - p_planned_date;

$$;


ALTER FUNCTION "private"."calculate_schedule_variance"("p_planned_date" "date", "p_actual_date" "date") OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "private"."can_access_project_audit"("p_project_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    select exists (

        select 1

        from public.projects p

        join public.profiles actor

            on actor.id = auth.uid()

           and actor.is_active

        where p.id = p_project_id

          and (

              (

                  not p.is_deleted

                  and private.can_access_project(p.id)

              )

              or

              (

                  p.is_deleted

                  and actor.role = 'project_manager'

                  and p.project_manager_id = actor.id

              )

          )

    );

$$;


ALTER FUNCTION "private"."can_access_project_audit"("p_project_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "private"."can_access_project_audit"("p_project_id" "uuid") IS 'Historical authorization: current access for non-deleted projects; active original Project Manager only for deleted projects.';



CREATE OR REPLACE FUNCTION "private"."can_download_attachment_object"("p_bucket_id" "text", "p_storage_path" "text") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    select
        p_bucket_id = 'project-attachments'
        and exists (

            select 1

            from public.attachments a

            where a.storage_bucket = p_bucket_id

              and a.storage_path = p_storage_path

              and not a.is_deleted

              and private.can_access_project(
                  a.project_id
              )

              and (

                  a.activity_id is null

                  or exists (

                      select 1

                      from public.activities activity

                      where activity.id = a.activity_id

                        and activity.project_id =
                            a.project_id

                        and not activity.is_deleted

                  )

              )

        );

$$;


ALTER FUNCTION "private"."can_download_attachment_object"("p_bucket_id" "text", "p_storage_path" "text") OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "private"."can_upload_attachment_object"("p_bucket_id" "text", "p_storage_path" "text") RETURNS boolean
    LANGUAGE "sql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    select
        p_bucket_id = 'project-attachments'
        and exists (

            select 1

            from private.attachment_upload_reservations r

            join public.projects p
                on p.id = r.project_id

            where r.storage_path = p_storage_path

              and r.requested_by = auth.uid()

              and r.finalized_at is null

              and r.cancelled_at is null

              and r.expires_at > clock_timestamp()

              and not p.is_deleted

              and private.can_manage_project(p.id)

              and (

                  (r.activity_id is null and (r.pending_activity_id is null or not exists (select 1 from public.activities a where a.id = r.pending_activity_id)))

                  or exists (

                      select 1

                      from public.activities a

                      where a.id = r.activity_id

                        and a.project_id = p.id

                        and not a.is_deleted

                  )

              )

        );

$$;


ALTER FUNCTION "private"."can_upload_attachment_object"("p_bucket_id" "text", "p_storage_path" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."check_completed_project_integrity"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project_id uuid;

begin

    if tg_table_name = 'projects' then

        if tg_op = 'DELETE' then

            v_project_id := old.id;

        else

            v_project_id := new.id;

        end if;

    else

        if tg_op = 'DELETE' then

            v_project_id := old.project_id;

        else

            v_project_id := new.project_id;

        end if;

    end if;


    -- Completed project activities cannot be
    -- individually soft-deleted.
    --
    -- Full project deletion remains permitted.

    if tg_table_name = 'activities'
       and tg_op = 'UPDATE'
    then

        if new.is_deleted
           and not old.is_deleted
        then

            if exists (

                select 1
                from public.projects p

                where p.id = v_project_id

                  and p.status = 'completed'

                  and p.is_deleted = false

            ) then

                raise exception
                    using
                        errcode = '23514',
                        message =
                            'Individual activities cannot be deleted from completed projects';

            end if;

        end if;

    end if;


    perform private.validate_completed_project_integrity(
        v_project_id
    );

    return null;

end;
$$;


ALTER FUNCTION "private"."check_completed_project_integrity"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."check_required_custom_field_integrity"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project_id uuid;

begin

    if TG_TABLE_NAME = 'projects' then

        if TG_OP = 'DELETE' then
            v_project_id := old.id;
        else
            v_project_id := new.id;
        end if;

    else

        if TG_OP = 'DELETE' then
            v_project_id := old.project_id;
        else
            v_project_id := new.project_id;
        end if;

    end if;

    perform private.enforce_project_required_custom_fields(
        v_project_id
    );

    -- Return value ignored by AFTER triggers.
    return null;

end;
$$;


ALTER FUNCTION "private"."check_required_custom_field_integrity"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."classify_schedule_variance"("p_variance" integer) RETURNS "text"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$

    select case

        when p_variance is null
            then 'not_applicable'

        when p_variance < 0
            then 'early'

        when p_variance = 0
            then 'on_time'

        else 'delayed'

    end;

$$;


ALTER FUNCTION "private"."classify_schedule_variance"("p_variance" integer) OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "private"."deactivate_activity_dependencies"("p_project_id" "uuid", "p_activity_ids" "uuid"[], "p_user_id" "uuid") RETURNS integer
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare

    v_count integer;

begin

    update public.activity_dependencies d

    set
        is_active = false,
        removed_at = clock_timestamp(),
        removed_by = p_user_id,
        updated_by = p_user_id

    where d.project_id = p_project_id
      and d.is_active = true

      and (
          d.predecessor_id = any(p_activity_ids)
          or d.successor_id = any(p_activity_ids)
      );

    get diagnostics v_count = row_count;

    return v_count;

end;
$$;


ALTER FUNCTION "private"."deactivate_activity_dependencies"("p_project_id" "uuid", "p_activity_ids" "uuid"[], "p_user_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."enforce_project_required_custom_fields"("p_project_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin

    if p_project_id is null then
        return;
    end if;

    -- Deleted projects retain historical data.
    if not exists (
        select 1
        from public.projects p
        where p.id = p_project_id
          and p.is_deleted = false
    ) then
        return;
    end if;

    -- Avoid unnecessary validation for projects
    -- without active required custom fields.
    if not exists (
        select 1
        from public.custom_field_definitions d
        where d.project_id = p_project_id
          and d.is_active = true
          and d.is_required = true
    ) then
        return;
    end if;

    -- Reuse the existing centralized validator.
    perform private.validate_required_custom_fields(
        p_project_id,
        null::uuid
    );

end;
$$;


ALTER FUNCTION "private"."enforce_project_required_custom_fields"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."generate_project_report_reference"("p_generated_at" timestamp with time zone) RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_sequence bigint;

begin

    if p_generated_at is null then

        raise exception
            using
                errcode = '22023',
                message =
                    'Report generation timestamp is required';

    end if;


    v_sequence := nextval(
        'private.project_report_reference_seq'::regclass
    );


    return

        'RPT-'

        || to_char(

            p_generated_at at time zone 'Asia/Colombo',

            'YYYYMMDD'

        )

        || '-'

        || lpad(
            v_sequence::text,
            12,
            '0'
        );

end;
$$;


ALTER FUNCTION "private"."generate_project_report_reference"("p_generated_at" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_accessible_portfolio_projects"() RETURNS TABLE("project_id" "uuid", "project_code" "text", "project_name" "text", "department" "text", "priority" "public"."priority_level", "status" "public"."project_status", "planned_start_date" "date", "planned_completion_date" "date", "actual_start_date" "date", "actual_completion_date" "date", "progress" numeric, "schedule_health" "public"."schedule_health", "days_remaining" integer, "updated_at" timestamp with time zone)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    select
        p.id,
        p.project_code,
        p.name,
        p.department,
        p.priority,
        p.status,
        p.planned_start_date,
        p.planned_completion_date,
        p.actual_start_date,
        p.actual_completion_date,

        private.calculate_project_progress(p.id),

        private.get_project_schedule_health(p.id),

        private.calculate_days_remaining(
            p.planned_completion_date
        ),

        p.updated_at

    from public.projects p

    where p.is_deleted = false

      and private.can_access_project(p.id);

$$;


ALTER FUNCTION "private"."get_accessible_portfolio_projects"() OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "private"."get_activity_schedule_variances"("p_project_id" "uuid") RETURNS TABLE("activity_id" "uuid", "parent_id" "uuid", "activity_name" "text", "hierarchy_path" "text", "hierarchy_depth" integer, "hierarchy_order" integer[], "sort_order" integer, "is_main_stage" boolean, "is_leaf" boolean, "status" "public"."activity_status", "planned_completion_date" "date", "actual_completion_date" "date", "variance_days" integer, "variance_status" "text")
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project public.projects;

begin

    v_project :=
        private.require_active_project(p_project_id);


    if v_project.status <> 'completed' then

        raise exception
            using
                errcode = '22023',
                message =
                    'Activity variance is available only for completed projects';

    end if;


    perform private.validate_completed_project_integrity(
        p_project_id
    );


    -- Validate original activity baselines before
    -- constructing the report dataset.

    if exists (

        select 1

        from private.get_eligible_activities(
            p_project_id
        ) e

        join public.activities a
            on a.id = e.id

        where a.planned_completion_date
            is distinct from

                private.get_report_planned_baseline(

                    p_project_id,

                    a.id,

                    'planned_completion'

                )

    ) then

        raise exception
            using
                errcode = '23514',
                message =
                    'Activity planned dates do not match locked baselines';

    end if;


    return query

    with recursive eligible as materialized (

        select a.*

        from private.get_eligible_activities(
            p_project_id
        ) e

        join public.activities a
            on a.id = e.id

    ),

    ordered_activities as materialized (

        select

            a.*,

            (
                row_number() over (

                    partition by a.parent_id

                    order by a.sort_order, a.id

                )
            )::integer as sibling_position

        from eligible a

    ),

    activity_tree as (

        -- Root stages.

        select

            a.id,

            a.parent_id,

            a.name,

            a.name::text as tree_path,

            0::integer as tree_depth,

            array[a.sibling_position]::integer[]
                as tree_order,

            a.sort_order,

            a.status,

            a.actual_completion_date

        from ordered_activities a

        where a.parent_id is null


        union all


        -- Arbitrarily nested sub-parts.

        select

            c.id,

            c.parent_id,

            c.name,

            (
                t.tree_path || ' / ' || c.name
            )::text,

            t.tree_depth + 1,

            array_append(
                t.tree_order,
                c.sibling_position
            ),

            c.sort_order,

            c.status,

            c.actual_completion_date

        from ordered_activities c

        join activity_tree t
            on c.parent_id = t.id

    ),

    baseline_data as materialized (

        select

            t.*,

            private.get_report_planned_baseline(

                p_project_id,

                t.id,

                'planned_completion'

            ) as baseline_date,

            not exists (

                select 1

                from eligible c

                where c.parent_id = t.id

            ) as leaf_activity

        from activity_tree t

    ),

    variance_data as (

        select

            b.*,

            private.calculate_schedule_variance(

                b.baseline_date,

                b.actual_completion_date

            ) as calculated_variance

        from baseline_data b

    )

    select

        v.id,

        v.parent_id,

        v.name,

        v.tree_path,

        v.tree_depth,

        v.tree_order,

        v.sort_order,

        v.parent_id is null,

        v.leaf_activity,

        v.status,

        v.baseline_date,

        v.actual_completion_date,

        v.calculated_variance,

        private.classify_schedule_variance(
            v.calculated_variance
        )

    from variance_data v

    order by v.tree_order;

end;
$$;


ALTER FUNCTION "private"."get_activity_schedule_variances"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_activity_sibling_order"("p_project_id" "uuid", "p_parent_id" "uuid") RETURNS "uuid"[]
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$

    select coalesce(

        array_agg(
            a.id
            order by a.sort_order, a.id
        ),

        array[]::uuid[]

    )

    from public.activities a

    where a.project_id = p_project_id

      and a.parent_id
          is not distinct from p_parent_id

      and a.is_deleted = false;

$$;


ALTER FUNCTION "private"."get_activity_sibling_order"("p_project_id" "uuid", "p_parent_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "private"."get_activity_sibling_order"("p_project_id" "uuid", "p_parent_id" "uuid") IS 'Returns deterministic ordering of all non-deleted activities within a sibling group.';



CREATE OR REPLACE FUNCTION "private"."get_activity_subtree_ids"("p_project_id" "uuid", "p_activity_id" "uuid") RETURNS "uuid"[]
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$

    with recursive subtree as (

        select a.id

        from public.activities a

        where a.project_id = p_project_id
          and a.id = p_activity_id

        union

        select a.id

        from public.activities a

        join subtree s
            on a.parent_id = s.id

        where a.project_id = p_project_id

    )

    select coalesce(
        array_agg(s.id order by s.id),
        array[]::uuid[]
    )

    from subtree s;

$$;


ALTER FUNCTION "private"."get_activity_subtree_ids"("p_project_id" "uuid", "p_activity_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "private"."get_activity_subtree_ids"("p_project_id" "uuid", "p_activity_id" "uuid") IS 'Returns the complete recursive activity subtree including historical deleted descendants.';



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


CREATE OR REPLACE FUNCTION "private"."get_current_user_profile_data"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_user_id uuid;
    v_result jsonb;
begin

    v_user_id := private.require_active_user();

    select jsonb_build_object(

        'id', p.id,

        'email', u.email,

        'full_name', p.full_name,

        'role', p.role,

        'department', p.department,

        'designation', p.designation,

        'phone', p.phone,

        'avatar_path', p.avatar_path,

        'is_active', p.is_active,

        'created_at', p.created_at,

        'updated_at', p.updated_at

    )
    into strict v_result

    from public.profiles p

    join auth.users u
        on u.id = p.id

    where p.id = v_user_id
      and p.is_active;

    return v_result;

end;
$$;


ALTER FUNCTION "private"."get_current_user_profile_data"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_custom_field_creation_snapshot"("p_project_id" "uuid") RETURNS "text"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare
    v_definitions jsonb;
    v_activities jsonb;
    v_snapshot jsonb;
begin

    perform private.require_active_project(
        p_project_id
    );

    select coalesce(
        jsonb_agg(
            to_jsonb(d)
            order by d.id
        ),
        '[]'::jsonb
    )
    into v_definitions
    from public.custom_field_definitions d
    where d.project_id = p_project_id;


    select coalesce(
        jsonb_agg(
            a.id
            order by a.id
        ),
        '[]'::jsonb
    )
    into v_activities
    from public.activities a
    where a.project_id = p_project_id
      and a.is_deleted = false;


    v_snapshot := jsonb_build_object(
        'project_id', p_project_id,
        'definitions', v_definitions,
        'activities', v_activities
    );


    return encode(
        sha256(
            convert_to(
                v_snapshot::text,
                'UTF8'
            )
        ),
        'hex'
    );

end;
$$;


ALTER FUNCTION "private"."get_custom_field_creation_snapshot"("p_project_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "private"."get_custom_field_creation_snapshot"("p_project_id" "uuid") IS 'Generates a creation concurrency token from existing definitions and applicable activity identifiers.';



CREATE OR REPLACE FUNCTION "private"."get_custom_field_definition_revision"("p_project_id" "uuid", "p_definition_id" "uuid") RETURNS bigint
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$

    select coalesce(

        (
            select r.revision

            from private.custom_field_definition_revisions r

            where r.project_id = p_project_id

              and r.field_definition_id =
                  p_definition_id
        ),

        0::bigint

    );

$$;


ALTER FUNCTION "private"."get_custom_field_definition_revision"("p_project_id" "uuid", "p_definition_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_custom_field_definition_snapshot"("p_project_id" "uuid", "p_definition_id" "uuid") RETURNS "text"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare

    v_definition public.custom_field_definitions%rowtype;

    v_values jsonb;
    v_activities jsonb;
    v_attachments jsonb;

    v_snapshot jsonb;

begin

    v_definition :=
        private.require_custom_field_definition(
            p_project_id,
            p_definition_id,
            false
        );


    select coalesce(

        jsonb_agg(
            to_jsonb(v)
            order by v.id
        ),

        '[]'::jsonb

    )
    into v_values

    from public.custom_field_values v

    where v.project_id = p_project_id

      and v.field_definition_id =
          p_definition_id;


    select coalesce(

        jsonb_agg(
            a.id
            order by a.id
        ),

        '[]'::jsonb

    )
    into v_activities

    from public.activities a

    where a.project_id = p_project_id
      and a.is_deleted = false;


    select coalesce(

        jsonb_agg(
            to_jsonb(a)
            order by a.id
        ),

        '[]'::jsonb

    )
    into v_attachments

    from public.attachments a

    where a.project_id = p_project_id

      and v_definition.field_type = 'file'

      and exists (

          select 1
          from public.custom_field_values v

          where v.project_id = p_project_id

            and v.field_definition_id =
                p_definition_id

            and 

        case

            when v_definition.field_type = 'file'

            then (v.field_value #>> '{}')::uuid

            else null::uuid

        end = a.id



      );


    v_snapshot := jsonb_build_object(

        'mutation_revision',
            private.get_custom_field_definition_revision(
                p_project_id,
                p_definition_id
            ),
        

        'project_id', p_project_id,

        'definition',
            to_jsonb(v_definition),

        'values', v_values,

        'activities', v_activities,

        'attachments', v_attachments

    );


    return encode(

        sha256(

            convert_to(
                v_snapshot::text,
                'UTF8'
            )

        ),

        'hex'

    );

end;
$$;


ALTER FUNCTION "private"."get_custom_field_definition_snapshot"("p_project_id" "uuid", "p_definition_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "private"."get_custom_field_definition_snapshot"("p_project_id" "uuid", "p_definition_id" "uuid") IS 'Generates a deterministic definition-level concurrency token including stored values and applicable records.';



CREATE OR REPLACE FUNCTION "private"."get_custom_field_value_revision"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid") RETURNS bigint
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$

    select coalesce(

        (
            select r.revision

            from private.custom_field_value_revisions r

            where r.project_id = p_project_id

              and r.activity_id
                  is not distinct from p_activity_id

              and r.field_definition_id =
                  p_definition_id
        ),

        0::bigint

    );

$$;


ALTER FUNCTION "private"."get_custom_field_value_revision"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_custom_field_value_snapshot"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid") RETURNS "text"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare

    v_definition public.custom_field_definitions%rowtype;

    v_value jsonb;
    v_attachment jsonb;
    v_snapshot jsonb;

begin

    perform private.validate_custom_field_target(
        p_project_id,
        p_activity_id,
        p_definition_id
    );

    v_definition :=
        private.require_custom_field_definition(
            p_project_id,
            p_definition_id,
            true
        );


    select to_jsonb(v)

    into v_value

    from public.custom_field_values v

    where v.project_id = p_project_id

      and v.field_definition_id =
          p_definition_id

      and v.activity_id
          is not distinct from p_activity_id;


    if v_definition.field_type = 'file'
       and v_value is not null then

        select to_jsonb(a)

        into v_attachment

        from public.attachments a

        where a.project_id = p_project_id

          and a.activity_id
              is not distinct from p_activity_id

          and a.id = (v_value ->> 'field_value')::uuid;

    end if;


    v_snapshot := jsonb_build_object(

        'mutation_revision',
            private.get_custom_field_value_revision(
                p_project_id,
                p_activity_id,
                p_definition_id
            ),
        

        'project_id', p_project_id,

        'activity_id', p_activity_id,

        'definition',
            to_jsonb(v_definition),

        'value', v_value,

        'attachment', v_attachment

    );


    return encode(

        sha256(

            convert_to(
                v_snapshot::text,
                'UTF8'
            )

        ),

        'hex'

    );

end;
$$;


ALTER FUNCTION "private"."get_custom_field_value_snapshot"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "private"."get_custom_field_value_snapshot"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid") IS 'Generates a deterministic concurrency token for one custom field and target record.';



CREATE OR REPLACE FUNCTION "private"."get_deletion_snapshot"("p_project_id" "uuid", "p_activity_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare

    v_activity_ids uuid[];

    v_project jsonb;
    v_activities jsonb;
    v_attachments jsonb;
    v_dependencies jsonb;
    v_members jsonb;
    v_reminders jsonb;
    v_custom_fields jsonb;

    v_snapshot jsonb;

begin

    perform private.require_active_project(
        p_project_id
    );

    if p_activity_id is null then

        select coalesce(
            array_agg(a.id order by a.id),
            array[]::uuid[]
        )
        into v_activity_ids
        from public.activities a
        where a.project_id = p_project_id;

    else

        perform private.require_active_activity(
            p_project_id,
            p_activity_id
        );

        v_activity_ids :=
            private.get_activity_subtree_ids(
                p_project_id,
                p_activity_id
            );

    end if;


    -- Project information

    select to_jsonb(p)
    into v_project
    from public.projects p
    where p.id = p_project_id;


    -- Affected activities

    select coalesce(
        jsonb_agg(to_jsonb(a) order by a.id),
        '[]'::jsonb
    )
    into v_activities
    from public.activities a
    where a.project_id = p_project_id
      and a.id = any(v_activity_ids)
      and a.is_deleted = false;


    -- Affected attachments

    select coalesce(
        jsonb_agg(to_jsonb(a) order by a.id),
        '[]'::jsonb
    )
    into v_attachments
    from public.attachments a
    where a.project_id = p_project_id
      and a.is_deleted = false
      and (
          p_activity_id is null
          or a.activity_id = any(v_activity_ids)
      );


    -- Affected dependencies

    select coalesce(
        jsonb_agg(to_jsonb(d) order by d.id),
        '[]'::jsonb
    )
    into v_dependencies
    from public.activity_dependencies d
    where d.project_id = p_project_id
      and d.is_active = true
      and (
          p_activity_id is null
          or d.predecessor_id = any(v_activity_ids)
          or d.successor_id = any(v_activity_ids)
      );


    -- Affected custom field values

    select coalesce(
        jsonb_agg(to_jsonb(c) order by c.id),
        '[]'::jsonb
    )
    into v_custom_fields
    from public.custom_field_values c
    where c.project_id = p_project_id
      and (
          p_activity_id is null
          or c.activity_id = any(v_activity_ids)
      );


    -- Project-level deletion records

    if p_activity_id is null then

        select coalesce(
            jsonb_agg(to_jsonb(m) order by m.id),
            '[]'::jsonb
        )
        into v_members
        from public.project_members m
        where m.project_id = p_project_id
          and m.is_active = true;

        select to_jsonb(r)
        into v_reminders
        from public.project_reminder_settings r
        where r.project_id = p_project_id;

    else

        v_members := '[]'::jsonb;
        v_reminders := null;

    end if;


    -- Deterministic snapshot content

    v_snapshot := jsonb_build_object(

        'project_id', p_project_id,
        'activity_id', p_activity_id,
        'project', v_project,
        'activities', v_activities,
        'attachments', v_attachments,
        'dependencies', v_dependencies,
        'custom_fields', v_custom_fields,
        'members', v_members,
        'reminders', v_reminders

    );


    -- Return token and affected record counts

    return jsonb_build_object(

        'snapshot_token',
            encode(
                sha256(
                    convert_to(
                        v_snapshot::text,
                        'UTF8'
                    )
                ),
                'hex'
            ),

        'project_id',
            p_project_id,

        'activity_id',
            p_activity_id,

        'activities_affected',
            jsonb_array_length(v_activities),

        'attachments_affected',
            jsonb_array_length(v_attachments),

        'dependencies_affected',
            jsonb_array_length(v_dependencies),

        'custom_field_values_retained',
            jsonb_array_length(v_custom_fields),

        'team_members_affected',
            jsonb_array_length(v_members),

        'project_deletion',
            p_activity_id is null

    );

end;
$$;


ALTER FUNCTION "private"."get_deletion_snapshot"("p_project_id" "uuid", "p_activity_id" "uuid") OWNER TO "postgres";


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
    "responsible" "text",
    CONSTRAINT "activities_completed_actual_date" CHECK ((("status" <> 'completed'::"public"."activity_status") OR ("actual_completion_date" IS NOT NULL))),
    CONSTRAINT "activities_completed_progress" CHECK ((("status" <> 'completed'::"public"."activity_status") OR ("progress" = (100)::numeric))),
    CONSTRAINT "activities_name_not_empty" CHECK (("char_length"("btrim"("name")) > 0)),
    CONSTRAINT "activities_no_self_parent" CHECK ((("parent_id" IS NULL) OR ("parent_id" <> "id"))),
    CONSTRAINT "activities_responsible_length" CHECK ((("responsible" IS NULL) OR (("char_length"("responsible") >= 1) AND ("char_length"("responsible") <= 250)))),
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


CREATE OR REPLACE FUNCTION "private"."get_eligible_deadline_notifications"() RETURNS TABLE("project_id" "uuid", "project_code" "text", "project_name" "text", "priority" "public"."priority_level", "status" "public"."project_status", "planned_completion_date" "date", "progress" numeric, "days_remaining" integer, "notification_type" "public"."notification_type", "notification_date" "date", "reminder_days" integer)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    with candidates as materialized (

        select

            p.id as project_id,
            p.project_code,
            p.name as project_name,
            p.priority,
            p.status,
            p.planned_completion_date,

            private.calculate_days_remaining(
                p.planned_completion_date
            ) as days_remaining,

            coalesce(r.reminder_days, 7)
                as reminder_days,

            coalesce(r.notify_due_soon, true)
                as notify_due_soon,

            coalesce(r.notify_due_today, true)
                as notify_due_today,

            coalesce(r.notify_overdue, true)
                as notify_overdue

        from public.projects p

        left join public.project_reminder_settings r
            on r.project_id = p.id

        where p.is_deleted = false

          and p.status not in (
              'completed',
              'cancelled'
          )

          and coalesce(r.is_enabled, true)

          and private.can_access_project(p.id)

    ),

    eligible as (

        select

            c.*,

            case

                when c.days_remaining < 0
                 and c.notify_overdue

                then
                    'project_overdue'
                        ::public.notification_type

                when c.days_remaining = 0
                 and c.notify_due_today

                then
                    'project_due_today'
                        ::public.notification_type

                when c.days_remaining > 0
                 and c.days_remaining <= c.reminder_days
                 and c.notify_due_soon

                then
                    'project_due_soon'
                        ::public.notification_type

                else null

            end as notification_type

        from candidates c

    )

    select

        e.project_id,
        e.project_code,
        e.project_name,
        e.priority,
        e.status,
        e.planned_completion_date,

        private.calculate_project_progress(
            e.project_id
        ),

        e.days_remaining,
        e.notification_type,

        private.application_today(),

        e.reminder_days

    from eligible e

    where e.notification_type is not null;

$$;


ALTER FUNCTION "private"."get_eligible_deadline_notifications"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_next_activity_sort_order"("p_project_id" "uuid", "p_parent_id" "uuid") RETURNS integer
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
    select
        coalesce(max(a.sort_order), -1) + 1
    from public.activities a
    where a.project_id = p_project_id
      and a.parent_id is not distinct from p_parent_id
      and a.is_deleted = false;
$$;


ALTER FUNCTION "private"."get_next_activity_sort_order"("p_project_id" "uuid", "p_parent_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_project_completion_blockers"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project public.projects;
    v_blockers jsonb := '[]'::jsonb;
    v_incomplete jsonb;
    v_eligible_count bigint;

begin

    v_project :=
        private.require_active_project(p_project_id);


    -- Completed and cancelled projects cannot
    -- enter the completion workflow.

    if v_project.status in ('completed', 'cancelled') then

        v_blockers := v_blockers || jsonb_build_array(
            jsonb_build_object(
                'code', 'invalid_project_status',
                'message',
                    'Completed or cancelled projects cannot be completed again'
            )
        );

    end if;


    -- Require at least one eligible activity.

    select count(*)
    into v_eligible_count
    from private.get_eligible_activities(p_project_id);

    if v_eligible_count = 0 then

        v_blockers := v_blockers || jsonb_build_array(
            jsonb_build_object(
                'code', 'no_eligible_activities',
                'message',
                    'The project must contain at least one eligible activity'
            )
        );

    end if;


    -- All eligible activities, including parent stages,
    -- must be explicitly completed.

    select coalesce(

        jsonb_agg(

            jsonb_build_object(
                'activity_id', a.id,
                'activity_name', a.name,
                'hierarchy_path',
                    private.get_activity_hierarchy_path(a.id),
                'status', a.status,
                'actual_completion_date',
                    a.actual_completion_date
            )

            order by a.sort_order, a.id

        ),

        '[]'::jsonb

    )

    into v_incomplete

    from private.get_eligible_activities(p_project_id) e

    join public.activities a
        on a.id = e.id

    where a.status <> 'completed'
       or a.actual_completion_date is null;


    if jsonb_array_length(v_incomplete) > 0 then

        v_blockers := v_blockers || jsonb_build_array(
            jsonb_build_object(
                'code', 'incomplete_activities',
                'message',
                    'All eligible activities must be completed',
                'count',
                    jsonb_array_length(v_incomplete),
                'activities',
                    v_incomplete
            )
        );

    end if;


    -- Validate required custom field integrity.

    begin

        perform private.validate_required_custom_fields(
            p_project_id,
            null::uuid
        );

    exception

        when sqlstate '22023'
          or sqlstate '23514' then

            v_blockers := v_blockers || jsonb_build_array(
                jsonb_build_object(
                    'code', 'required_custom_fields',
                    'message', SQLERRM
                )
            );

    end;


    -- Closure must be created through the completion RPC.

    if exists (
        select 1
        from public.project_closure_details c
        where c.project_id = p_project_id
    ) then

        v_blockers := v_blockers || jsonb_build_array(
            jsonb_build_object(
                'code', 'closure_already_exists',
                'message',
                    'A closure record already exists for this project'
            )
        );

    end if;


    return v_blockers;

end;
$$;


ALTER FUNCTION "private"."get_project_completion_blockers"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_project_completion_snapshot"("p_project_id" "uuid") RETURNS "text"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    select encode(
        sha256(
            convert_to(
                jsonb_build_object(

                    'project', (
                        select to_jsonb(p)
                        from public.projects p
                        where p.id = p_project_id
                    ),

                    'activities', (
                        select coalesce(
                            jsonb_agg(to_jsonb(a) order by a.id),
                            '[]'::jsonb
                        )
                        from public.activities a
                        where a.project_id = p_project_id
                          and a.is_deleted = false
                    ),

                    'definitions', (
                        select coalesce(
                            jsonb_agg(to_jsonb(d) order by d.id),
                            '[]'::jsonb
                        )
                        from public.custom_field_definitions d
                        where d.project_id = p_project_id
                    ),

                    'values', (
                        select coalesce(
                            jsonb_agg(to_jsonb(v) order by v.id),
                            '[]'::jsonb
                        )
                        from public.custom_field_values v
                        where v.project_id = p_project_id
                    ),

                    'value_revisions', (
                        select coalesce(
                            jsonb_agg(
                                to_jsonb(r)
                                order by
                                    r.field_definition_id,
                                    r.activity_id
                            ),
                            '[]'::jsonb
                        )
                        from private.custom_field_value_revisions r
                        where r.project_id = p_project_id
                    ),

                    'attachments', (
                        select coalesce(
                            jsonb_agg(to_jsonb(a) order by a.id),
                            '[]'::jsonb
                        )
                        from public.attachments a
                        where a.project_id = p_project_id
                    ),

                    'closure', (
                        select to_jsonb(c)
                        from public.project_closure_details c
                        where c.project_id = p_project_id
                    )

                )::text,
                'UTF8'
            )
        ),
        'hex'
    );

$$;


ALTER FUNCTION "private"."get_project_completion_snapshot"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_project_dashboard_activities"("p_project_id" "uuid") RETURNS TABLE("activity_id" "uuid", "parent_id" "uuid", "activity_name" "text", "hierarchy_path" "text", "depth" integer, "sort_order" integer, "sort_path" integer[], "priority" "public"."priority_level", "status" "public"."activity_status", "stored_progress" numeric, "progress" numeric, "planned_completion_date" "date", "actual_completion_date" "date", "schedule_health" "public"."schedule_health", "days_remaining" integer, "child_count" bigint, "is_leaf" boolean, "is_eligible" boolean, "updated_at" timestamp with time zone)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    with recursive activity_tree as (

        select
            a.id,
            a.parent_id,
            a.name,
            a.name::text as hierarchy_path,
            0::integer as depth,
            array[a.sort_order]::integer[] as sort_path

        from public.activities a

        where a.project_id = p_project_id
          and a.parent_id is null
          and a.is_deleted = false

        union all

        select
            a.id,
            a.parent_id,
            a.name,
            (
                t.hierarchy_path || ' / ' || a.name
            )::text,
            t.depth + 1,
            t.sort_path || a.sort_order

        from public.activities a

        join activity_tree t
            on a.parent_id = t.id

        where a.project_id = p_project_id
          and a.is_deleted = false

    ),

    eligible_tree as materialized (

        select e.id

        from private.get_eligible_activities(
            p_project_id
        ) e

    ),

    child_counts as (

        select
            a.parent_id,
            count(*) as total

        from public.activities a

        where a.project_id = p_project_id
          and a.is_deleted = false
          and a.parent_id is not null

        group by a.parent_id

    )

    select

        a.id,
        a.parent_id,
        a.name,
        t.hierarchy_path,
        t.depth,
        a.sort_order,
        t.sort_path,
        a.priority,
        a.status,
        a.progress,

        private.calculate_activity_progress(
            p_project_id,
            a.id
        ),

        a.planned_completion_date,
        a.actual_completion_date,

        private.get_activity_schedule_health(
            p_project_id,
            a.id
        ),

        private.calculate_days_remaining(
            a.planned_completion_date
        ),

        coalesce(c.total, 0),

        coalesce(c.total, 0) = 0,

        exists (
            select 1
            from eligible_tree e
            where e.id = a.id
        ),

        a.updated_at

    from activity_tree t

    join public.activities a
        on a.id = t.id

    left join child_counts c
        on c.parent_id = a.id

    order by
        t.sort_path,
        a.id;

$$;


ALTER FUNCTION "private"."get_project_dashboard_activities"("p_project_id" "uuid") OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "private"."get_project_schedule_variance"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project public.projects;

    v_planned_start date;
    v_planned_completion date;

    v_start_variance integer;
    v_completion_variance integer;

    v_planned_duration integer;
    v_actual_duration integer;
    v_duration_variance integer;

begin

    v_project :=
        private.require_active_project(p_project_id);


    -- Variance is available only after formal completion.

    if v_project.status <> 'completed' then

        raise exception
            using
                errcode = '22023',
                message =
                    'Schedule variance is available only for completed projects';

    end if;


    perform private.validate_completed_project_integrity(
        p_project_id
    );


    -- Retrieve original planned baselines.

    v_planned_start :=
        private.get_report_planned_baseline(

            p_project_id,

            null::uuid,

            'planned_start'

        );


    v_planned_completion :=
        private.get_report_planned_baseline(

            p_project_id,

            null::uuid,

            'planned_completion'

        );


    -- Detect inconsistent baseline records.

    if v_planned_start
        is distinct from v_project.planned_start_date

    or v_planned_completion
        is distinct from v_project.planned_completion_date

    then

        raise exception
            using
                errcode = '23514',
                message =
                    'Project planned dates do not match locked baselines';

    end if;


    v_start_variance :=
        private.calculate_schedule_variance(

            v_planned_start,

            v_project.actual_start_date

        );


    v_completion_variance :=
        private.calculate_schedule_variance(

            v_planned_completion,

            v_project.actual_completion_date

        );


    -- Durations use elapsed calendar days.
    -- Same-day start and completion equals zero days.

    v_planned_duration :=
        v_planned_completion - v_planned_start;


    v_actual_duration :=
        v_project.actual_completion_date
        - v_project.actual_start_date;


    v_duration_variance :=
        v_actual_duration - v_planned_duration;


    return jsonb_build_object(

        'project_id', p_project_id,

        'project_code', v_project.project_code,

        'project_name', v_project.name,

        'status', v_project.status,

        'planned_start_date', v_planned_start,

        'actual_start_date',
            v_project.actual_start_date,

        'start_variance_days', v_start_variance,

        'start_variance_status',
            private.classify_schedule_variance(
                v_start_variance
            ),

        'planned_completion_date',
            v_planned_completion,

        'actual_completion_date',
            v_project.actual_completion_date,

        'completion_variance_days',
            v_completion_variance,

        'completion_variance_status',
            private.classify_schedule_variance(
                v_completion_variance
            ),

        'planned_duration_days',
            v_planned_duration,

        'actual_duration_days',
            v_actual_duration,

        'duration_variance_days',
            v_duration_variance,

        'duration_variance_status',
            private.classify_schedule_variance(
                v_duration_variance
            ),

        'calculation_basis', 'calendar_days',

        'baseline_source', 'locked_planned_baselines'

    );

end;
$$;


ALTER FUNCTION "private"."get_project_schedule_variance"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_project_team_snapshot"("p_project_id" "uuid") RETURNS "text"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare
    v_project public.projects%rowtype;
    v_members jsonb;
    v_snapshot jsonb;
begin

    v_project :=
        private.require_active_project(
            p_project_id
        );

    select coalesce(
        jsonb_agg(
            to_jsonb(m)
            order by m.id
        ),
        '[]'::jsonb
    )
    into v_members
    from public.project_members m
    where m.project_id = p_project_id;

    v_snapshot := jsonb_build_object(
        'project_id', p_project_id,
        'project_manager_id',
            v_project.project_manager_id,
        'members', v_members
    );

    return encode(
        sha256(
            convert_to(
                v_snapshot::text,
                'UTF8'
            )
        ),
        'hex'
    );

end;
$$;


ALTER FUNCTION "private"."get_project_team_snapshot"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_report_activity_details"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_project public.projects;
    v_result jsonb;
begin

    v_project :=
        private.require_active_project(p_project_id);

    if v_project.status <> 'completed' then

        raise exception
            using
                errcode = '22023',
                message =
                    'Activity report details require a completed project';

    end if;


    with recursive active_activities as materialized (

        select

            a.*,

            row_number() over (

                partition by a.parent_id

                order by a.sort_order, a.id

            )::integer as sibling_position

        from public.activities a

        where a.project_id = p_project_id

          and a.is_deleted = false

    ),

    activity_tree as (

        select

            a.id,

            a.parent_id,

            a.name::text as hierarchy_path,

            0::integer as hierarchy_depth,

            array[a.sibling_position]::integer[]
                as hierarchy_order,

            (a.status = 'cancelled')
                as is_cancelled_branch

        from active_activities a

        where a.parent_id is null


        union all


        select

            c.id,

            c.parent_id,

            (
                t.hierarchy_path || ' / ' || c.name
            )::text,

            t.hierarchy_depth + 1,

            array_append(
                t.hierarchy_order,
                c.sibling_position
            ),

            (
                t.is_cancelled_branch
                or c.status = 'cancelled'
            )

        from active_activities c

        join activity_tree t
            on c.parent_id = t.id

    ),

    variance_rows as materialized (

        select v.*

        from private.get_activity_schedule_variances(
            p_project_id
        ) v

    ),

    report_rows as (

        select

            t.hierarchy_order,

            jsonb_build_object(

                'activity_id', a.id,
                'parent_id', a.parent_id,
                'name', a.name,
                'description', a.description,
                'department', a.department,
                'priority', a.priority,
                'status', a.status,
                'sort_order', a.sort_order,

                'hierarchy_path',
                    t.hierarchy_path,

                'hierarchy_depth',
                    t.hierarchy_depth,

                'hierarchy_order',
                    t.hierarchy_order,

                'is_main_stage',
                    a.parent_id is null,

                'is_leaf',

                    not exists (

                        select 1

                        from active_activities c

                        where c.parent_id = a.id

                    ),

                'is_cancelled_branch',
                    t.is_cancelled_branch,

                'is_variance_eligible',
                    v.activity_id is not null,

                'owner_id', a.owner_id,
                'owner_name', p.full_name,

                'progress',

                    case

                        when t.is_cancelled_branch
                            then null

                        else
                            private.calculate_activity_progress(
                                p_project_id,
                                a.id
                            )

                    end,

                'planned_completion_date',

                    private.get_report_planned_baseline(
                        p_project_id,
                        a.id,
                        'planned_completion'
                    ),

                'actual_completion_date',
                    a.actual_completion_date,

                'variance_days',
                    v.variance_days,

                'variance_status',

                    coalesce(
                        v.variance_status,
                        'not_applicable'
                    ),

                'remarks', a.remarks,

                'custom_fields',

                    private.get_report_custom_fields(
                        p_project_id,
                        a.id
                    ),

                'attachments',

                    private.get_report_attachments(
                        p_project_id,
                        a.id
                    )

            ) as report_data

        from activity_tree t

        join active_activities a
            on a.id = t.id

        left join variance_rows v
            on v.activity_id = a.id

        left join public.profiles p
            on p.id = a.owner_id

    )

    select coalesce(

        jsonb_agg(
            r.report_data
            order by r.hierarchy_order
        ),

        '[]'::jsonb

    )

    into v_result

    from report_rows r;


    -- Detect missing hierarchy records instead of
    -- silently omitting disconnected activities.

    if jsonb_array_length(v_result) <> (

        select count(*)

        from public.activities a

        where a.project_id = p_project_id

          and a.is_deleted = false

    ) then

        raise exception
            using
                errcode = '23514',
                message =
                    'Report activity hierarchy is incomplete';

    end if;

    return v_result;

end;
$$;


ALTER FUNCTION "private"."get_report_activity_details"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_report_attachments"("p_project_id" "uuid", "p_activity_id" "uuid" DEFAULT NULL::"uuid") RETURNS "jsonb"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    select coalesce(

        jsonb_agg(

            jsonb_build_object(

                'attachment_id', a.id,
                'original_file_name',
                    a.original_file_name,

                'mime_type', a.mime_type,
                'file_size_bytes', a.file_size_bytes,
                'description', a.description,
                'uploaded_at', a.uploaded_at,
                'uploaded_by', a.uploaded_by,
                'uploaded_by_name', p.full_name

            )

            order by a.uploaded_at, a.id

        ),

        '[]'::jsonb

    )

    from public.attachments a

    left join public.profiles p
        on p.id = a.uploaded_by

    where a.project_id = p_project_id

      and a.activity_id
          is not distinct from p_activity_id

      and a.is_deleted = false;

$$;


ALTER FUNCTION "private"."get_report_attachments"("p_project_id" "uuid", "p_activity_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_report_closure_details"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_result jsonb;
begin

    select jsonb_build_object(

        'executive_summary', c.executive_summary,
        'achievements', c.achievements,
        'challenges', c.challenges,
        'lessons_learned', c.lessons_learned,
        'recommendations', c.recommendations,
        'final_remarks', c.final_remarks,
        'closed_by', c.closed_by,
        'closed_by_name', p.full_name,
        'closed_at', c.closed_at,
        'updated_by', c.updated_by,
        'updated_at', c.updated_at

    )
    into v_result

    from public.project_closure_details c

    left join public.profiles p
        on p.id = c.closed_by

    where c.project_id = p_project_id;

    if not found then

        raise exception
            using
                errcode = '23514',
                message = 'Project closure details are missing';

    end if;

    return v_result;

end;
$$;


ALTER FUNCTION "private"."get_report_closure_details"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_report_custom_fields"("p_project_id" "uuid", "p_activity_id" "uuid" DEFAULT NULL::"uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_result jsonb;
begin

    perform private.require_active_project(
        p_project_id
    );

    if p_activity_id is not null then

        perform private.require_active_activity(
            p_project_id,
            p_activity_id
        );

    end if;


    select coalesce(

        jsonb_agg(

            jsonb_build_object(

                'definition_id', d.id,
                'field_key', d.field_key,
                'field_label', d.field_label,
                'description', d.description,
                'field_type', d.field_type,
                'field_scope', d.field_scope,
                'is_required', d.is_required,
                'options', d.options,
                'sort_order', d.sort_order,

                'field_value',
                    v.field_value,

                'has_value',
                    v.id is not null,

                'is_locked',
                    coalesce(v.is_locked, false),

                'locked_at', v.locked_at,

                'attachment',

                    case

                        when d.field_type = 'file'
                             and v.id is not null

                        then jsonb_build_object(

                            'attachment_id', a.id,

                            'original_file_name',
                                a.original_file_name,

                            'mime_type', a.mime_type,

                            'file_size_bytes',
                                a.file_size_bytes,

                            'is_available',
                                a.id is not null

                        )

                        else null

                    end

            )

            order by d.sort_order, d.id

        ),

        '[]'::jsonb

    )
    into v_result

    from public.custom_field_definitions d

    left join public.custom_field_values v

        on v.project_id = d.project_id

       and v.field_definition_id = d.id

       and v.activity_id
           is not distinct from p_activity_id

    left join public.attachments a

        on a.id = case

            when d.field_type = 'file'

            then (v.field_value #>> '{}')::uuid

            else null::uuid

        end

       and a.project_id = p_project_id

       and a.activity_id
           is not distinct from p_activity_id

       and a.is_deleted = false

    where d.project_id = p_project_id

      and d.is_active = true

      and (

          (
              p_activity_id is null

              and d.field_scope in (
                  'project',
                  'both'
              )
          )

          or

          (
              p_activity_id is not null

              and d.field_scope in (
                  'activity',
                  'both'
              )
          )

      );

    return v_result;

end;
$$;


ALTER FUNCTION "private"."get_report_custom_fields"("p_project_id" "uuid", "p_activity_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_report_planned_baseline"("p_project_id" "uuid", "p_activity_id" "uuid", "p_date_type" "text") RETURNS "date"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_planned_date date;

begin

    if p_date_type is null

       or p_date_type not in (
           'planned_start',
           'planned_completion'
       )

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid planned baseline date type';

    end if;


    if p_activity_id is not null

       and p_date_type <> 'planned_completion'

    then

        raise exception
            using
                errcode = '22023',
                message =
                    'Activities only support planned completion baselines';

    end if;


    select b.planned_date

    into v_planned_date

    from public.planned_baselines b

    where b.project_id = p_project_id

      and b.activity_id
          is not distinct from p_activity_id

      and b.date_type::text = p_date_type;


    if not found or v_planned_date is null then

        raise exception
            using
                errcode = '23514',
                message = 'Required planned baseline is missing',

                detail = format(
                    'Project: %s, Activity: %s, Date type: %s',
                    p_project_id,
                    p_activity_id,
                    p_date_type
                );

    end if;


    return v_planned_date;

end;
$$;


ALTER FUNCTION "private"."get_report_planned_baseline"("p_project_id" "uuid", "p_activity_id" "uuid", "p_date_type" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_report_project_information"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_project public.projects;
begin

    v_project :=
        private.require_active_project(p_project_id);

    return jsonb_build_object(

        'project_id', v_project.id,
        'project_code', v_project.project_code,
        'name', v_project.name,
        'description', v_project.description,
        'objectives', v_project.objectives,
        'scope', v_project.scope,
        'department', v_project.department,
        'category', v_project.category,
        'priority', v_project.priority,
        'status', v_project.status,
        'project_manager_id',
            v_project.project_manager_id,

        'planned_start_date',
            private.get_report_planned_baseline(
                p_project_id,
                null::uuid,
                'planned_start'
            ),

        'planned_completion_date',
            private.get_report_planned_baseline(
                p_project_id,
                null::uuid,
                'planned_completion'
            ),

        'actual_start_date',
            v_project.actual_start_date,

        'actual_completion_date',
            v_project.actual_completion_date,

        'overall_progress',
            private.calculate_project_progress(
                p_project_id
            ),

        'remarks', v_project.remarks,
        'created_at', v_project.created_at,
        'updated_at', v_project.updated_at

    );

end;
$$;


ALTER FUNCTION "private"."get_report_project_information"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_report_team_members"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_project public.projects;
    v_manager jsonb;
    v_members jsonb;
begin

    v_project :=
        private.require_active_project(p_project_id);

    select jsonb_build_object(

        'user_id', p.id,
        'full_name', p.full_name,
        'role', p.role,
        'department', p.department,
        'designation', p.designation,
        'is_active', p.is_active,
        'is_primary_manager', true

    )
    into v_manager
    from public.profiles p
    where p.id = v_project.project_manager_id;

    if not found then

        raise exception
            using
                errcode = '23514',
                message = 'Project Manager profile is missing';

    end if;


    select coalesce(

        jsonb_agg(

            jsonb_build_object(

                'membership_id', m.id,
                'user_id', p.id,
                'full_name', p.full_name,
                'role', p.role,
                'department', p.department,
                'designation', p.designation,
                'is_active', p.is_active,
                'is_primary_manager', false,
                'assigned_at', m.assigned_at

            )

            order by p.full_name, p.id

        ),

        '[]'::jsonb

    )
    into v_members

    from public.project_members m

    join public.profiles p
        on p.id = m.user_id

    where m.project_id = p_project_id

      and m.is_active = true

      and m.user_id <> v_project.project_manager_id;


    return jsonb_build_object(

        'project_manager', v_manager,

        'members', v_members,

        'assigned_member_count',
            jsonb_array_length(v_members),

        'total_team_count',
            jsonb_array_length(v_members) + 1

    );

end;
$$;


ALTER FUNCTION "private"."get_report_team_members"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."get_schedule_variance_summary"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project_variance jsonb;
    v_summary jsonb;

begin

    v_project_variance :=
        private.get_project_schedule_variance(
            p_project_id
        );


    with variance_rows as materialized (

        select v.*

        from private.get_activity_schedule_variances(
            p_project_id
        ) v

    ),

    statistical_groups as (

        select 'all_activities'::text as group_name

        union all

        select 'main_stages'

        union all

        select 'leaf_activities'

        union all

        select 'nested_subparts'

    ),

    grouped_statistics as (

        select

            g.group_name,

            count(v.activity_id)
                as total_count,

            count(v.variance_days)
                as measured_count,

            count(v.activity_id) filter (

                where v.variance_days < 0

            ) as early_count,

            count(v.activity_id) filter (

                where v.variance_days = 0

            ) as on_time_count,

            count(v.activity_id) filter (

                where v.variance_days > 0

            ) as delayed_count,

            count(v.activity_id) filter (

                where v.variance_days is null

            ) as unavailable_count,

            round(
                avg(v.variance_days),
                2
            ) as average_variance_days,

            max(v.variance_days) filter (

                where v.variance_days > 0

            ) as maximum_delay_days,

            max(-v.variance_days) filter (

                where v.variance_days < 0

            ) as maximum_early_days,

            coalesce(

                sum(v.variance_days) filter (

                    where v.variance_days > 0

                ),

                0

            ) as cumulative_delay_days,

            coalesce(

                sum(-v.variance_days) filter (

                    where v.variance_days < 0

                ),

                0

            ) as cumulative_early_days

        from statistical_groups g

        left join variance_rows v

            on (

                g.group_name = 'all_activities'

                or (

                    g.group_name = 'main_stages'

                    and v.is_main_stage

                )

                or (

                    g.group_name = 'leaf_activities'

                    and v.is_leaf

                )

                or (

                    g.group_name = 'nested_subparts'

                    and not v.is_main_stage

                )

            )

        group by g.group_name

    )

    select jsonb_object_agg(

        s.group_name,

        jsonb_build_object(

            'total_count',
                s.total_count,

            'measured_count',
                s.measured_count,

            'early_count',
                s.early_count,

            'on_time_count',
                s.on_time_count,

            'delayed_count',
                s.delayed_count,

            'unavailable_count',
                s.unavailable_count,

            'average_variance_days',
                s.average_variance_days,

            'maximum_delay_days',
                s.maximum_delay_days,

            'maximum_early_days',
                s.maximum_early_days,

            'cumulative_delay_days',
                s.cumulative_delay_days,

            'cumulative_early_days',
                s.cumulative_early_days,

            'on_time_or_early_percentage',

                case

                    when s.measured_count = 0
                        then null

                    else round(

                        (
                            s.early_count
                            + s.on_time_count
                        )::numeric

                        * 100

                        / s.measured_count,

                        2

                    )

                end

        )

    )

    into v_summary

    from grouped_statistics s;


    return jsonb_build_object(

        'project_id', p_project_id,

        'project_variance', v_project_variance,

        'activity_statistics', v_summary,

        'primary_activity_statistics_group',
            'leaf_activities',

        'calculation_basis', 'calendar_days'

    );

end;
$$;


ALTER FUNCTION "private"."get_schedule_variance_summary"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."initialize_custom_field_definitions"("p_project_id" "uuid", "p_definitions" "jsonb", "p_user_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
    v_definition jsonb;
    v_type public.custom_field_type;
    v_options jsonb;
    v_sort_order integer := 0;
begin
    perform private.require_json_array(
        p_definitions,
        'Custom field definitions'
    );

    for v_definition in
        select value
        from jsonb_array_elements(p_definitions)
    loop

        perform private.require_json_object(
            v_definition,
            'Custom field definition'
        );

        v_type :=
            (v_definition ->> 'field_type')
            ::public.custom_field_type;

        v_options := coalesce(
            v_definition -> 'options',
            '[]'::jsonb
        );

        perform private.require_json_array(
            v_options,
            'Custom field options'
        );

        if exists (
            select 1
            from jsonb_array_elements(v_options) o(value)
            where jsonb_typeof(o.value) <> 'string'
               or btrim(o.value #>> '{}') = ''
        ) then
            raise exception
                'Custom field options must be non-empty strings'
                using errcode = '22023';
        end if;

        insert into public.custom_field_definitions (
            project_id,
            field_key,
            field_label,
            description,
            field_type,
            field_scope,
            is_required,
            options,
            sort_order,
            created_by,
            updated_by
        )
        values (
            p_project_id,
            v_definition ->> 'field_key',
            private.require_record_name(
                v_definition ->> 'field_label'
            ),
            v_definition ->> 'description',
            v_type,
            coalesce(
                v_definition ->> 'field_scope',
                'project'
            )::public.custom_field_scope,
            coalesce(
                (v_definition ->> 'is_required')::boolean,
                false
            ),
            v_options,
            v_sort_order,
            p_user_id,
            p_user_id
        );

        v_sort_order := v_sort_order + 1;

    end loop;
end;
$$;


ALTER FUNCTION "private"."initialize_custom_field_definitions"("p_project_id" "uuid", "p_definitions" "jsonb", "p_user_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."initialize_custom_field_values"("p_project_id" "uuid", "p_activity_id" "uuid", "p_values" "jsonb", "p_user_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
    v_key text;
    v_value jsonb;
    v_definition public.custom_field_definitions%rowtype;
begin
    perform private.require_json_object(
        p_values,
        'Custom field values'
    );

    for v_key, v_value in
        select key, value
        from jsonb_each(p_values)
    loop

        select *
        into v_definition
        from public.custom_field_definitions d
        where d.project_id = p_project_id
          and d.field_key = v_key
          and d.is_active = true;

        if not found then
            raise exception
                'Unknown custom field: %', v_key
                using errcode = '22023';
        end if;

        if p_activity_id is null
           and v_definition.field_scope = 'activity'
        then
            raise exception
                'Field % is restricted to activities', v_key
                using errcode = '22023';
        end if;

        if p_activity_id is not null
           and v_definition.field_scope = 'project'
        then
            raise exception
                'Field % is restricted to projects', v_key
                using errcode = '22023';
        end if;

        perform private.validate_custom_field_input(
            v_definition.field_type,
            v_value,
            v_definition.options
        );

        if v_definition.field_type = 'file' then

            if not exists (
                select 1
                from public.attachments a
                where a.id = (v_value #>> '{}')::uuid
                  and a.project_id = p_project_id
                  and a.activity_id
                      is not distinct from p_activity_id
                  and a.is_deleted = false
            ) then
                raise exception
                    'Attachment does not belong to this record'
                    using errcode = '22023';
            end if;

        end if;

        insert into public.custom_field_values (
            project_id,
            activity_id,
            field_definition_id,
            field_value,
            created_by,
            updated_by
        )
        values (
            p_project_id,
            p_activity_id,
            v_definition.id,
            v_value,
            p_user_id,
            p_user_id
        );

    end loop;

    -- Verify required custom fields.

    for v_definition in
        select *
        from public.custom_field_definitions d
        where d.project_id = p_project_id
          and d.is_active = true
          and d.is_required = true
          and (
              d.field_scope = 'both'
              or (
                  p_activity_id is null
                  and d.field_scope = 'project'
              )
              or (
                  p_activity_id is not null
                  and d.field_scope = 'activity'
              )
          )
    loop

        if not (p_values ? v_definition.field_key) then
            raise exception
                'Required custom field missing: %',
                v_definition.field_label
                using errcode = '22023';
        end if;

        v_value := p_values -> v_definition.field_key;

        if v_value = 'null'::jsonb
           or v_value = '[]'::jsonb
           or (
               jsonb_typeof(v_value) = 'string'
               and btrim(v_value #>> '{}') = ''
           )
        then
            raise exception
                'Required custom field is empty: %',
                v_definition.field_label
                using errcode = '22023';
        end if;

    end loop;
end;
$$;


ALTER FUNCTION "private"."initialize_custom_field_values"("p_project_id" "uuid", "p_activity_id" "uuid", "p_values" "jsonb", "p_user_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."initialize_project_reminders"("p_project_id" "uuid", "p_settings" "jsonb", "p_user_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
    v_reminder_days integer;
begin
    perform private.require_json_object(
        p_settings,
        'Reminder settings'
    );

    v_reminder_days := coalesce(
        (p_settings ->> 'reminder_days')::integer,
        7
    );

    if v_reminder_days < 1
       or v_reminder_days > 365
    then
        raise exception
            'Reminder period must be between 1 and 365 days'
            using errcode = '22023';
    end if;

    insert into public.project_reminder_settings (
        project_id,
        is_enabled,
        reminder_days,
        notify_due_soon,
        notify_due_today,
        notify_overdue,
        updated_by
    )
    values (
        p_project_id,
        coalesce(
            (p_settings ->> 'enabled')::boolean,
            true
        ),
        v_reminder_days,
        coalesce(
            (p_settings ->> 'notify_due_soon')::boolean,
            true
        ),
        coalesce(
            (p_settings ->> 'notify_due_today')::boolean,
            true
        ),
        coalesce(
            (p_settings ->> 'notify_overdue')::boolean,
            true
        ),
        p_user_id
    );
end;
$$;


ALTER FUNCTION "private"."initialize_project_reminders"("p_project_id" "uuid", "p_settings" "jsonb", "p_user_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."initialize_project_team"("p_project_id" "uuid", "p_members" "jsonb", "p_user_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
    v_member jsonb;
    v_member_id uuid;
begin
    perform private.require_json_array(
        p_members,
        'Team members'
    );

    for v_member in
        select value
        from jsonb_array_elements(p_members)
    loop

        perform private.require_json_object(
            v_member,
            'Team member'
        );

        v_member_id :=
            (v_member ->> 'user_id')::uuid;

        perform private.validate_assigned_user(
            v_member_id
        );

        -- The creating Project Manager already has access.

        if v_member_id = p_user_id then
            continue;
        end if;

        insert into public.project_members (
            project_id,
            user_id,
            assigned_by,
            is_active
        )
        values (
            p_project_id,
            v_member_id,
            p_user_id,
            true
        );

    end loop;
end;
$$;


ALTER FUNCTION "private"."initialize_project_team"("p_project_id" "uuid", "p_members" "jsonb", "p_user_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."insert_activity_tree"("p_project_id" "uuid", "p_parent_id" "uuid", "p_activities" "jsonb", "p_user_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare

    v_activity jsonb;
    v_children jsonb;

    v_activity_id uuid;
    v_upload_id uuid;
    v_owner_id uuid;

    v_status public.activity_status;
    v_priority public.priority_level;

    v_progress numeric;

    v_planned_date date;
    v_actual_date date;

    v_sort_order integer;

begin

    -- Validate the activity array.

    perform private.require_json_array(
        p_activities,
        'Activities'
    );

    -- Empty arrays remain valid for initial project creation.

    if jsonb_array_length(p_activities) = 0 then
        return;
    end if;

    -- Serialize project structural changes.

    perform private.lock_project_structure(
        p_project_id
    );

    -- Validate the project and complete parent hierarchy.

    perform private.validate_activity_creation_context(
        p_project_id,
        p_parent_id
    );

    -- Append after existing active siblings.

    v_sort_order :=
        private.get_next_activity_sort_order(
            p_project_id,
            p_parent_id
        );

    for v_activity in

        select x.value
        from jsonb_array_elements(p_activities)
            with ordinality as x(value, position)
        order by x.position

    loop

        perform private.require_json_object(
            v_activity,
            'Activity'
        );

        -- =============================================
        -- 1. Nested children
        -- =============================================

        v_children := coalesce(
            v_activity -> 'children',
            '[]'::jsonb
        );

        perform private.require_json_array(
            v_children,
            'Activity children'
        );

        -- =============================================
        -- 2. Status and priority
        -- =============================================

        v_status := coalesce(
            v_activity ->> 'status',
            'not_started'
        )::public.activity_status;

        v_priority := coalesce(
            v_activity ->> 'priority',
            'medium'
        )::public.priority_level;

        -- Prevent creation of new children under
        -- completed or cancelled activity branches.

        if v_status in ('completed', 'cancelled')
           and jsonb_array_length(v_children) > 0
        then

            raise exception
                'Completed or cancelled activities cannot contain newly created children'
                using errcode = '22023';

        end if;

        -- =============================================
        -- 3. Planned and actual dates
        -- =============================================

        v_planned_date := private.parse_input_date(
            v_activity ->> 'planned_completion_date',
            'Activity planned completion date',
            true
        );

        v_actual_date := private.parse_input_date(
            v_activity ->> 'actual_completion_date',
            'Activity actual completion date'
        );

        perform private.validate_actual_dates(
            null::date,
            v_actual_date
        );

        -- =============================================
        -- 4. Activity progress
        -- =============================================

        v_progress := private.validate_progress(
            coalesce(
                (v_activity ->> 'progress')::numeric,
                0
            )
        );

        if v_status = 'completed' then

            if v_actual_date is null then

                raise exception
                    'Completed activity requires an actual completion date'
                    using errcode = '22023';

            end if;

            v_progress := 100;

        elsif jsonb_array_length(v_children) > 0 then

            -- Parent progress is calculated
            -- from eligible descendant activities.

            v_progress := 0;

        end if;

        -- =============================================
        -- 5. Activity owner validation
        -- =============================================

        v_owner_id :=
            (v_activity ->> 'owner_id')::uuid;

        if v_owner_id is not null then

            perform private.validate_assigned_user(
                v_owner_id
            );

            if not exists (

                select 1
                from public.projects p
                where p.id = p_project_id
                  and (
                      p.project_manager_id = v_owner_id

                      or exists (

                          select 1
                          from public.project_members m
                          where m.project_id = p.id
                            and m.user_id = v_owner_id
                            and m.is_active = true

                      )
                  )

            ) then

                raise exception
                    'Activity owner must belong to the project'
                    using errcode = '22023';

            end if;

        end if;

        -- =============================================
        -- 6. Insert the activity
        -- =============================================

        insert into public.activities (
            id,
            project_id,
            parent_id,
            name,
            description,
            sort_order,
            owner_id,
            responsible,
            department,
            priority,
            status,
            progress,
            planned_completion_date,
            actual_completion_date,
            remarks,
            created_by,
            updated_by
        )
        values (
            coalesce((v_activity ->> 'pending_activity_id')::uuid, gen_random_uuid()),
            p_project_id,
            p_parent_id,
            private.require_record_name(
                v_activity ->> 'name'
            ),
            v_activity ->> 'description',
            v_sort_order,
            v_owner_id,
            private.normalize_responsible(v_activity -> 'responsible'),
            v_activity ->> 'department',
            v_priority,
            v_status,
            v_progress,
            v_planned_date,
            v_actual_date,
            v_activity ->> 'remarks',
            p_user_id,
            p_user_id
        )
        returning id into v_activity_id;

        -- =============================================
        -- 7. Initialize custom field values
        -- =============================================

        for v_upload_id in
            select (x.value #>> '{}')::uuid
            from jsonb_array_elements(coalesce(v_activity -> 'pending_upload_ids', '[]'::jsonb)) x(value)
        loop
            update private.attachment_upload_reservations
            set activity_id = v_activity_id, pending_activity_id = null
            where id = v_upload_id and project_id = p_project_id
              and requested_by = p_user_id and pending_activity_id = v_activity_id
              and finalized_at is null and cancelled_at is null and expires_at > clock_timestamp();
            if not found then
                raise exception 'Invalid pending activity upload' using errcode = '42501';
            end if;
            perform public.finalize_attachment_upload(v_upload_id, null, null, null);
        end loop;
        perform private.initialize_custom_field_values(
            p_project_id,
            v_activity_id,
            coalesce(
                v_activity -> 'custom_fields',
                '{}'::jsonb
            ),
            p_user_id
        );

        -- =============================================
        -- 8. Recursively insert nested sub-parts
        -- =============================================

        if jsonb_array_length(v_children) > 0 then

            perform private.insert_activity_tree(
                p_project_id,
                v_activity_id,
                v_children,
                p_user_id
            );

        end if;

        -- =============================================
        -- 9. Advance sibling position
        -- =============================================

        v_sort_order := v_sort_order + 1;

    end loop;

end;
$$;


ALTER FUNCTION "private"."insert_activity_tree"("p_project_id" "uuid", "p_parent_id" "uuid", "p_activities" "jsonb", "p_user_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "private"."insert_activity_tree"("p_project_id" "uuid", "p_parent_id" "uuid", "p_activities" "jsonb", "p_user_id" "uuid") IS 'Recursively inserts activity trees while preserving existing sibling positions and validating project hierarchy, dates, progress, owners and custom fields.';



CREATE OR REPLACE FUNCTION "private"."insert_custom_field_initial_values"("p_project_id" "uuid", "p_definition_id" "uuid", "p_initial_values" "jsonb", "p_user_id" "uuid") RETURNS integer
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
    v_entry jsonb;
    v_activity_id uuid;
    v_value jsonb;

    v_seen_targets text[] :=
        array[]::text[];

    v_target_key text;
    v_inserted_count integer := 0;
begin

    perform private.require_custom_field_definition(
        p_project_id,
        p_definition_id,
        true
    );


    perform private.require_json_array(
        p_initial_values,
        'Initial custom field values'
    );


    for v_entry in

        select value
        from jsonb_array_elements(
            p_initial_values
        )

    loop

        perform private.require_json_object(
            v_entry,
            'Initial custom field value'
        );


        if exists (
            select 1
            from jsonb_object_keys(v_entry) k(key)
            where k.key not in (
                'activity_id',
                'value'
            )
        ) then

            raise exception
                'Unsupported initial value property'
                using errcode = '22023';

        end if;


        if not (v_entry ? 'activity_id')

           or not (v_entry ? 'value')

        then

            raise exception
                'Each initial value requires activity_id and value'
                using errcode = '22023';

        end if;


        if jsonb_typeof(
            v_entry -> 'activity_id'
        ) not in ('string', 'null') then

            raise exception
                'Activity identifier must be a UUID or null'
                using errcode = '22023';

        end if;


        begin

            v_activity_id :=
                (v_entry ->> 'activity_id')::uuid;

        exception
            when invalid_text_representation then

                raise exception
                    'Invalid activity identifier'
                    using errcode = '22023';

        end;


        v_value := v_entry -> 'value';


        -- Reject duplicate targets.

        v_target_key := coalesce(
            v_activity_id::text,
            'project'
        );


        if v_target_key = any(v_seen_targets) then

            raise exception
                'Duplicate initial value target'
                using errcode = '22023';

        end if;


        v_seen_targets := array_append(
            v_seen_targets,
            v_target_key
        );


        perform private.validate_custom_field_target_value(
            p_project_id,
            v_activity_id,
            p_definition_id,
            v_value
        );


        insert into public.custom_field_values (
            project_id,
            activity_id,
            field_definition_id,
            field_value,
            created_by,
            updated_by
        )
        values (
            p_project_id,
            v_activity_id,
            p_definition_id,
            v_value,
            p_user_id,
            p_user_id
        );


        v_inserted_count :=
            v_inserted_count + 1;

    end loop;


    -- Reject incomplete required field backfill.

    perform private.validate_required_custom_fields(
        p_project_id,
        p_definition_id
    );


    return v_inserted_count;

end;
$$;


ALTER FUNCTION "private"."insert_custom_field_initial_values"("p_project_id" "uuid", "p_definition_id" "uuid", "p_initial_values" "jsonb", "p_user_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "private"."insert_custom_field_initial_values"("p_project_id" "uuid", "p_definition_id" "uuid", "p_initial_values" "jsonb", "p_user_id" "uuid") IS 'Inserts manually supplied initial custom field values and validates required field completeness.';



CREATE OR REPLACE FUNCTION "private"."is_custom_field_value_present"("p_value" "jsonb") RETURNS boolean
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
begin

    if p_value is null
       or p_value = 'null'::jsonb then

        return false;

    end if;

    case jsonb_typeof(p_value)

        when 'string' then

            return (p_value #>> '{}')
                ~ '[^[:space:]]';

        when 'array' then

            return jsonb_array_length(p_value) > 0;

        when 'object' then

            return false;

        when 'boolean' then

            return true;

        when 'number' then

            return true;

        else

            return false;

    end case;

end;
$$;


ALTER FUNCTION "private"."is_custom_field_value_present"("p_value" "jsonb") OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "private"."normalize_custom_field_value"("p_field_type" "public"."custom_field_type", "p_value" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
begin

    -- Preserve all non-file values without modification.

    if p_field_type is distinct from
        'file'::public.custom_field_type then

        return p_value;

    end if;


    -- File values must be JSONB strings.

    if p_value is null

       or jsonb_typeof(p_value)
            is distinct from 'string' then

        raise exception
            'File custom field value must be an attachment UUID'
            using errcode = '22023';

    end if;


    -- Convert every valid PostgreSQL UUID representation
    -- to the canonical lowercase, hyphenated form.

    begin

        return to_jsonb(
            (p_value #>> '{}')::uuid::text
        );

    exception

        when invalid_text_representation then

            raise exception
                'Invalid attachment UUID'
                using errcode = '22023';

    end;

end;
$$;


ALTER FUNCTION "private"."normalize_custom_field_value"("p_field_type" "public"."custom_field_type", "p_value" "jsonb") OWNER TO "postgres";


COMMENT ON FUNCTION "private"."normalize_custom_field_value"("p_field_type" "public"."custom_field_type", "p_value" "jsonb") IS 'Normalizes file custom field attachment UUIDs to canonical JSONB strings while preserving all other field types.';



CREATE OR REPLACE FUNCTION "private"."normalize_custom_field_value_record"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare

    v_field_type public.custom_field_type;

begin

    select d.field_type

    into strict v_field_type

    from public.custom_field_definitions d

    where d.id = new.field_definition_id

      and d.project_id = new.project_id;


    new.field_value :=
        private.normalize_custom_field_value(
            v_field_type,
            new.field_value
        );


    return new;

end;
$$;


ALTER FUNCTION "private"."normalize_custom_field_value_record"() OWNER TO "postgres";


COMMENT ON FUNCTION "private"."normalize_custom_field_value_record"() IS 'Enforces canonical attachment UUID storage across custom field value insertion and update paths.';



CREATE OR REPLACE FUNCTION "private"."normalize_responsible"("p_value" "jsonb") RETURNS "text"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
declare v text;
begin
 if p_value is null or p_value = 'null'::jsonb then return null; end if;
 if jsonb_typeof(p_value) <> 'string' then raise exception 'Responsible must be text' using errcode = '22023'; end if;
 v := nullif(btrim(p_value #>> '{}'), '');
 if char_length(v) > 250 then raise exception 'Responsible must not exceed 250 characters' using errcode = '22023'; end if;
 return v;
end;
$$;


ALTER FUNCTION "private"."normalize_responsible"("p_value" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."parse_input_date"("p_value" "text", "p_label" "text", "p_required" boolean DEFAULT false) RETURNS "date"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $_$
begin
    if p_value is null or btrim(p_value) = '' then

        if p_required then
            raise exception '% is required', p_label
                using errcode = '22023';
        end if;

        return null;
    end if;

    if p_value !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
        raise exception '% must use YYYY-MM-DD format',
            p_label
            using errcode = '22023';
    end if;

    return p_value::date;
end;
$_$;


ALTER FUNCTION "private"."parse_input_date"("p_value" "text", "p_label" "text", "p_required" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."persist_completed_project_report"("p_project_id" "uuid", "p_reason" "text" DEFAULT NULL::"text") RETURNS "public"."project_reports"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_report public.project_reports;

begin

    -- The BEFORE INSERT trigger handles authorization,
    -- project locking, payload construction, identity,
    -- reference generation and integrity hashing.

    insert into public.project_reports (

        project_id,

        generation_reason

    )

    values (

        p_project_id,

        p_reason

    )

    returning *

    into v_report;


    if private.verify_project_report_integrity(
        v_report.id
    ) is distinct from true then

        raise exception
            using
                errcode = '23514',
                message =
                    'Generated report failed integrity verification';

    end if;


    return v_report;

end;
$$;


ALTER FUNCTION "private"."persist_completed_project_report"("p_project_id" "uuid", "p_reason" "text") OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "private"."prepare_project_report_insert"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_project public.projects;

    v_profile public.profiles;

begin

    v_user_id :=
        private.begin_project_mutation(
            new.project_id
        );


    v_project :=
        private.require_active_project(
            new.project_id
        );


    if v_project.status <> 'completed' then

        raise exception
            using
                errcode = '22023',
                message =
                    'Reports require a completed project';

    end if;


    select p.*

    into strict v_profile

    from public.profiles p

    where p.id = v_user_id

      and p.is_active = true

      and p.role = 'project_manager';


    perform private.validate_formal_completion_integrity(
        new.project_id
    );


    if new.generation_reason is not null then

        new.generation_reason :=
            nullif(
                btrim(new.generation_reason),
                ''
            );

    end if;


    if length(new.generation_reason) > 2000 then

        raise exception
            using
                errcode = '22023',
                message =
                    'Report generation reason exceeds 2000 characters';

    end if;


    -- Build the complete authoritative dataset.

    new.report_data :=
        private.build_complete_report_payload(
            new.project_id
        );


    perform private.validate_report_snapshot_payload(

        new.project_id,

        new.report_data

    );


    -- Server-controlled identity and metadata.

    new.id := gen_random_uuid();

    new.generated_at := clock_timestamp();

    new.report_reference :=
        private.generate_project_report_reference(
            new.generated_at
        );

    new.report_type := 'completed_project';

    new.project_code := v_project.project_code;

    new.project_name := v_project.name;

    new.report_title := 'Completed Project Report';

    new.generated_by := v_user_id;

    new.generated_by_name := v_profile.full_name;

    new.generated_by_role := v_profile.role;


    new.data_schema_version :=

        (

            new.report_data #>>
                '{metadata,data_schema_version}'

        )::integer;


    -- Preserve generation metadata inside the hashed payload.

    new.report_data :=

        new.report_data

        || jsonb_build_object(

            'generation',

            jsonb_build_object(

                'report_id', new.id,

                'report_reference',
                    new.report_reference,

                'report_title',
                    new.report_title,

                'generated_at',
                    new.generated_at,

                'generated_by',
                    new.generated_by,

                'generated_by_name',
                    new.generated_by_name,

                'generated_by_role',
                    new.generated_by_role,

                'generation_reason',
                    new.generation_reason

            )

        );


    new.content_hash :=
        private.calculate_report_content_hash(
            new.report_data
        );


    new.content_size_bytes :=
        private.calculate_report_content_size(
            new.report_data
        );


    return new;

end;
$$;


ALTER FUNCTION "private"."prepare_project_report_insert"() OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "private"."protect_completed_activity_structure"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project_id uuid;
    v_project public.projects;

begin

    if tg_op = 'DELETE' then

        v_project_id := old.project_id;

    else

        v_project_id := new.project_id;

    end if;


    select p.*
    into v_project
    from public.projects p
    where p.id = v_project_id;


    if not found
       or v_project.is_deleted
       or v_project.status <> 'completed'
    then

        if tg_op = 'DELETE' then
            return old;
        end if;

        return new;

    end if;


    -- No new activities after completion.

    if tg_op = 'INSERT' then

        raise exception
            using
                errcode = '23514',
                message =
                    'Activities cannot be added to completed projects';

    end if;


    if tg_op = 'DELETE' then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed project activities cannot be physically deleted';

    end if;


    -- Protect hierarchy and activity execution state.

    if new.parent_id
        is distinct from old.parent_id

    or new.sort_order
        is distinct from old.sort_order

    or new.status
        is distinct from old.status

    or new.progress
        is distinct from old.progress

    then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed project activity structure and execution state are locked';

    end if;


    -- Soft deletion is checked at transaction end.
    -- This preserves the existing cascading project
    -- deletion workflow, which deletes the project last.

    return new;

end;
$$;


ALTER FUNCTION "private"."protect_completed_activity_structure"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."protect_completed_project_status"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$

begin

    if old.status = 'completed'

       and new.status <> 'completed'
       and not (new.status = 'in_progress' and new.actual_completion_date is null
         and coalesce(current_setting('pms.reopen_project', true), '') = old.id::text
         and private.can_manage_project(old.id))

    then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects cannot be reopened';

    end if;

    return new;

end;
$$;


ALTER FUNCTION "private"."protect_completed_project_status"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."protect_custom_field_definition"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare
    v_has_values boolean;
    v_has_locked_values boolean;
begin

    -- Definitions must be retained permanently.
    -- Use soft deactivation instead of physical deletion.

    if tg_op = 'DELETE' then

        raise exception
            'Custom field definitions cannot be permanently deleted'
            using errcode = '42501';

    end if;


    -- Preserve immutable identity and creation metadata.

    if new.id is distinct from old.id

       or new.project_id
           is distinct from old.project_id

       or new.field_key
           is distinct from old.field_key

       or new.created_by
           is distinct from old.created_by

       or new.created_at
           is distinct from old.created_at

    then

        raise exception
            'Custom field definition identity cannot change'
            using errcode = '23514';

    end if;


    select

        exists (

            select 1
            from public.custom_field_values v
            where v.field_definition_id = old.id

        ),

        exists (

            select 1
            from public.custom_field_values v
            where v.field_definition_id = old.id
              and v.is_locked = true

        )

    into
        v_has_values,
        v_has_locked_values;


    -- Preserve immutable planned-date definitions.

    if v_has_locked_values then

        if new.field_type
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


    -- Protect ordinary populated field definitions.

    if v_has_values

       and (

           new.field_type
               is distinct from old.field_type

           or new.field_scope
               is distinct from old.field_scope

       )

    then

        raise exception
            'Cannot change the type or scope of a field containing values'
            using errcode = '23514';

    end if;


    -- Prevent incompatible option changes.

    if new.options
        is distinct from old.options

       or new.field_type
        is distinct from old.field_type

    then

        perform private.validate_custom_field_option_compatibility(
            old.project_id,
            old.id,
            new.field_type,
            new.options
        );

    end if;


    return new;

end;
$$;


ALTER FUNCTION "private"."protect_custom_field_definition"() OWNER TO "postgres";


COMMENT ON FUNCTION "private"."protect_custom_field_definition"() IS 'Protects permanent field identity, historical definitions, populated field types and scopes, selectable options and immutable planned dates.';



CREATE OR REPLACE FUNCTION "private"."protect_custom_field_revision_history"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin

    if tg_op in ('DELETE', 'TRUNCATE') then

        raise exception
            'Custom field revision history cannot be removed'
            using errcode = '42501';

    end if;

    if tg_op = 'UPDATE' then

        if new.revision <> old.revision + 1 then

            raise exception
                'Custom field revisions must increase by one'
                using errcode = '23514';

        end if;

        if new.project_id
            is distinct from old.project_id

        or new.field_definition_id
            is distinct from old.field_definition_id

        then

            raise exception
                'Custom field revision identity cannot change'
                using errcode = '23514';

        end if;

        -- The target-level table also contains activity_id.

        if tg_table_name =
            'custom_field_value_revisions'
        then

            if (to_jsonb(new) -> 'activity_id')
                is distinct from
               (to_jsonb(old) -> 'activity_id')
            then

                raise exception
                    'Custom field target identity cannot change'
                    using errcode = '23514';

            end if;

        end if;

    end if;

    return new;

end;
$$;


ALTER FUNCTION "private"."protect_custom_field_revision_history"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."protect_custom_field_value"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $_$
declare
    v_field_type public.custom_field_type;
    v_field_scope public.custom_field_scope;
    v_is_active boolean;
    v_is_required boolean;
    v_date_text text;
    v_date date;
begin

    if tg_op = 'DELETE' then

        if old.is_locked then
            raise exception
                'Locked planned-date values cannot be deleted'
                using errcode = '42501';
        end if;

        select
            d.is_required,
            d.is_active
        into
            v_is_required,
            v_is_active
        from public.custom_field_definitions d
        where d.id = old.field_definition_id
          and d.project_id = old.project_id
        for update;

        if not found then
            raise exception
                'Custom field definition not found'
                using errcode = '23514';
        end if;

        if v_is_required then
            raise exception
                'Required custom field values cannot be removed'
                using errcode = '23514';
        end if;

        if not v_is_active then
            raise exception
                'Historical values of inactive fields cannot be removed'
                using errcode = '42501';
        end if;

        return old;

    end if;


    -- Preserve existing update protection.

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


    -- Preserve permanent planned-date locking.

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


CREATE OR REPLACE FUNCTION "private"."protect_project_closure_history"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$

begin

    if tg_op in ('DELETE', 'TRUNCATE') then

        raise exception
            using
                errcode = '42501',
                message =
                    'Project closure history cannot be deleted';

    end if;


    if new.project_id
        is distinct from old.project_id

    or new.closed_by
        is distinct from old.closed_by

    or new.closed_at
        is distinct from old.closed_at

    then

        raise exception
            using
                errcode = '23514',
                message =
                    'Original project closure identity is immutable';

    end if;

    return new;

end;
$$;


ALTER FUNCTION "private"."protect_project_closure_history"() OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "private"."protect_project_report_snapshot"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin

    raise exception
        using
            errcode = '42501',
            message =
                'Generated report snapshots are immutable';

end;
$$;


ALTER FUNCTION "private"."protect_project_report_snapshot"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."record_custom_field_mutation_revision"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_project_id uuid;
    v_activity_id uuid;
    v_definition_id uuid;
begin

    -- Ignore updates that do not change the saved value.

    if tg_op = 'UPDATE' then

        if new.field_value
            is not distinct from old.field_value
        then
            return new;
        end if;

    end if;


    -- DELETE must use OLD because the saved row
    -- will no longer exist.

    if tg_op = 'DELETE' then

        v_project_id := old.project_id;
        v_activity_id := old.activity_id;
        v_definition_id := old.field_definition_id;

    else

        v_project_id := new.project_id;
        v_activity_id := new.activity_id;
        v_definition_id := new.field_definition_id;

    end if;


    -- Increment the specific target revision.

    insert into private.custom_field_value_revisions
        as r (
            project_id,
            activity_id,
            field_definition_id,
            revision,
            updated_at
        )
    values (
        v_project_id,
        v_activity_id,
        v_definition_id,
        1,
        clock_timestamp()
    )

    on conflict on constraint
        cf_value_revision_unique_target

    do update set

        revision = r.revision + 1,

        updated_at = clock_timestamp();


    -- Increment the aggregate definition revision.

    insert into private.custom_field_definition_revisions
        as r (
            project_id,
            field_definition_id,
            revision,
            updated_at
        )
    values (
        v_project_id,
        v_definition_id,
        1,
        clock_timestamp()
    )

    on conflict on constraint
        cf_definition_revision_pk

    do update set

        revision = r.revision + 1,

        updated_at = clock_timestamp();


    if tg_op = 'DELETE' then
        return old;
    end if;

    return new;

end;
$$;


ALTER FUNCTION "private"."record_custom_field_mutation_revision"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."require_accessible_project_report"("p_report_id" "uuid") RETURNS "public"."project_reports"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_report public.project_reports;
begin

    perform private.require_active_user();

    select r.*
    into v_report
    from public.project_reports r
    where r.id = p_report_id
      and private.can_access_project(r.project_id);

    if not found then

        raise exception
            using
                errcode = '42501',
                message = 'Project report access denied';

    end if;

    return v_report;

end;
$$;


ALTER FUNCTION "private"."require_accessible_project_report"("p_report_id" "uuid") OWNER TO "postgres";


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



CREATE OR REPLACE FUNCTION "private"."require_custom_field_definition"("p_project_id" "uuid", "p_definition_id" "uuid", "p_require_active" boolean DEFAULT true) RETURNS "public"."custom_field_definitions"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare
    v_definition public.custom_field_definitions%rowtype;
begin

    perform private.require_active_project(
        p_project_id
    );

    select d.*
    into v_definition
    from public.custom_field_definitions d
    where d.id = p_definition_id
      and d.project_id = p_project_id;

    if not found then
        raise exception
            'Custom field definition not found in this project'
            using errcode = '22023';
    end if;

    if p_require_active
       and not v_definition.is_active then

        raise exception
            'Custom field definition is inactive'
            using errcode = '22023';

    end if;

    return v_definition;

end;
$$;


ALTER FUNCTION "private"."require_custom_field_definition"("p_project_id" "uuid", "p_definition_id" "uuid", "p_require_active" boolean) OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "private"."require_editable_activity_structure"("p_project_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare
    v_project public.projects%rowtype;
begin

    v_project :=
        private.require_active_project(p_project_id);

    if v_project.status in ('completed', 'cancelled') then

        raise exception
            'Activity structure cannot be modified in a completed or cancelled project'
            using errcode = '22023';

    end if;

end;
$$;


ALTER FUNCTION "private"."require_editable_activity_structure"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."require_json_array"("p_value" "jsonb", "p_label" "text") RETURNS "void"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
begin
    if jsonb_typeof(p_value)
       is distinct from 'array'
    then
        raise exception '% must be a JSON array', p_label
            using errcode = '22023';
    end if;
end;
$$;


ALTER FUNCTION "private"."require_json_array"("p_value" "jsonb", "p_label" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."require_json_object"("p_value" "jsonb", "p_label" "text") RETURNS "void"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
begin
    if jsonb_typeof(p_value)
       is distinct from 'object'
    then
        raise exception '% must be a JSON object', p_label
            using errcode = '22023';
    end if;
end;
$$;


ALTER FUNCTION "private"."require_json_object"("p_value" "jsonb", "p_label" "text") OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "private"."require_project_read_access"("p_project_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin

    perform private.require_active_user();

    if not coalesce(
        private.can_access_project(p_project_id),
        false
    ) then

        raise exception
            using
                errcode = '42501',
                message = 'Project access denied';

    end if;

end;
$$;


ALTER FUNCTION "private"."require_project_read_access"("p_project_id" "uuid") OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "private"."require_report_project_access"("p_project_id" "uuid") RETURNS "public"."projects"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_project public.projects;
begin

    perform private.require_active_user();

    if p_project_id is null

       or not coalesce(
           private.can_access_project(p_project_id),
           false
       )

    then

        raise exception
            using
                errcode = '42501',
                message = 'Project report access denied';

    end if;

    v_project :=
        private.require_active_project(p_project_id);

    return v_project;

end;
$$;


ALTER FUNCTION "private"."require_report_project_access"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."rls_can_read_activity_target"("p_project_id" "uuid", "p_activity_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    select

        private.rls_can_read_project(p_project_id)

        and (

            p_activity_id is null

            or exists (

                select 1

                from public.activities a

                where a.id = p_activity_id

                  and a.project_id = p_project_id

                  and not a.is_deleted

            )

        );

$$;


ALTER FUNCTION "private"."rls_can_read_activity_target"("p_project_id" "uuid", "p_activity_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "private"."rls_can_read_activity_target"("p_project_id" "uuid", "p_activity_id" "uuid") IS 'RLS-only visibility check for project-level and nondeleted activity-level records.';



CREATE OR REPLACE FUNCTION "private"."rls_can_read_completed_project"("p_project_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    select

        private.rls_can_read_project(p_project_id)

        and exists (

            select 1

            from public.projects p

            where p.id = p_project_id

              and not p.is_deleted

              and p.status = 'completed'

        );

$$;


ALTER FUNCTION "private"."rls_can_read_completed_project"("p_project_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "private"."rls_can_read_completed_project"("p_project_id" "uuid") IS 'RLS-only visibility check for completed project closure and report records.';



CREATE OR REPLACE FUNCTION "private"."rls_can_read_custom_field_value"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    select

        private.rls_can_read_activity_target(

            p_project_id,

            p_activity_id

        )

        and exists (

            select 1

            from public.custom_field_definitions d

            where d.id = p_definition_id

              and d.project_id = p_project_id

              and d.is_active

              and (

                  d.field_scope::text = 'both'

                  or (

                      p_activity_id is null

                      and d.field_scope::text = 'project'

                  )

                  or (

                      p_activity_id is not null

                      and d.field_scope::text = 'activity'

                  )

              )

        );

$$;


ALTER FUNCTION "private"."rls_can_read_custom_field_value"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "private"."rls_can_read_custom_field_value"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid") IS 'RLS-only custom field visibility check covering project access, active definition and field scope.';



CREATE OR REPLACE FUNCTION "private"."rls_can_read_project"("p_project_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    select coalesce(

        private.can_access_project(p_project_id),

        false

    );

$$;


ALTER FUNCTION "private"."rls_can_read_project"("p_project_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "private"."rls_can_read_project"("p_project_id" "uuid") IS 'RLS-only project visibility check using existing project authorization rules.';



CREATE OR REPLACE FUNCTION "private"."rls_has_active_profile"() RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    select exists (

        select 1

        from public.profiles p

        where p.id = auth.uid()

          and p.is_active

    );

$$;


ALTER FUNCTION "private"."rls_has_active_profile"() OWNER TO "postgres";


COMMENT ON FUNCTION "private"."rls_has_active_profile"() IS 'RLS-only active profile check for the current authenticated identity.';



CREATE OR REPLACE FUNCTION "private"."rollup_activity_completion"("p_project_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
DECLARE
  actor uuid;
  node record;
  total bigint;
  finished bigint;
  started bigint;
  latest date;
  next_status public.activity_status;
  next_date date;
  next_progress numeric;
  project_row public.projects;
BEGIN
  actor := private.begin_project_mutation(p_project_id);
  SELECT * INTO project_row FROM public.projects WHERE id=p_project_id;
  IF project_row.status IN ('cancelled','completed') THEN RETURN; END IF;
  FOR node IN
    WITH RECURSIVE tree AS (
      SELECT a.id, 0 AS depth FROM private.get_eligible_activities(p_project_id) a WHERE a.parent_id IS NULL
      UNION ALL
      SELECT a.id, t.depth+1 FROM private.get_eligible_activities(p_project_id) a JOIN tree t ON a.parent_id=t.id
    ) SELECT t.id FROM tree t ORDER BY t.depth DESC
  LOOP
    SELECT count(*), count(*) FILTER (WHERE status='completed'),
      count(*) FILTER (WHERE status<>'not_started' OR progress>0), max(actual_completion_date)
    INTO total,finished,started,latest
    FROM public.activities WHERE project_id=p_project_id AND parent_id=node.id AND NOT is_deleted AND status<>'cancelled';
    IF total=0 THEN CONTINUE; END IF;
    next_status := CASE WHEN total=finished THEN 'completed'::public.activity_status WHEN started=0 THEN 'not_started'::public.activity_status ELSE 'in_progress'::public.activity_status END;
    next_date := CASE WHEN total=finished THEN latest ELSE NULL END;
    next_progress := CASE WHEN total=finished THEN 100 ELSE 0 END;
    UPDATE public.activities SET status=next_status,actual_completion_date=next_date,progress=next_progress,updated_by=actor
    WHERE id=node.id AND (status,actual_completion_date,progress) IS DISTINCT FROM (next_status,next_date,next_progress);
  END LOOP;
  SELECT count(*), count(*) FILTER (WHERE status='completed'), max(actual_completion_date)
  INTO total,finished,latest FROM private.get_eligible_activities(p_project_id);
  IF total>0 AND total=finished THEN
    UPDATE public.projects SET status='completed',actual_completion_date=greatest(latest,actual_start_date),updated_by=actor WHERE id=p_project_id;
  END IF;
END;
$$;


ALTER FUNCTION "private"."rollup_activity_completion"("p_project_id" "uuid") OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "private"."soft_delete_activity_records"("p_project_id" "uuid", "p_activity_ids" "uuid"[], "p_user_id" "uuid", "p_reason" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare

    v_activity_count integer := 0;
    v_attachment_count integer := 0;
    v_dependency_count integer := 0;

    v_reason text;

begin

    v_reason :=
        private.require_deletion_reason(p_reason);

    if p_activity_ids is null then

        raise exception
            'Activity deletion identifiers are required'
            using errcode = '22023';

    end if;


    -- =============================================
    -- 1. Deactivate affected dependencies
    -- =============================================

    v_dependency_count :=
        private.deactivate_activity_dependencies(
            p_project_id,
            p_activity_ids,
            p_user_id
        );


    -- =============================================
    -- 2. Soft-delete associated attachments
    -- =============================================

    update public.attachments a

    set
        is_deleted = true,
        deleted_at = clock_timestamp(),
        deleted_by = p_user_id,
        deletion_reason = v_reason

    where a.project_id = p_project_id
      and a.activity_id = any(p_activity_ids)
      and a.is_deleted = false;

    get diagnostics v_attachment_count = row_count;


    -- =============================================
    -- 3. Soft-delete activities
    -- =============================================

    update public.activities a

    set
        is_deleted = true,
        deleted_at = clock_timestamp(),
        deleted_by = p_user_id,
        deletion_reason = v_reason,
        updated_by = p_user_id

    where a.project_id = p_project_id
      and a.id = any(p_activity_ids)
      and a.is_deleted = false;

    get diagnostics v_activity_count = row_count;


    -- =============================================
    -- 4. Return deletion summary
    -- =============================================

    return jsonb_build_object(

        'activities_deleted',
            v_activity_count,

        'attachments_deleted',
            v_attachment_count,

        'dependencies_deactivated',
            v_dependency_count

    );

end;
$$;


ALTER FUNCTION "private"."soft_delete_activity_records"("p_project_id" "uuid", "p_activity_ids" "uuid"[], "p_user_id" "uuid", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_activity_creation_context"("p_project_id" "uuid", "p_parent_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare

    v_project public.projects%rowtype;
    v_parent public.activities%rowtype;

begin

    v_project :=
        private.require_active_project(
            p_project_id
        );

    -- Prevent structural changes to cancelled projects.

    if v_project.status = 'cancelled' then

        raise exception
            'New activities cannot be added to a cancelled project'
            using errcode = '22023';

    end if;

    if p_parent_id is not null then

        -- Verify that the parent exists, belongs to
        -- this project and has not been deleted.

        v_parent :=
            private.require_active_activity(
                p_project_id,
                p_parent_id
            );

        -- Check the complete ancestor chain.

        if exists (

            with recursive ancestors as (

                select
                    a.id,
                    a.parent_id,
                    a.status,
                    a.is_deleted
                from public.activities a
                where a.id = p_parent_id
                  and a.project_id = p_project_id

                union all

                select
                    a.id,
                    a.parent_id,
                    a.status,
                    a.is_deleted
                from public.activities a
                join ancestors x
                    on a.id = x.parent_id
                where a.project_id = p_project_id

            )

            select 1
            from ancestors
            where is_deleted = true
               or status = 'cancelled'

        ) then

            raise exception
                'Activities cannot be added beneath a cancelled or deleted activity'
                using errcode = '22023';

        end if;

    end if;

end;
$$;


ALTER FUNCTION "private"."validate_activity_creation_context"("p_project_id" "uuid", "p_parent_id" "uuid") OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "private"."validate_activity_owner"("p_project_id" "uuid", "p_owner_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
begin

    -- Activities may remain unassigned.

    if p_owner_id is null then
        return;
    end if;

    -- Owner must have an active user profile.

    perform private.validate_assigned_user(
        p_owner_id
    );

    -- Owner must belong to the project.

    if not exists (

        select 1
        from public.projects p

        where p.id = p_project_id
          and p.is_deleted = false

          and (

              p.project_manager_id = p_owner_id

              or exists (

                  select 1
                  from public.project_members m

                  where m.project_id = p.id
                    and m.user_id = p_owner_id
                    and m.is_active = true

              )

          )

    ) then

        raise exception
            'Activity owner must belong to the project'
            using errcode = '22023';

    end if;

end;
$$;


ALTER FUNCTION "private"."validate_activity_owner"("p_project_id" "uuid", "p_owner_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_activity_structure_branch"("p_project_id" "uuid", "p_parent_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare
    v_restricted boolean;
begin

    -- NULL represents the project root.

    if p_parent_id is null then
        return;
    end if;

    perform private.require_active_activity(
        p_project_id,
        p_parent_id
    );

    with recursive ancestors as (

        select
            a.id,
            a.parent_id,
            a.status,
            a.is_deleted

        from public.activities a

        where a.id = p_parent_id
          and a.project_id = p_project_id

        union

        select
            a.id,
            a.parent_id,
            a.status,
            a.is_deleted

        from public.activities a

        join ancestors x
            on a.id = x.parent_id

        where a.project_id = p_project_id

    )

    select exists (

        select 1
        from ancestors

        where is_deleted = true
           or status in ('completed', 'cancelled')

    )
    into v_restricted;

    if v_restricted then

        raise exception
            'Activity structure cannot be modified beneath a completed, cancelled or deleted activity'
            using errcode = '22023';

    end if;

end;
$$;


ALTER FUNCTION "private"."validate_activity_structure_branch"("p_project_id" "uuid", "p_parent_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_activity_update_fields"("p_changes" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
declare

    v_key text;
    v_value jsonb;

begin

    perform private.require_json_object(
        p_changes,
        'Activity changes'
    );

    for v_key, v_value in

        select key, value
        from jsonb_each(p_changes)

    loop

        -- Permanently locked planned date.

        if v_key = 'planned_completion_date' then

            raise exception
                'Activity planned completion date is permanently locked'
                using errcode = '23514';

        end if;

        -- Explicit editable field allowlist.

        if v_key not in (
            'name',
            'description',
            'owner_id',
            'responsible',
            'department',
            'priority',
            'status',
            'progress',
            'actual_completion_date',
            'remarks'
        ) then

            raise exception
                'Activity field "%" cannot be updated through this operation',
                v_key
                using errcode = '22023';

        end if;

        -- Progress must be a JSON number.

        if v_key = 'progress' then

            if jsonb_typeof(v_value)
               is distinct from 'number'
            then

                raise exception
                    'Activity progress must be numeric'
                    using errcode = '22023';

            end if;

        else

            -- Other editable fields accept strings
            -- or JSON null, subject to field validation.

            if jsonb_typeof(v_value)
               not in ('string', 'null')
            then

                raise exception
                    'Activity field "%" must be a string or null',
                    v_key
                    using errcode = '22023';

            end if;

        end if;

    end loop;

end;
$$;


ALTER FUNCTION "private"."validate_activity_update_fields"("p_changes" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_activity_update_state"("p_existing" "public"."activities", "p_updated" "public"."activities", "p_changes" "jsonb") RETURNS "public"."activities"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
declare

    v_result public.activities%rowtype;
    v_project public.projects%rowtype;

    v_has_children boolean;
    v_has_unfinished_descendants boolean;
    v_has_restricted_ancestor boolean;

begin

    v_result := p_updated;

    v_project :=
        private.require_active_project(
            p_existing.project_id
        );

    -- Prevent activity status or progress changes
    -- after the main project has been completed.

    if v_project.status = 'completed'

       and (

           v_result.status
               is distinct from p_existing.status

           or v_result.progress
               is distinct from p_existing.progress

       )

    then

        raise exception
            'Activity status and progress cannot be changed after project completion'
            using errcode = '22023';

    end if;

    -- Required activity fields.

    if v_result.status is null then

        raise exception
            'Activity status is required'
            using errcode = '22023';

    end if;

    if v_result.priority is null then

        raise exception
            'Activity priority is required'
            using errcode = '22023';

    end if;

    -- Validate actual completion date.

    perform private.validate_actual_dates(
        null::date,
        v_result.actual_completion_date
    );

    -- Validate owner only when explicitly submitted.

    if p_changes ? 'owner_id' then

        perform private.validate_activity_owner(
            v_result.project_id,
            v_result.owner_id
        );

    end if;

    -- Detect existing non-deleted children.

    select exists (

        select 1
        from public.activities a

        where a.project_id = p_existing.project_id
          and a.parent_id = p_existing.id
          and a.is_deleted = false

    )
    into v_has_children;

    -- Parent progress cannot be manually edited.

    if v_has_children
       and p_changes ? 'progress'
    then

        raise exception
            'Parent activity progress is calculated from descendants'
            using errcode = '22023';

    end if;

    -- Validate submitted or existing stored progress.

    v_result.progress :=
        private.validate_progress(
            v_result.progress
        );

    -- Check ancestor restrictions when changing
    -- activity status or progress.

    if v_result.status
           is distinct from p_existing.status

       or v_result.progress
           is distinct from p_existing.progress

    then

        with recursive ancestors as (

            select
                a.id,
                a.parent_id,
                a.status,
                a.is_deleted

            from public.activities a

            where a.id = p_existing.parent_id
              and a.project_id = p_existing.project_id

            union all

            select
                a.id,
                a.parent_id,
                a.status,
                a.is_deleted

            from public.activities a

            join ancestors x
                on a.id = x.parent_id

            where a.project_id = p_existing.project_id

        )

        select exists (

            select 1
            from ancestors

            where is_deleted = true
               or status in ('completed', 'cancelled')

        )
        into v_has_restricted_ancestor;

        if v_has_restricted_ancestor then

            raise exception
                'Activity status or progress cannot be changed beneath a completed, cancelled or deleted ancestor'
                using errcode = '22023';

        end if;

    end if;

    -- =============================================
    -- Completed activity validation
    -- =============================================

    if v_result.status = 'completed' then

        if v_result.actual_completion_date is null then

            raise exception
                'Completed activity requires an actual completion date'
                using errcode = '22023';

        end if;

        -- Validate all eligible descendants.
        -- Deleted and cancelled branches are excluded.

        if v_has_children then

            with recursive descendants as (

                select
                    a.id,
                    a.status

                from public.activities a

                where a.project_id = p_existing.project_id
                  and a.parent_id = p_existing.id
                  and a.is_deleted = false
                  and a.status <> 'cancelled'

                union all

                select
                    a.id,
                    a.status

                from public.activities a

                join descendants d
                    on a.parent_id = d.id

                where a.project_id = p_existing.project_id
                  and a.is_deleted = false
                  and a.status <> 'cancelled'

            )

            select exists (

                select 1
                from descendants
                where status <> 'completed'

            )
            into v_has_unfinished_descendants;

            if v_has_unfinished_descendants then

                raise exception
                    'Activity cannot be completed while eligible descendants remain unfinished'
                    using errcode = '22023';

            end if;

        end if;

        -- Completed activity stored progress is 100%.

        v_result.progress := 100;

    -- =============================================
    -- Reopening a completed activity
    -- =============================================

    elsif p_existing.status = 'completed' then

        -- Parent progress returns to calculated mode.

        if v_has_children then

            v_result.progress := 0;

        elsif not (p_changes ? 'progress') then

            -- Require an explicit new progress value
            -- when reopening a completed leaf.

            raise exception
                'Reopening a completed leaf activity requires an explicit progress value'
                using errcode = '22023';

        end if;

        -- Actual dates remain manually controlled.
        -- No automatic date clearing is performed.

    end if;

    return v_result;

end;
$$;


ALTER FUNCTION "private"."validate_activity_update_state"("p_existing" "public"."activities", "p_updated" "public"."activities", "p_changes" "jsonb") OWNER TO "postgres";


COMMENT ON FUNCTION "private"."validate_activity_update_state"("p_existing" "public"."activities", "p_updated" "public"."activities", "p_changes" "jsonb") IS 'Validates activity status, actual dates, owner assignment, progress and ancestor or descendant restrictions.';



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


CREATE OR REPLACE FUNCTION "private"."validate_assigned_user"("p_user_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
begin
    if p_user_id is null then
        raise exception 'Assigned user ID is required'
            using errcode = '22023';
    end if;

    if not exists (
        select 1
        from public.profiles p
        where p.id = p_user_id
          and p.is_active = true
    ) then
        raise exception 'Assigned user must have an active profile'
            using errcode = '22023';
    end if;
end;
$$;


ALTER FUNCTION "private"."validate_assigned_user"("p_user_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_attachment_target"("p_project_id" "uuid", "p_activity_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin

    perform private.require_active_project(
        p_project_id
    );

    if p_activity_id is not null then

        perform private.require_active_activity(
            p_project_id,
            p_activity_id
        );

    end if;

end;
$$;


ALTER FUNCTION "private"."validate_attachment_target"("p_project_id" "uuid", "p_activity_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_attachment_upload_input"("p_file_name" "text", "p_mime_type" "text", "p_file_size_bytes" bigint) RETURNS "void"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin

    if p_file_name is null
       or length(btrim(p_file_name)) not between 1 and 255
       or strpos(p_file_name, '/') > 0
       or strpos(p_file_name, chr(92)) > 0
       or p_file_name ~ '[[:cntrl:]]'
       or btrim(p_file_name) in ('.', '..')
    then

        raise exception using
            errcode = '22023',
            message = 'Invalid attachment filename';

    end if;


    if p_file_size_bytes is null
       or p_file_size_bytes not between 1 and 26214400
    then

        raise exception using
            errcode = '22023',
            message = 'Attachment exceeds allowed file size';

    end if;


    if not exists (

        select 1
        from storage.buckets b
        where b.id = 'project-attachments'
          and p_mime_type = any(b.allowed_mime_types)

    ) then

        raise exception using
            errcode = '22023',
            message = 'Unsupported attachment file type';

    end if;

end;
$$;


ALTER FUNCTION "private"."validate_attachment_upload_input"("p_file_name" "text", "p_mime_type" "text", "p_file_size_bytes" bigint) OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "private"."validate_completed_project_integrity"("p_project_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project public.projects;
    v_closure public.project_closure_details;

    v_eligible_count bigint;
    v_incomplete_count bigint;
    v_latest_actual_date date;

begin

    if p_project_id is null then
        return;
    end if;


    select p.*
    into v_project
    from public.projects p
    where p.id = p_project_id;


    -- Deleted and noncompleted projects do not
    -- require completed-project integrity validation.

    if not found then
        return;
    end if;

    if v_project.is_deleted
       or v_project.status <> 'completed'
    then
        return;
    end if;


    -- Actual project completion date is mandatory.

    if v_project.actual_completion_date is null then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects require an actual completion date';

    end if;


    perform private.validate_actual_dates(

        v_project.actual_start_date,

        v_project.actual_completion_date

    );


    -- Validate all eligible activities.

    select

        count(*),

        count(*) filter (

            where a.status <> 'completed'

               or a.actual_completion_date is null

               or a.progress <> 100

               or a.actual_completion_date >
                    private.application_today()

        ),

        max(a.actual_completion_date)

    into

        v_eligible_count,

        v_incomplete_count,

        v_latest_actual_date

    from private.get_eligible_activities(
        p_project_id
    ) e

    join public.activities a
        on a.id = e.id;


    if v_eligible_count = 0 then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects require eligible activities';

    end if;


    if v_incomplete_count > 0 then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects cannot contain incomplete eligible activities';

    end if;


    -- Project completion cannot precede
    -- the latest eligible activity completion.

    if v_latest_actual_date is not null

       and v_project.actual_completion_date
           < v_latest_actual_date

    then

        raise exception
            using
                errcode = '23514',
                message =
                    'Project completion cannot precede eligible activity completion';

    end if;


    -- Required custom fields must remain valid.



end;
$$;


ALTER FUNCTION "private"."validate_completed_project_integrity"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_custom_field_creation_payload"("p_definition" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $_$
declare
    v_key text;
    v_type public.custom_field_type;
    v_scope public.custom_field_scope;
    v_options jsonb;
begin

    perform private.require_json_object(
        p_definition,
        'Custom field definition'
    );


    -- Reject unsupported or protected properties.

    if exists (
        select 1
        from jsonb_object_keys(p_definition) k(key)
        where k.key not in (
            'field_key',
            'field_label',
            'description',
            'field_type',
            'field_scope',
            'is_required',
            'options'
        )
    ) then

        raise exception
            'Unsupported custom field definition property'
            using errcode = '22023';

    end if;


    -- Validate required string properties.

    if jsonb_typeof(
        p_definition -> 'field_key'
    ) is distinct from 'string'

       or jsonb_typeof(
           p_definition -> 'field_label'
       ) is distinct from 'string'

       or jsonb_typeof(
           p_definition -> 'field_type'
       ) is distinct from 'string'

       or jsonb_typeof(
           p_definition -> 'field_scope'
       ) is distinct from 'string'

    then

        raise exception
            'Field key, label, type and scope are required strings'
            using errcode = '22023';

    end if;


    v_key := p_definition ->> 'field_key';

    if v_key !~ '^[a-z][a-z0-9_]{0,63}$' then

        raise exception
            'Field key must contain 1 to 64 lowercase letters, numbers or underscores and start with a letter'
            using errcode = '22023';

    end if;


    perform private.require_record_name(
        p_definition ->> 'field_label'
    );


    if (p_definition ->> 'field_label')
        !~ '[^[:space:]]' then

        raise exception
            'Field label cannot contain only whitespace'
            using errcode = '22023';

    end if;


    if p_definition ? 'description'

       and jsonb_typeof(
           p_definition -> 'description'
       ) not in ('string', 'null')

    then

        raise exception
            'Field description must be text or null'
            using errcode = '22023';

    end if;


    if length(
        p_definition ->> 'description'
    ) > 10000 then

        raise exception
            'Field description cannot exceed 10000 characters'
            using errcode = '22023';

    end if;


    if p_definition ? 'is_required'

       and jsonb_typeof(
           p_definition -> 'is_required'
       ) is distinct from 'boolean'

    then

        raise exception
            'Required status must be a boolean'
            using errcode = '22023';

    end if;


    begin

        v_type :=
            (p_definition ->> 'field_type')
                ::public.custom_field_type;

        v_scope :=
            (p_definition ->> 'field_scope')
                ::public.custom_field_scope;

    exception
        when invalid_text_representation then

            raise exception
                'Unsupported custom field type or scope'
                using errcode = '22023';

    end;


    v_options := coalesce(
        p_definition -> 'options',
        '[]'::jsonb
    );


    perform private.validate_custom_field_options(
        v_type,
        v_options
    );

end;
$_$;


ALTER FUNCTION "private"."validate_custom_field_creation_payload"("p_definition" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_custom_field_definition_transition"("p_existing" "public"."custom_field_definitions", "p_updated" "public"."custom_field_definitions") RETURNS "void"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare
    v_has_values boolean;
    v_has_locked_values boolean;
begin

    -- Validate immutable definition identity.

    if p_updated.id
        is distinct from p_existing.id

       or p_updated.project_id
        is distinct from p_existing.project_id

       or p_updated.field_key
        is distinct from p_existing.field_key

       or p_updated.created_by
        is distinct from p_existing.created_by

       or p_updated.created_at
        is distinct from p_existing.created_at

    then

        raise exception
            'Custom field definition identity cannot change'
            using errcode = '23514';

    end if;


    if not p_existing.is_active then

        raise exception
            'Inactive custom field definitions cannot be edited'
            using errcode = '22023';

    end if;


    if p_updated.is_active
        is distinct from p_existing.is_active then

        raise exception
            'Use the dedicated field deactivation workflow'
            using errcode = '22023';

    end if;


    -- Validate required configuration properties.

    if p_updated.field_type is null

       or p_updated.field_scope is null

       or p_updated.is_required is null

       or p_updated.sort_order is null

       or p_updated.sort_order < 0

    then

        raise exception
            'Invalid custom field configuration'
            using errcode = '22023';

    end if;


    perform private.require_record_name(
        p_updated.field_label
    );


    if p_updated.field_label
        !~ '[^[:space:]]' then

        raise exception
            'Field label cannot contain only whitespace'
            using errcode = '22023';

    end if;


    if length(p_updated.description) > 10000 then

        raise exception
            'Field description cannot exceed 10000 characters'
            using errcode = '22023';

    end if;


    -- Include all stored values, including historical values.

    select

        exists (
            select 1
            from public.custom_field_values v
            where v.field_definition_id =
                p_existing.id
        ),

        exists (
            select 1
            from public.custom_field_values v
            where v.field_definition_id =
                p_existing.id
              and v.is_locked
        )

    into
        v_has_values,
        v_has_locked_values;


    -- Preserve existing planned-date protections.

    if v_has_locked_values

       and (

           p_updated.field_type
               is distinct from p_existing.field_type

           or p_updated.field_scope
               is distinct from p_existing.field_scope

       )

    then

        raise exception
            'Cannot change the type or scope of a locked planned-date field'
            using errcode = '42501';

    end if;


    -- Ordinary fields containing values also have
    -- protected types and scopes.

    if v_has_values

       and (

           p_updated.field_type
               is distinct from p_existing.field_type

           or p_updated.field_scope
               is distinct from p_existing.field_scope

       )

    then

        raise exception
            'Cannot change the type or scope of a field containing values'
            using errcode = '23514';

    end if;


    -- Validate changed option configurations.

    if p_updated.options
        is distinct from p_existing.options

       or p_updated.field_type
        is distinct from p_existing.field_type

    then

        perform private.validate_custom_field_option_compatibility(
            p_existing.project_id,
            p_existing.id,
            p_updated.field_type,
            p_updated.options
        );

    end if;

end;
$$;


ALTER FUNCTION "private"."validate_custom_field_definition_transition"("p_existing" "public"."custom_field_definitions", "p_updated" "public"."custom_field_definitions") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_custom_field_definition_update_fields"("p_changes" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
declare
    v_key text;
    v_value jsonb;
begin

    perform private.require_json_object(
        p_changes,
        'Custom field definition changes'
    );


    for v_key, v_value in

        select key, value
        from jsonb_each(p_changes)

    loop

        -- Permanently protected field identity.

        if v_key in (
            'id',
            'project_id',
            'field_key',
            'created_by',
            'created_at'
        ) then

            raise exception
                'Custom field property "%" is immutable',
                v_key
                using errcode = '23514';

        end if;


        -- Deactivation has a separate workflow.

        if v_key = 'is_active' then

            raise exception
                'Use the dedicated custom field deactivation workflow'
                using errcode = '22023';

        end if;


        -- Validate supported properties.

        case v_key

            when 'field_label',
                 'field_type',
                 'field_scope'
            then

                if jsonb_typeof(v_value)
                    is distinct from 'string' then

                    raise exception
                        'Property "%" must be a string',
                        v_key
                        using errcode = '22023';

                end if;


            when 'description' then

                if jsonb_typeof(v_value)
                    not in ('string', 'null') then

                    raise exception
                        'Description must be text or null'
                        using errcode = '22023';

                end if;


            when 'is_required' then

                if jsonb_typeof(v_value)
                    is distinct from 'boolean' then

                    raise exception
                        'Required status must be a boolean'
                        using errcode = '22023';

                end if;


            when 'options' then

                perform private.require_json_array(
                    v_value,
                    'Custom field options'
                );


            when 'sort_order' then

                if jsonb_typeof(v_value)
                    is distinct from 'number' then

                    raise exception
                        'Sort order must be an integer'
                        using errcode = '22023';

                end if;

                if (v_value #>> '{}')::numeric < 0

                   or (v_value #>> '{}')::numeric
                       > 2147483647

                   or trunc(
                       (v_value #>> '{}')::numeric
                   ) <> (v_value #>> '{}')::numeric

                then

                    raise exception
                        'Sort order must be a non-negative integer'
                        using errcode = '22023';

                end if;


            else

                raise exception
                    'Unsupported custom field property: %',
                    v_key
                    using errcode = '22023';

        end case;

    end loop;

end;
$$;


ALTER FUNCTION "private"."validate_custom_field_definition_update_fields"("p_changes" "jsonb") OWNER TO "postgres";


COMMENT ON FUNCTION "private"."validate_custom_field_definition_update_fields"("p_changes" "jsonb") IS 'Validates editable custom field definition properties and rejects protected properties.';



CREATE OR REPLACE FUNCTION "private"."validate_custom_field_input"("p_type" "public"."custom_field_type", "p_value" "jsonb", "p_options" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $_$
declare
    v_text text;
    v_number numeric;
begin
    if p_value is null
       or p_value = 'null'::jsonb
    then
        raise exception 'Custom field value cannot be null'
            using errcode = '22023';
    end if;

    v_text := p_value #>> '{}';

    case p_type

        when 'text', 'textarea' then

            if jsonb_typeof(p_value) <> 'string' then
                raise exception 'Text value required'
                    using errcode = '22023';
            end if;

        when 'number' then

            if jsonb_typeof(p_value) <> 'number' then
                raise exception 'Numeric value required'
                    using errcode = '22023';
            end if;

        when 'percentage' then

            if jsonb_typeof(p_value) <> 'number' then
                raise exception 'Numeric percentage required'
                    using errcode = '22023';
            end if;

            v_number := v_text::numeric;

            if v_number < 0 or v_number > 100 then
                raise exception
                    'Percentage must be between 0 and 100'
                    using errcode = '22023';
            end if;

        when 'date', 'planned_date' then

            if jsonb_typeof(p_value) <> 'string' then
                raise exception 'Date string required'
                    using errcode = '22023';
            end if;

            perform private.parse_input_date(
                v_text,
                'Custom field date',
                true
            );

        when 'checkbox' then

            if jsonb_typeof(p_value) <> 'boolean' then
                raise exception 'Boolean value required'
                    using errcode = '22023';
            end if;

        when 'select' then

            if jsonb_typeof(p_value) <> 'string'
               or not (p_options @> jsonb_build_array(p_value))
            then
                raise exception 'Invalid selected option'
                    using errcode = '22023';
            end if;

        when 'multi_select' then

            perform private.require_json_array(
                p_value,
                'Multi-select value'
            );

            if exists (
                select 1
                from jsonb_array_elements(p_value) o(value)
                where jsonb_typeof(o.value) <> 'string'
                   or not (
                       p_options @> jsonb_build_array(o.value)
                   )
            ) then
                raise exception 'Invalid multi-select option'
                    using errcode = '22023';
            end if;

        when 'url' then

            if jsonb_typeof(p_value) <> 'string'
               or v_text !~* '^https?://[^[:space:]]+$'
            then
                raise exception 'Valid HTTP or HTTPS URL required'
                    using errcode = '22023';
            end if;

        when 'file' then

            if jsonb_typeof(p_value) <> 'string' then
                raise exception 'Attachment UUID required'
                    using errcode = '22023';
            end if;

            perform v_text::uuid;

    end case;
end;
$_$;


ALTER FUNCTION "private"."validate_custom_field_input"("p_type" "public"."custom_field_type", "p_value" "jsonb", "p_options" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_custom_field_option_compatibility"("p_project_id" "uuid", "p_definition_id" "uuid", "p_field_type" "public"."custom_field_type", "p_options" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare
    v_value record;
begin

    perform private.validate_custom_field_options(
        p_field_type,
        p_options
    );


    if p_field_type not in (
        'select',
        'multi_select'
    ) then

        return;

    end if;


    for v_value in

        select
            v.id,
            v.activity_id,
            v.field_value

        from public.custom_field_values v

        where v.project_id = p_project_id

          and v.field_definition_id =
              p_definition_id

        order by v.id

    loop

        begin

            perform private.validate_custom_field_input(
                p_field_type,
                v_value.field_value,
                p_options
            );

        exception

            when invalid_parameter_value then

                raise exception
                    'Proposed options invalidate an existing custom field value'

                    using
                        errcode = '22023',

                        detail = format(
                            'Existing value ID: %s',
                            v_value.id
                        ),

                        hint =
                            'Retain all options referenced by existing and historical values.';

        end;

    end loop;

end;
$$;


ALTER FUNCTION "private"."validate_custom_field_option_compatibility"("p_project_id" "uuid", "p_definition_id" "uuid", "p_field_type" "public"."custom_field_type", "p_options" "jsonb") OWNER TO "postgres";


COMMENT ON FUNCTION "private"."validate_custom_field_option_compatibility"("p_project_id" "uuid", "p_definition_id" "uuid", "p_field_type" "public"."custom_field_type", "p_options" "jsonb") IS 'Ensures proposed selectable options remain compatible with existing and historical custom field values.';



CREATE OR REPLACE FUNCTION "private"."validate_custom_field_options"("p_type" "public"."custom_field_type", "p_options" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
begin

    if p_type is null then

        raise exception
            'Custom field type is required'
            using errcode = '22023';

    end if;

    perform private.require_json_array(
        p_options,
        'Custom field options'
    );

    if p_type in ('select', 'multi_select') then

        if jsonb_array_length(p_options) = 0 then

            raise exception
                'Selectable fields require at least one option'
                using errcode = '22023';

        end if;

        if jsonb_array_length(p_options) > 200 then

            raise exception
                'A custom field cannot exceed 200 options'
                using errcode = '22023';

        end if;

        if exists (

            select 1
            from jsonb_array_elements(p_options) o(value)

            where jsonb_typeof(o.value) <> 'string'

               or (o.value #>> '{}') !~ '[^[:space:]]'

               or length(o.value #>> '{}') > 250

        ) then

            raise exception
                'Options must be non-empty strings of at most 250 characters'
                using errcode = '22023';

        end if;

        if exists (

            select lower(btrim(o.value #>> '{}'))

            from jsonb_array_elements(p_options) o(value)

            group by lower(btrim(o.value #>> '{}'))

            having count(*) > 1

        ) then

            raise exception
                'Duplicate custom field options are not permitted'
                using errcode = '22023';

        end if;

    else

        if jsonb_array_length(p_options) <> 0 then

            raise exception
                'Only select and multi-select fields support options'
                using errcode = '22023';

        end if;

    end if;

end;
$$;


ALTER FUNCTION "private"."validate_custom_field_options"("p_type" "public"."custom_field_type", "p_options" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_custom_field_snapshot"("p_current_snapshot_token" "text", "p_expected_snapshot_token" "text") RETURNS "void"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $_$
begin

    if p_expected_snapshot_token is null

       or p_expected_snapshot_token
          !~ '^[0-9a-f]{64}$' then

        raise exception
            'A valid custom field snapshot token is required'

            using errcode = '22023';

    end if;


    if p_current_snapshot_token
       is distinct from p_expected_snapshot_token then

        raise exception
            'Custom field information has changed. Reload the latest information before saving'

            using errcode = '40001';

    end if;

end;
$_$;


ALTER FUNCTION "private"."validate_custom_field_snapshot"("p_current_snapshot_token" "text", "p_expected_snapshot_token" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "private"."validate_custom_field_snapshot"("p_current_snapshot_token" "text", "p_expected_snapshot_token" "text") IS 'Rejects missing, malformed or stale custom field concurrency tokens.';



CREATE OR REPLACE FUNCTION "private"."validate_custom_field_target"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare
    v_definition public.custom_field_definitions%rowtype;
begin

    v_definition :=
        private.require_custom_field_definition(
            p_project_id,
            p_definition_id,
            true
        );

    if p_activity_id is null then

        if v_definition.field_scope = 'activity' then

            raise exception
                'Custom field is restricted to activities'
                using errcode = '22023';

        end if;

    else

        perform private.require_active_activity(
            p_project_id,
            p_activity_id
        );

        if v_definition.field_scope = 'project' then

            raise exception
                'Custom field is restricted to projects'
                using errcode = '22023';

        end if;

    end if;

end;
$$;


ALTER FUNCTION "private"."validate_custom_field_target"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_custom_field_target_value"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_value" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare
    v_definition public.custom_field_definitions%rowtype;
begin

    perform private.validate_custom_field_target(
        p_project_id,
        p_activity_id,
        p_definition_id
    );


    v_definition :=
        private.require_custom_field_definition(
            p_project_id,
            p_definition_id,
            true
        );


    perform private.validate_custom_field_input(
        v_definition.field_type,
        p_value,
        v_definition.options
    );


    -- Required values must be populated.

    if v_definition.is_required

       and not private.is_custom_field_value_present(
           p_value
       )

    then

        raise exception
            'Required custom field "%" cannot be empty',
            v_definition.field_label
            using errcode = '22023';

    end if;


    -- Multi-select values cannot contain duplicates.

    if v_definition.field_type = 'multi_select' then

        if exists (
            select 1
            from jsonb_array_elements(p_value) o(value)
            group by o.value
            having count(*) > 1
        ) then

            raise exception
                'Duplicate selected options are not permitted'
                using errcode = '22023';

        end if;

    end if;


    -- File values must reference an existing attachment
    -- belonging to the exact target record.

    if v_definition.field_type = 'file' then

        if not exists (

            select 1
            from public.attachments a

            where a.id =
                (p_value #>> '{}')::uuid

              and a.project_id = p_project_id

              and a.activity_id
                  is not distinct from p_activity_id

              and a.is_deleted = false

        ) then

            raise exception
                'Attachment does not belong to this record or is unavailable'
                using errcode = '22023';

        end if;

    end if;

end;
$$;


ALTER FUNCTION "private"."validate_custom_field_target_value"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_value" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_custom_field_value_mutation"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_value" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare

    v_existing public.custom_field_values%rowtype;

begin

    -- Validate project, activity and field scope.

    perform private.validate_custom_field_target(
        p_project_id,
        p_activity_id,
        p_definition_id
    );


    -- Require an active field definition.

    perform private.require_custom_field_definition(
        p_project_id,
        p_definition_id,
        true
    );


    -- Reject SQL NULL and JSON null.
    -- Value removal requires a separate operation.

    if p_value is null
       or p_value = 'null'::jsonb then

        raise exception
            'Custom field value cannot be null'
            using errcode = '22023';

    end if;


    -- Retrieve any existing value.

    select v.*

    into v_existing

    from public.custom_field_values v

    where v.project_id = p_project_id

      and v.field_definition_id =
          p_definition_id

      and v.activity_id
          is not distinct from p_activity_id;


    -- Protect permanently locked values.

    if found and v_existing.is_locked then

        if p_value
            is distinct from v_existing.field_value then

            raise exception
                'Saved planned date values are permanently locked'
                using errcode = '42501';

        end if;

    end if;


    -- Validate native JSONB type, required status,
    -- selectable options and attachment ownership.

    perform private.validate_custom_field_target_value(
        p_project_id,
        p_activity_id,
        p_definition_id,
        p_value
    );

end;
$$;


ALTER FUNCTION "private"."validate_custom_field_value_mutation"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_value" "jsonb") OWNER TO "postgres";


COMMENT ON FUNCTION "private"."validate_custom_field_value_mutation"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_value" "jsonb") IS 'Validates custom field mutations, native JSONB values, attachment ownership and immutable planned dates.';



CREATE OR REPLACE FUNCTION "private"."validate_custom_field_value_removal"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare
    v_definition public.custom_field_definitions%rowtype;
    v_value public.custom_field_values%rowtype;
begin

    perform private.validate_custom_field_target(
        p_project_id,
        p_activity_id,
        p_definition_id
    );

    v_definition :=
        private.require_custom_field_definition(
            p_project_id,
            p_definition_id,
            true
        );

    select v.*
    into v_value
    from public.custom_field_values v
    where v.project_id = p_project_id
      and v.field_definition_id = p_definition_id
      and v.activity_id
          is not distinct from p_activity_id;

    if found and v_value.is_locked then
        raise exception
            'Locked planned-date values cannot be removed'
            using errcode = '42501';
    end if;

    if v_definition.is_required then
        raise exception
            'Required custom field values cannot be removed'
            using errcode = '23514';
    end if;

end;
$$;


ALTER FUNCTION "private"."validate_custom_field_value_removal"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_deletion_snapshot"("p_project_id" "uuid", "p_activity_id" "uuid", "p_expected_snapshot_token" "text") RETURNS "void"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $_$
declare

    v_current_snapshot jsonb;

begin

    if p_expected_snapshot_token is null
       or p_expected_snapshot_token
          !~ '^[0-9a-f]{64}$' then

        raise exception
            'A valid deletion snapshot token is required'
            using errcode = '22023';

    end if;

    v_current_snapshot :=
        private.get_deletion_snapshot(
            p_project_id,
            p_activity_id
        );

    if (
        v_current_snapshot ->> 'snapshot_token'
    ) is distinct from p_expected_snapshot_token then

        raise exception
            'Deletion scope has changed. Review the latest deletion preview before continuing'
            using errcode = '40001';

    end if;

end;
$_$;


ALTER FUNCTION "private"."validate_deletion_snapshot"("p_project_id" "uuid", "p_activity_id" "uuid", "p_expected_snapshot_token" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_formal_completion_integrity"("p_project_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project public.projects;
    v_closure public.project_closure_details;

    v_eligible_count bigint;
    v_incomplete_count bigint;
    v_latest_actual_date date;

begin

    if p_project_id is null then
        return;
    end if;


    select p.*
    into v_project
    from public.projects p
    where p.id = p_project_id;


    -- Deleted and noncompleted projects do not
    -- require completed-project integrity validation.

    if not found then
        return;
    end if;

    if v_project.is_deleted
       or v_project.status <> 'completed'
    then
        return;
    end if;


    -- Actual project completion date is mandatory.

    if v_project.actual_completion_date is null then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects require an actual completion date';

    end if;


    perform private.validate_actual_dates(

        v_project.actual_start_date,

        v_project.actual_completion_date

    );


    -- Verify closure record.

    select c.*
    into v_closure
    from public.project_closure_details c
    where c.project_id = p_project_id;


    if not found then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects require a closure record';

    end if;


    if nullif(
        btrim(v_closure.executive_summary),
        ''
    ) is null then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects require an executive summary';

    end if;


    -- Validate all eligible activities.

    select

        count(*),

        count(*) filter (

            where a.status <> 'completed'

               or a.actual_completion_date is null

               or a.progress <> 100

               or a.actual_completion_date >
                    private.application_today()

        ),

        max(a.actual_completion_date)

    into

        v_eligible_count,

        v_incomplete_count,

        v_latest_actual_date

    from private.get_eligible_activities(
        p_project_id
    ) e

    join public.activities a
        on a.id = e.id;


    if v_eligible_count = 0 then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects require eligible activities';

    end if;


    if v_incomplete_count > 0 then

        raise exception
            using
                errcode = '23514',
                message =
                    'Completed projects cannot contain incomplete eligible activities';

    end if;


    -- Project completion cannot precede
    -- the latest eligible activity completion.

    if v_latest_actual_date is not null

       and v_project.actual_completion_date
           < v_latest_actual_date

    then

        raise exception
            using
                errcode = '23514',
                message =
                    'Project completion cannot precede eligible activity completion';

    end if;


    -- Required custom fields must remain valid.

    perform private.enforce_project_required_custom_fields(
        p_project_id
    );

end;
$$;


ALTER FUNCTION "private"."validate_formal_completion_integrity"("p_project_id" "uuid") OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "private"."validate_project_closure_input"("p_closure" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
declare

    v_field record;

begin

    if p_closure is null
       or jsonb_typeof(p_closure) <> 'object'
    then

        raise exception
            using
                errcode = '22023',
                message = 'Closure details must be a JSON object';

    end if;


    for v_field in
        select key, value
        from jsonb_each(p_closure)
    loop

        if v_field.key not in (
            'executive_summary',
            'achievements',
            'challenges',
            'lessons_learned',
            'recommendations',
            'final_remarks'
        ) then

            raise exception
                using
                    errcode = '22023',
                    message = format(
                        'Unsupported closure field: %s',
                        v_field.key
                    );

        end if;


        if jsonb_typeof(v_field.value)
            not in ('string', 'null')
        then

            raise exception
                using
                    errcode = '22023',
                    message = format(
                        'Closure field %s must be text',
                        v_field.key
                    );

        end if;


        if char_length(
            v_field.value #>> '{}'
        ) > 20000 then

            raise exception
                using
                    errcode = '22023',
                    message = format(
                        'Closure field %s exceeds 20000 characters',
                        v_field.key
                    );

        end if;

    end loop;

end;
$$;


ALTER FUNCTION "private"."validate_project_closure_input"("p_closure" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_project_status_transition"("p_current_status" "public"."project_status", "p_new_status" "public"."project_status") RETURNS "void"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
begin

    if p_new_status is null then

        raise exception
            'Project status is required'
            using errcode = '22023';

    end if;

    -- Completed projects cannot be reopened through
    -- the general project editing operation.

    if p_current_status = 'completed'
       and p_new_status <> 'completed'
    then

        raise exception
            'Completed project status cannot be changed through general editing'
            using errcode = '22023';

    end if;

    -- Completion must use the dedicated workflow.

    if p_current_status <> 'completed'
       and p_new_status = 'completed'
    then

        raise exception
            'Use the dedicated project completion operation'
            using errcode = '22023';

    end if;

end;
$$;


ALTER FUNCTION "private"."validate_project_status_transition"("p_current_status" "public"."project_status", "p_new_status" "public"."project_status") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_project_team_snapshot"("p_project_id" "uuid", "p_expected_snapshot_token" "text") RETURNS "void"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $_$
begin

    if p_expected_snapshot_token is null

       or p_expected_snapshot_token
          !~ '^[0-9a-f]{64}$' then

        raise exception
            'A valid project team snapshot token is required'
            using errcode = '22023';

    end if;

    if private.get_project_team_snapshot(
        p_project_id
    ) is distinct from p_expected_snapshot_token then

        raise exception
            'Project team has changed. Reload the latest team information'
            using errcode = '40001';

    end if;

end;
$_$;


ALTER FUNCTION "private"."validate_project_team_snapshot"("p_project_id" "uuid", "p_expected_snapshot_token" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_project_update_fields"("p_changes" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
declare
    v_key text;

    v_allowed_fields constant text[] := array[
        'project_code',
        'name',
        'description',
        'objectives',
        'scope',
        'department',
        'category',
        'priority',
        'status',
        'actual_start_date',
        'actual_completion_date',
        'remarks'
    ];

begin

    perform private.require_json_object(
        p_changes,
        'Project changes'
    );

    for v_key in
        select jsonb_object_keys(p_changes)
    loop

        -- Permanently protected planned dates.

        if v_key in (
            'planned_start_date',
            'planned_completion_date'
        ) then

            raise exception
                'Planned dates are permanently locked: %',
                v_key
                using errcode = '23514';

        end if;

        -- Reject protected or unsupported fields.

        if not (v_key = any(v_allowed_fields)) then

            raise exception
                'Project field cannot be edited: %',
                v_key
                using errcode = '22023';

        end if;

        -- Editable fields accept strings or null.
        -- Required fields are validated separately.

        if jsonb_typeof(p_changes -> v_key)
           not in ('string', 'null')
        then

            raise exception
                'Invalid value type for project field: %',
                v_key
                using errcode = '22023';

        end if;

    end loop;

end;
$$;


ALTER FUNCTION "private"."validate_project_update_fields"("p_changes" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_report_snapshot_payload"("p_project_id" "uuid", "p_report_data" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
begin

    if p_report_data is null

       or jsonb_typeof(p_report_data)
           is distinct from 'object'

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid report payload';

    end if;


    if p_report_data ->> 'report_type'
        is distinct from 'completed_project'

    then

        raise exception
            using
                errcode = '23514',
                message = 'Invalid report type';

    end if;


    if p_report_data ->> 'project_id'
        is distinct from p_project_id::text

    or p_report_data #>> '{project,project_id}'
        is distinct from p_project_id::text

    then

        raise exception
            using
                errcode = '23514',
                message = 'Report project identity mismatch';

    end if;


    if p_report_data #>> '{project,status}'
        is distinct from 'completed'

    then

        raise exception
            using
                errcode = '23514',
                message = 'Report project is not completed';

    end if;


    if (

        p_report_data #>> '{project,overall_progress}'

    )::numeric is distinct from 100

    then

        raise exception
            using
                errcode = '23514',
                message = 'Invalid completed project progress';

    end if;


    if jsonb_typeof(p_report_data -> 'project')
        is distinct from 'object'

    or jsonb_typeof(p_report_data -> 'team')
        is distinct from 'object'

    or jsonb_typeof(p_report_data -> 'closure')
        is distinct from 'object'

    or jsonb_typeof(p_report_data -> 'summary')
        is distinct from 'object'

    or jsonb_typeof(p_report_data -> 'graphs')
        is distinct from 'object'

    or jsonb_typeof(p_report_data -> 'schedule_variance')
        is distinct from 'object'

    or jsonb_typeof(p_report_data -> 'metadata')
        is distinct from 'object'

    or jsonb_typeof(p_report_data -> 'activities')
        is distinct from 'array'

    or jsonb_typeof(p_report_data -> 'custom_fields')
        is distinct from 'array'

    or jsonb_typeof(p_report_data -> 'attachments')
        is distinct from 'array'

    then

        raise exception
            using
                errcode = '23514',
                message = 'Incomplete report dataset';

    end if;


    if (

        p_report_data #>>
            '{metadata,data_schema_version}'

    )::integer is distinct from 1

    then

        raise exception
            using
                errcode = '23514',
                message =
                    'Unsupported report data schema';

    end if;


    if (

        p_report_data #>>
            '{metadata,activity_count}'

    )::integer

        is distinct from

        jsonb_array_length(
            p_report_data -> 'activities'
        )

    then

        raise exception
            using
                errcode = '23514',
                message = 'Report activity count mismatch';

    end if;

end;
$$;


ALTER FUNCTION "private"."validate_report_snapshot_payload"("p_project_id" "uuid", "p_report_data" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."validate_required_custom_fields"("p_project_id" "uuid", "p_definition_id" "uuid" DEFAULT NULL::"uuid") RETURNS "void"
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$
declare

    v_missing record;
    v_value record;

begin

    perform private.require_active_project(
        p_project_id
    );

    if p_definition_id is not null then

        perform private.require_custom_field_definition(
            p_project_id,
            p_definition_id,
            false
        );

    end if;


    -- Identify missing required values.

    with required_definitions as (

        select d.*

        from public.custom_field_definitions d

        where d.project_id = p_project_id
          and d.is_active = true
          and d.is_required = true

          and (
              p_definition_id is null
              or d.id = p_definition_id
          )

    ),

    required_targets as (

        -- Main project.

        select

            d.id as definition_id,
            d.field_label,
            null::uuid as activity_id,
            'Project'::text as target_name

        from required_definitions d

        where d.field_scope in ('project', 'both')


        union all


        -- All non-deleted activities.

        select

            d.id,
            d.field_label,
            a.id,
            a.name

        from required_definitions d

        join public.activities a
          on a.project_id = d.project_id

        where a.is_deleted = false

          and d.field_scope in (
              'activity',
              'both'
          )

    )

    select

        t.definition_id,
        t.field_label,
        t.activity_id,
        t.target_name

    into v_missing

    from required_targets t

    left join public.custom_field_values v

      on v.project_id = p_project_id

     and v.field_definition_id =
         t.definition_id

     and v.activity_id
         is not distinct from t.activity_id

    where not private.is_custom_field_value_present(
        v.field_value
    )

    order by
        t.definition_id,
        t.activity_id nulls first

    limit 1;


    if found then

        raise exception
            'Required custom field "%" is missing for "%"',
            v_missing.field_label,
            v_missing.target_name

            using errcode = '22023';

    end if;


    -- Validate populated required values.

    for v_value in

        select

            d.field_type,
            d.field_label,
            d.options,
            v.activity_id,
            v.field_value

        from public.custom_field_definitions d

        join public.custom_field_values v

          on v.field_definition_id = d.id
         and v.project_id = d.project_id

        where d.project_id = p_project_id

          and d.is_active = true
          and d.is_required = true

          and (
              p_definition_id is null
              or d.id = p_definition_id
          )

          and (

              (
                  v.activity_id is null
                  and d.field_scope in ('project', 'both')
              )

              or

              (
                  v.activity_id is not null
                  and d.field_scope in ('activity', 'both')

                  and exists (

                      select 1
                      from public.activities a

                      where a.id = v.activity_id
                        and a.project_id = p_project_id
                        and a.is_deleted = false

                  )
              )

          )

    loop

        perform private.validate_custom_field_input(
            v_value.field_type,
            v_value.field_value,
            v_value.options
        );


        -- Required file references must remain valid.

        if v_value.field_type = 'file' then

            if not exists (

                select 1
                from public.attachments a

                where a.id =
                    (v_value.field_value #>> '{}')::uuid

                  and a.project_id = p_project_id

                  and a.activity_id
                      is not distinct from v_value.activity_id

                  and a.is_deleted = false

            ) then

                raise exception
                    'Required file field "%" references an unavailable attachment',
                    v_value.field_label

                    using errcode = '22023';

            end if;

        end if;

    end loop;

end;
$$;


ALTER FUNCTION "private"."validate_required_custom_fields"("p_project_id" "uuid", "p_definition_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "private"."validate_required_custom_fields"("p_project_id" "uuid", "p_definition_id" "uuid") IS 'Validates required custom fields across applicable non-deleted project and activity records.';



CREATE OR REPLACE FUNCTION "private"."verify_project_report_integrity"("p_report_id" "uuid") RETURNS boolean
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_report public.project_reports;

begin

    select r.*

    into v_report

    from public.project_reports r

    where r.id = p_report_id;


    if not found then

        raise exception
            using
                errcode = '22023',
                message = 'Report snapshot does not exist';

    end if;


    return

        v_report.content_hash =

            private.calculate_report_content_hash(
                v_report.report_data
            )

        and

        v_report.content_size_bytes =

            private.calculate_report_content_size(
                v_report.report_data
            )

        and

        v_report.report_data #>> '{generation,report_id}'

            is not distinct from v_report.id::text

        and

        v_report.report_data #>>
            '{generation,report_reference}'

            is not distinct from
                v_report.report_reference

        and

        v_report.report_data ->> 'project_id'

            is not distinct from
                v_report.project_id::text

        and

        v_report.report_data #>>
            '{project,project_code}'

            is not distinct from
                v_report.project_code

        and

        v_report.report_data #>>
            '{project,name}'

            is not distinct from
                v_report.project_name

        and

        v_report.report_data #>>
            '{generation,generated_by}'

            is not distinct from
                v_report.generated_by::text

        and

        v_report.report_data #>>
            '{generation,generated_by_name}'

            is not distinct from
                v_report.generated_by_name

        and

        v_report.report_data #>>
            '{generation,generated_by_role}'

            is not distinct from
                v_report.generated_by_role::text

        and

        (

            v_report.report_data #>>
                '{generation,generated_at}'

        )::timestamptz

            is not distinct from
                v_report.generated_at

        and

        v_report.report_data #>>
            '{generation,generation_reason}'

            is not distinct from
                v_report.generation_reason

        and

        v_report.report_data #>>
            '{generation,report_title}'

            is not distinct from
                v_report.report_title

        and

        v_report.report_data ->> 'report_type'

            is not distinct from
                v_report.report_type

        and

        (

            v_report.report_data #>>
                '{metadata,data_schema_version}'

        )::integer

            is not distinct from
                v_report.data_schema_version;

end;
$$;


ALTER FUNCTION "private"."verify_project_report_integrity"("p_report_id" "uuid") OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "public"."assign_project_member"("p_project_id" "uuid", "p_member_user_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text" DEFAULT NULL::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_project public.projects%rowtype;
    v_profile public.profiles%rowtype;
    v_existing public.project_members%rowtype;
    v_result public.project_members%rowtype;

    v_has_membership boolean;
    v_reactivated boolean := false;

    v_previous_reason text;

begin

    -- Authorization and project mutation lock.

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );

    v_project :=
        private.require_active_project(
            p_project_id
        );


    -- Validate concurrency snapshot.

    perform private.validate_project_team_snapshot(
        p_project_id,
        p_expected_snapshot_token
    );


    -- Validate target account.

    if p_member_user_id is null then

        raise exception
            'Member user identifier is required'
            using errcode = '22023';

    end if;

    if p_member_user_id =
       v_project.project_manager_id then

        raise exception
            'The project owner already has project access'
            using errcode = '22023';

    end if;

    select p.*
    into v_profile
    from public.profiles p
    where p.id = p_member_user_id
    for share;

    if not found then

        raise exception
            'Selected user does not exist'
            using errcode = '22023';

    end if;

    if v_profile.is_active
       is distinct from true then

        raise exception
            'Inactive users cannot be assigned'
            using errcode = '22023';

    end if;

    if v_profile.role not in (
        'project_manager',
        'technical_evaluation_team'
    ) then

        raise exception
            'Selected user has an unsupported role'
            using errcode = '22023';

    end if;


    -- Locate existing membership.

    select m.*
    into v_existing
    from public.project_members m
    where m.project_id = p_project_id
      and m.user_id = p_member_user_id
    for update;

    v_has_membership := found;


    if v_has_membership
       and v_existing.is_active then

        raise exception
            'User is already an active project member'
            using errcode = '23505';

    end if;


    -- Prepare Audit History context.

    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(

        coalesce(
            nullif(btrim(p_reason), ''),

            case
                when v_has_membership
                    then 'Project member reassigned'
                else 'Project member assigned'
            end
        )

    );


    -- Reactivate existing membership.

    if v_has_membership then

        update public.project_members

        set
            is_active = true,
            assigned_by = v_user_id,
            assigned_at = clock_timestamp(),
            removed_at = null,
            removed_by = null

        where id = v_existing.id

        returning *
        into v_result;

        v_reactivated := true;


    -- Create first-time membership.

    else

        insert into public.project_members (

            project_id,
            user_id,
            assigned_by,
            assigned_at,
            is_active

        )
        values (

            p_project_id,
            p_member_user_id,
            v_user_id,
            clock_timestamp(),
            true

        )

        returning *
        into v_result;

    end if;


    -- Restore Audit History context.

    perform private.set_audit_reason(
        v_previous_reason
    );


    -- Return membership and refreshed token.

    return jsonb_build_object(

        'project_id', p_project_id,
        'membership_id', v_result.id,
        'user_id', v_result.user_id,
        'full_name', v_profile.full_name,
        'role', v_profile.role,
        'is_active', v_result.is_active,
        'assigned_at', v_result.assigned_at,
        'assigned_by', v_result.assigned_by,
        'reactivated', v_reactivated,

        'snapshot_token',
            private.get_project_team_snapshot(
                p_project_id
            )

    );

end;
$$;


ALTER FUNCTION "public"."assign_project_member"("p_project_id" "uuid", "p_member_user_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."assign_project_member"("p_project_id" "uuid", "p_member_user_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") IS 'Atomic project member assignment or reactivation with role validation, optimistic concurrency and Audit History.';



CREATE OR REPLACE FUNCTION "public"."cancel_attachment_upload"("p_upload_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_actor uuid;

    v_reservation
        private.attachment_upload_reservations;

begin

    v_actor := private.require_active_user();


    select r.*

    into v_reservation

    from private.attachment_upload_reservations r

    where r.id = p_upload_id

      and r.requested_by = v_actor

    for update;


    if not found then

        raise exception using
            errcode = '42501',
            message = 'Upload authorization unavailable';

    end if;


    if v_reservation.finalized_at is not null then

        raise exception using
            errcode = '22023',
            message = 'Registered attachment cannot be cancelled';

    end if;


    update private.attachment_upload_reservations

    set cancelled_at = coalesce(
        cancelled_at,
        clock_timestamp()
    )

    where id = p_upload_id;


    return jsonb_build_object(

        'upload_id', p_upload_id,

        'cancelled', true,

        'cleanup_pending', true

    );

end;
$$;


ALTER FUNCTION "public"."cancel_attachment_upload"("p_upload_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."claim_abandoned_attachment_uploads"("p_limit" integer DEFAULT 50) RETURNS TABLE("upload_id" "uuid", "storage_path" "text")
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "public"."claim_abandoned_attachment_uploads"("p_limit" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."complete_project"("p_project_id" "uuid", "p_actual_completion_date" "date", "p_closure" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text" DEFAULT NULL::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;
    v_project public.projects;
    v_closure public.project_closure_details;

    v_blockers jsonb;
    v_current_token text;
    v_latest_actual_date date;

    v_previous_reason text;
    v_reason text;

begin

    -- Authorize and serialize the project mutation.

    v_user_id :=
        private.begin_project_mutation(p_project_id);


    select p.*
    into strict v_project
    from public.projects p
    where p.id = p_project_id
    for update;


    -- Validate concurrency snapshot.

    v_current_token :=
        private.get_project_completion_snapshot(
            p_project_id
        );

    perform private.validate_custom_field_snapshot(
        v_current_token,
        p_expected_snapshot_token
    );


    -- Recheck completion eligibility.

    v_blockers :=
        private.get_project_completion_blockers(
            p_project_id
        );

    if jsonb_array_length(v_blockers) > 0 then

        raise exception
            using
                errcode = '23514',
                message =
                    'Project completion requirements are not satisfied',
                detail = v_blockers::text;

    end if;


    -- Validate the manually entered completion date.

    if p_actual_completion_date is null then

        raise exception
            using
                errcode = '22023',
                message = 'Actual completion date is required';

    end if;


    perform private.validate_actual_dates(
        v_project.actual_start_date,
        p_actual_completion_date
    );


    select max(a.actual_completion_date)
    into v_latest_actual_date

    from private.get_eligible_activities(p_project_id) e

    join public.activities a
        on a.id = e.id;


    if v_latest_actual_date is not null

       and p_actual_completion_date
           < v_latest_actual_date

    then

        raise exception
            using
                errcode = '22023',
                message =
                    'Project completion cannot precede the latest eligible activity completion date';

    end if;


    -- Validate closure details.

    perform private.validate_project_closure_input(
        p_closure
    );

    if nullif(
        btrim(p_closure ->> 'executive_summary'),
        ''
    ) is null then

        raise exception
            using
                errcode = '22023',
                message = 'Executive summary is required';

    end if;


    -- Set transaction audit context.

    v_previous_reason :=
        private.get_audit_reason();

    v_reason := coalesce(
        nullif(btrim(p_reason), ''),
        'Project completed and formally closed'
    );

    perform private.set_audit_reason(v_reason);


    -- Create the closure record.

    insert into public.project_closure_details (

        project_id,
        executive_summary,
        achievements,
        challenges,
        lessons_learned,
        recommendations,
        final_remarks,
        closed_by,
        closed_at,
        updated_by

    )

    values (

        p_project_id,

        btrim(p_closure ->> 'executive_summary'),

        nullif(btrim(p_closure ->> 'achievements'), ''),

        nullif(btrim(p_closure ->> 'challenges'), ''),

        nullif(btrim(p_closure ->> 'lessons_learned'), ''),

        nullif(btrim(p_closure ->> 'recommendations'), ''),

        nullif(btrim(p_closure ->> 'final_remarks'), ''),

        v_user_id,

        clock_timestamp(),

        v_user_id

    )

    returning *
    into strict v_closure;


    -- Complete the project.
    -- Planned dates are deliberately not modified.

    update public.projects
    set

        status = 'completed',

        actual_completion_date =
            p_actual_completion_date,

        updated_by = v_user_id

    where id = p_project_id

    returning *
    into strict v_project;


    -- Verify final required field integrity.

    perform private.enforce_project_required_custom_fields(
        p_project_id
    );


    perform private.set_audit_reason(
        v_previous_reason
    );


    return jsonb_build_object(

        'project_id', p_project_id,

        'completed', true,

        'status', v_project.status,

        'overall_progress',
            private.calculate_project_progress(
                p_project_id
            ),

        'project',
            to_jsonb(v_project),

        'closure',
            to_jsonb(v_closure),

        'report_eligible', true

    );

end;
$$;


ALTER FUNCTION "public"."complete_project"("p_project_id" "uuid", "p_actual_completion_date" "date", "p_closure" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_activities"("p_project_id" "uuid", "p_parent_id" "uuid", "p_activities" "jsonb", "p_reason" "text" DEFAULT NULL::"text") RETURNS "uuid"[]
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_start_sort_order integer;
    v_activity_count integer;

    v_created_ids uuid[];

    v_previous_reason text;
    v_previous_reopen text;

begin

    -- =============================================
    -- 1. Authentication and authorization
    -- =============================================

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );

    -- =============================================
    -- 2. Validate the activity payload
    -- =============================================

    perform private.require_json_array(
        p_activities,
        'Activities'
    );

    v_activity_count :=
        jsonb_array_length(p_activities);

    if v_activity_count = 0 then

        raise exception
            'At least one activity is required'
            using errcode = '22023';

    end if;

    -- =============================================
    -- 3. Validate the project and parent
    -- =============================================

    perform private.validate_activity_creation_context(
        p_project_id,
        p_parent_id
    );

    -- =============================================
    -- 4. Determine the initial sibling position
    -- =============================================

    v_start_sort_order :=
        private.get_next_activity_sort_order(
            p_project_id,
            p_parent_id
        );

    -- =============================================
    -- 5. Prepare the Audit History context
    -- =============================================

    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(
        coalesce(
            nullif(btrim(p_reason), ''),
            'New project activities created'
        )
    );

    -- =============================================
    -- 6. Insert the complete recursive tree
    -- =============================================

    -- Reopen within the same authorized, serialized transaction.
    v_previous_reopen := current_setting('pms.reopen_project', true);
    perform set_config('pms.reopen_project', p_project_id::text, true);
    update public.projects set status = 'in_progress',
        actual_completion_date = null, updated_by = v_user_id
    where id = p_project_id and status = 'completed';
    perform set_config('pms.reopen_project', coalesce(v_previous_reopen, ''), true);

    with recursive ancestors as (
        select id, parent_id from public.activities
        where id = p_parent_id and project_id = p_project_id
        union all
        select a.id, a.parent_id from public.activities a
        join ancestors x on a.id = x.parent_id
        where a.project_id = p_project_id
    )
    update public.activities a set status = 'in_progress', progress = 0,
        actual_completion_date = null, updated_by = v_user_id
    where a.project_id = p_project_id and a.id in (select id from ancestors)
      and a.status = 'completed';

    perform private.insert_activity_tree(
        p_project_id,
        p_parent_id,
        p_activities,
        v_user_id
    );

    -- =============================================
    -- 7. Retrieve newly created direct activities
    -- =============================================

    select array_agg(
        a.id
        order by a.sort_order, a.id
    )
    into v_created_ids

    from public.activities a

    where a.project_id = p_project_id

      and a.parent_id is not distinct from p_parent_id

      and a.is_deleted = false

      and a.sort_order >= v_start_sort_order

      and a.sort_order <
          v_start_sort_order + v_activity_count;

    -- Verify that every submitted root was created.

    if cardinality(v_created_ids)
       is distinct from v_activity_count
    then

        raise exception
            'Activity creation result count mismatch'
            using errcode = 'P0001';

    end if;

    -- =============================================
    -- 8. Restore the previous audit context
    -- =============================================

    perform private.rollup_activity_completion(p_project_id);

    perform private.set_audit_reason(
        v_previous_reason
    );

    -- Return direct activity IDs in insertion order.

    return v_created_ids;

end;
$$;


ALTER FUNCTION "public"."create_activities"("p_project_id" "uuid", "p_parent_id" "uuid", "p_activities" "jsonb", "p_reason" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."create_activities"("p_project_id" "uuid", "p_parent_id" "uuid", "p_activities" "jsonb", "p_reason" "text") IS 'Authorized atomic activity and recursive sub-part creation with immutable planned dates, sibling ordering and automatic Audit History.';



CREATE OR REPLACE FUNCTION "public"."create_custom_field_definition"("p_project_id" "uuid", "p_definition" "jsonb", "p_initial_values" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text" DEFAULT NULL::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_user_id uuid;

    v_definition public.custom_field_definitions%rowtype;

    v_current_token text;
    v_sort_order integer;
    v_inserted_count integer;
    v_previous_reason text;
    v_reason text;
begin

    -- Authorization and project-level serialization.

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );


    -- Optimistic concurrency.

    v_current_token :=
        private.get_custom_field_creation_snapshot(
            p_project_id
        );


    perform private.validate_custom_field_snapshot(
        v_current_token,
        p_expected_snapshot_token
    );


    -- Validate input before creating records.

    perform private.validate_custom_field_creation_payload(
        p_definition
    );


    perform private.require_json_array(
        p_initial_values,
        'Initial custom field values'
    );


    -- Field keys remain reserved even after deactivation.

    if exists (

        select 1
        from public.custom_field_definitions d

        where d.project_id = p_project_id

          and d.field_key =
              p_definition ->> 'field_key'

    ) then

        raise exception
            'Custom field key already exists in this project'
            using errcode = '23505';

    end if;


    -- Append the new definition to the display order.

    select coalesce(
        max(d.sort_order),
        -1
    ) + 1

    into v_sort_order

    from public.custom_field_definitions d

    where d.project_id = p_project_id;


    -- Preserve the existing audit context.

    v_previous_reason :=
        private.get_audit_reason();


    v_reason := coalesce(

        nullif(
            btrim(p_reason),
            ''
        ),

        'Custom field definition created'

    );


    perform private.set_audit_reason(
        v_reason
    );


    -- Create the field definition.

    insert into public.custom_field_definitions (
        project_id,
        field_key,
        field_label,
        description,
        field_type,
        field_scope,
        is_required,
        options,
        sort_order,
        is_active,
        created_by,
        updated_by
    )
    values (
        p_project_id,

        p_definition ->> 'field_key',

        private.require_record_name(
            p_definition ->> 'field_label'
        ),

        p_definition ->> 'description',

        (p_definition ->> 'field_type')
            ::public.custom_field_type,

        (p_definition ->> 'field_scope')
            ::public.custom_field_scope,

        coalesce(
            (p_definition ->> 'is_required')::boolean,
            false
        ),

        coalesce(
            p_definition -> 'options',
            '[]'::jsonb
        ),

        v_sort_order,

        true,

        v_user_id,

        v_user_id
    )

    returning *
    into v_definition;


    -- Insert and validate all supplied initial values.

    v_inserted_count :=
        private.insert_custom_field_initial_values(
            p_project_id,
            v_definition.id,
            p_initial_values,
            v_user_id
        );


    -- Restore the previous audit context.

    perform private.set_audit_reason(
        v_previous_reason
    );


    return jsonb_build_object(

        'project_id', p_project_id,

        'definition_id', v_definition.id,

        'definition', to_jsonb(v_definition),

        'initial_values_created',
            v_inserted_count,

        'definition_snapshot_token',

            private.get_custom_field_definition_snapshot(
                p_project_id,
                v_definition.id
            ),

        'creation_snapshot_token',

            private.get_custom_field_creation_snapshot(
                p_project_id
            )

    );

end;
$$;


ALTER FUNCTION "public"."create_custom_field_definition"("p_project_id" "uuid", "p_definition" "jsonb", "p_initial_values" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."create_custom_field_definition"("p_project_id" "uuid", "p_definition" "jsonb", "p_initial_values" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text") IS 'Atomically creates a custom field definition and initial values with authorization, concurrency protection and Audit History.';



CREATE OR REPLACE FUNCTION "public"."create_project"("p_payload" "jsonb") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_user_id uuid;
    v_project_id uuid;
    v_project jsonb;

    v_status public.project_status;
    v_priority public.priority_level;

    v_planned_start date;
    v_planned_completion date;
    v_actual_start date;
    v_actual_completion date;
begin

    -- Authentication and authorization.

    v_user_id := private.require_pm_role();

    perform private.require_json_object(
        p_payload,
        'Project creation payload'
    );

    v_project := p_payload -> 'project';

    perform private.require_json_object(
        v_project,
        'Project'
    );

    -- Validate project status and priority.

    v_status := coalesce(
        v_project ->> 'status',
        'not_started'
    )::public.project_status;

    v_priority := coalesce(
        v_project ->> 'priority',
        'medium'
    )::public.priority_level;

    -- Completion must use the dedicated completion workflow.

    if v_status = 'completed' then
        raise exception
            'Create the project before using the project completion workflow'
            using errcode = '22023';
    end if;

    -- Validate planned dates.

    v_planned_start := private.parse_input_date(
        v_project ->> 'planned_start_date',
        'Project planned start date',
        true
    );

    v_planned_completion := private.parse_input_date(
        v_project ->> 'planned_completion_date',
        'Project planned completion date',
        true
    );

    if v_planned_completion < v_planned_start then
        raise exception
            'Planned completion cannot precede planned start'
            using errcode = '22023';
    end if;

    -- Validate actual dates.

    v_actual_start := private.parse_input_date(
        v_project ->> 'actual_start_date',
        'Project actual start date'
    );

    v_actual_completion := private.parse_input_date(
        v_project ->> 'actual_completion_date',
        'Project actual completion date'
    );

    perform private.validate_actual_dates(
        v_actual_start,
        v_actual_completion
    );

    perform private.set_audit_reason(
        'Initial project creation'
    );

    -- Create the main project.

    insert into public.projects (
        project_code,
        name,
        description,
        objectives,
        scope,
        department,
        category,
        project_manager_id,
        priority,
        status,
        planned_start_date,
        planned_completion_date,
        actual_start_date,
        actual_completion_date,
        remarks,
        created_by,
        updated_by
    )
    values (
        private.require_record_name(
            v_project ->> 'project_code'
        ),
        private.require_record_name(
            v_project ->> 'name'
        ),
        v_project ->> 'description',
        v_project ->> 'objectives',
        v_project ->> 'scope',
        v_project ->> 'department',
        v_project ->> 'category',
        v_user_id,
        v_priority,
        v_status,
        v_planned_start,
        v_planned_completion,
        v_actual_start,
        v_actual_completion,
        v_project ->> 'remarks',
        v_user_id,
        v_user_id
    )
    returning id into v_project_id;

    -- Serialize structural operations.

    perform private.lock_project_structure(
        v_project_id
    );

    -- Initialize team members.

    perform private.initialize_project_team(
        v_project_id,
        coalesce(
            p_payload -> 'team_members',
            '[]'::jsonb
        ),
        v_user_id
    );

    -- Initialize reminder settings.

    perform private.initialize_project_reminders(
        v_project_id,
        coalesce(
            p_payload -> 'reminder_settings',
            '{}'::jsonb
        ),
        v_user_id
    );

    -- Initialize custom field definitions.

    perform private.initialize_custom_field_definitions(
        v_project_id,
        coalesce(
            p_payload -> 'custom_field_definitions',
            '[]'::jsonb
        ),
        v_user_id
    );

    -- Initialize project-level custom field values.

    perform private.initialize_custom_field_values(
        v_project_id,
        null::uuid,
        coalesce(
            p_payload -> 'custom_fields',
            '{}'::jsonb
        ),
        v_user_id
    );

    -- Create all stages and nested sub-parts.

    perform private.insert_activity_tree(
        v_project_id,
        null::uuid,
        coalesce(
            p_payload -> 'activities',
            '[]'::jsonb
        ),
        v_user_id
    );

    -- Restore empty audit context.

    perform private.rollup_activity_completion(v_project_id);

    perform private.set_audit_reason(null);

    return v_project_id;

end;
$$;


ALTER FUNCTION "public"."create_project"("p_payload" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."deactivate_custom_field_definition"("p_project_id" "uuid", "p_definition_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_definition public.custom_field_definitions;

    v_reason text;
    v_previous_reason text;
    v_current_token text;

    v_preserved_values bigint;

begin

    -- Authorize and serialize the project mutation.

    v_user_id :=
        private.begin_project_mutation(p_project_id);


    -- Require a meaningful deactivation reason.

    v_reason :=
        private.require_deletion_reason(p_reason);


    -- Resolve the active field definition.

    v_definition :=
        private.require_custom_field_definition(
            p_project_id,
            p_definition_id,
            true
        );


    select d.*
    into strict v_definition
    from public.custom_field_definitions d
    where d.id = p_definition_id
      and d.project_id = p_project_id
    for update;


    -- Validate optimistic concurrency snapshot.

    v_current_token :=
        private.get_custom_field_definition_snapshot(
            p_project_id,
            p_definition_id
        );

    perform private.validate_custom_field_snapshot(
        v_current_token,
        p_expected_snapshot_token
    );


    -- Locked planned dates must remain protected.

    if exists (

        select 1
        from public.custom_field_values v
        where v.project_id = p_project_id
          and v.field_definition_id = p_definition_id
          and v.is_locked = true

    ) then

        raise exception
            using
                errcode = '42501',
                message =
                    'A custom field containing locked values cannot be deactivated';

    end if;


    -- Count historical values that will remain preserved.

    select count(*)
    into v_preserved_values
    from public.custom_field_values v
    where v.project_id = p_project_id
      and v.field_definition_id = p_definition_id;


    -- Preserve existing transaction audit context.

    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(v_reason);


    -- Deactivate the definition without deleting its values.

    update public.custom_field_definitions
    set
        is_active = false,
        updated_by = v_user_id
    where id = p_definition_id
      and project_id = p_project_id
    returning *
    into strict v_definition;


    -- Restore previous audit context.

    perform private.set_audit_reason(
        v_previous_reason
    );


    -- Return the updated definition and fresh snapshots.

    return jsonb_build_object(

        'project_id',
            p_project_id,

        'definition_id',
            p_definition_id,

        'definition',
            to_jsonb(v_definition),

        'deactivated',
            true,

        'changed',
            true,

        'preserved_value_count',
            v_preserved_values,

        'definition_snapshot_token',
            private.get_custom_field_definition_snapshot(
                p_project_id,
                p_definition_id
            ),

        'creation_snapshot_token',
            private.get_custom_field_creation_snapshot(
                p_project_id
            )

    );

end;
$$;


ALTER FUNCTION "public"."deactivate_custom_field_definition"("p_project_id" "uuid", "p_definition_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."delete_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_existing public.activities%rowtype;

    v_parent_id uuid;
    v_activity_ids uuid[];

    v_parent_becomes_leaf boolean := false;
    v_previous_parent_progress numeric;

    v_remaining_siblings uuid[];

    v_reason text;
    v_previous_reason text;

    v_result jsonb;

begin

    -- =============================================
    -- 1. Authorization and project locking
    -- =============================================

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );

    perform private.require_editable_activity_structure(
        p_project_id
    );

    v_reason :=
        private.require_deletion_reason(
            p_reason
        );


    -- =============================================
    -- 2. Retrieve and lock the activity
    -- =============================================

    perform private.require_active_activity(
        p_project_id,
        p_activity_id
    );

    select a.*
    into strict v_existing

    from public.activities a

    where a.id = p_activity_id
      and a.project_id = p_project_id
      and a.is_deleted = false

    for update;


    -- =============================================
    -- 3. Optimistic concurrency
    -- =============================================

    if p_expected_updated_at is null then

        raise exception
            'Expected activity update timestamp is required'
            using errcode = '22023';

    end if;

    if v_existing.updated_at
       is distinct from p_expected_updated_at then

        raise exception
            'Activity has been modified. Reload before deleting'
            using errcode = '40001';

    end if;


    -- =============================================
    -- 4. Validate the source branch
    -- =============================================

    v_parent_id := v_existing.parent_id;

    perform private.validate_activity_structure_branch(
        p_project_id,
        v_parent_id
    );


    -- =============================================
    -- 5. Retrieve the entire subtree
    -- =============================================

    v_activity_ids :=
        private.get_activity_subtree_ids(
            p_project_id,
            p_activity_id
        );

    if cardinality(v_activity_ids) = 0 then

        raise exception
            'Activity subtree could not be located'
            using errcode = '22023';

    end if;


    -- =============================================
    -- 6. Detect parent-to-leaf transition
    -- =============================================

    if v_parent_id is not null then

        select not exists (

            select 1

            from public.activities a

            where a.project_id = p_project_id
              and a.parent_id = v_parent_id
              and a.is_deleted = false

              and not (
                  a.id = any(v_activity_ids)
              )

        )
        into v_parent_becomes_leaf;

        if v_parent_becomes_leaf then

            v_previous_parent_progress :=
                private.calculate_activity_progress(
                    p_project_id,
                    v_parent_id
                );

        end if;

    end if;


    -- =============================================
    -- 7. Set Audit History context
    -- =============================================

    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(
        v_reason
    );


    -- =============================================
    -- 8. Execute cascading soft deletion
    -- =============================================

    v_result :=
        private.soft_delete_activity_records(
            p_project_id,
            v_activity_ids,
            v_user_id,
            v_reason
        );


    -- =============================================
    -- 9. Normalize surviving sibling ordering
    -- =============================================

    v_remaining_siblings :=
        private.get_activity_sibling_order(
            p_project_id,
            v_parent_id
        );

    perform private.apply_activity_sibling_order(
        p_project_id,
        v_parent_id,
        v_remaining_siblings,
        v_user_id
    );


    -- =============================================
    -- 10. Retain progress when parent becomes leaf
    -- =============================================

    if v_parent_becomes_leaf then

        update public.activities

        set
            progress = private.validate_progress(
                v_previous_parent_progress
            ),

            updated_by = v_user_id

        where id = v_parent_id
          and project_id = p_project_id
          and is_deleted = false

          and progress is distinct from
              v_previous_parent_progress;

    end if;


    -- =============================================
    -- 11. Restore previous audit context
    -- =============================================

    perform private.rollup_activity_completion(p_project_id);

    perform private.set_audit_reason(
        v_previous_reason
    );


    -- =============================================
    -- 12. Return deletion summary
    -- =============================================

    return v_result || jsonb_build_object(

        'project_id',
            p_project_id,

        'activity_id',
            p_activity_id,

        'deletion_reason',
            v_reason,

        'project_progress',
            private.calculate_project_progress(
                p_project_id
            ),

        'parent_became_leaf',
            v_parent_becomes_leaf

    );

end;
$$;


ALTER FUNCTION "public"."delete_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."delete_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") IS 'Internal deletion implementation. Never grant direct application execution.';



CREATE OR REPLACE FUNCTION "public"."delete_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text", "p_expected_snapshot_token" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin

    perform private.begin_project_mutation(
        p_project_id
    );

    perform private.validate_deletion_snapshot(
        p_project_id,
        p_activity_id,
        p_expected_snapshot_token
    );

    return public.delete_activity(
        p_project_id,
        p_activity_id,
        p_expected_updated_at,
        p_reason
    );

end;
$$;


ALTER FUNCTION "public"."delete_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text", "p_expected_snapshot_token" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."delete_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text", "p_expected_snapshot_token" "text") IS 'Snapshot-protected cascading activity deletion.';



CREATE OR REPLACE FUNCTION "public"."delete_attachment"("p_project_id" "uuid", "p_attachment_id" "uuid", "p_snapshot_token" "text", "p_reason" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_actor uuid;

    v_attachment public.attachments;

    v_reason text;

    v_previous_reason text;

begin

    v_actor := private.begin_project_mutation(
        p_project_id
    );


    v_reason := private.require_deletion_reason(
        p_reason
    );


    select a.*

    into v_attachment

    from public.attachments a

    where a.id = p_attachment_id

      and a.project_id = p_project_id

      and not a.is_deleted

    for update;


    if not found then

        raise exception using
            errcode = '22023',
            message = 'Attachment unavailable';

    end if;


    perform private.validate_custom_field_snapshot(

        private.build_attachment_response(
            v_attachment
        ) ->> 'snapshot_token',

        p_snapshot_token

    );


    -- Active file custom field references must first
    -- be removed or replaced.

    if exists (

        select 1

        from public.custom_field_values v

        join public.custom_field_definitions d

            on d.id = v.field_definition_id

        where v.project_id = p_project_id

          and d.is_active

          and d.field_type = 'file'

          and v.field_value =
              to_jsonb(p_attachment_id::text)

          and (

              v.activity_id is null

              or exists (

                  select 1

                  from public.activities a

                  where a.id = v.activity_id

                    and not a.is_deleted

              )

          )

    ) then

        raise exception using
            errcode = '23514',
            message = 'Attachment is referenced by an active file custom field';

    end if;


    v_previous_reason := private.get_audit_reason();


    perform private.set_audit_reason(
        v_reason
    );


    update public.attachments

    set

        is_deleted = true,

        deleted_at = clock_timestamp(),

        deleted_by = v_actor,

        deletion_reason = v_reason

    where id = p_attachment_id;


    perform private.enforce_project_required_custom_fields(
        p_project_id
    );


    perform private.set_audit_reason(
        v_previous_reason
    );


    return jsonb_build_object(

        'attachment_id', p_attachment_id,

        'project_id', p_project_id,

        'deleted', true,

        'physical_file_preserved', true

    );

end;
$$;


ALTER FUNCTION "public"."delete_attachment"("p_project_id" "uuid", "p_attachment_id" "uuid", "p_snapshot_token" "text", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."delete_project"("p_project_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_existing public.projects%rowtype;

    v_activity_ids uuid[];

    v_reason text;
    v_previous_reason text;

    v_result jsonb;

    v_general_attachment_count integer := 0;
    v_remaining_dependency_count integer := 0;
    v_team_count integer := 0;
    v_reminder_count integer := 0;

begin

    -- =============================================
    -- 1. Authorization and project mutation lock
    -- =============================================

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );

    v_reason :=
        private.require_deletion_reason(
            p_reason
        );


    -- =============================================
    -- 2. Retrieve and lock the project
    -- =============================================

    select p.*
    into strict v_existing

    from public.projects p

    where p.id = p_project_id
      and p.is_deleted = false

    for update;


    -- =============================================
    -- 3. Optimistic concurrency validation
    -- =============================================

    if p_expected_updated_at is null then

        raise exception
            'Expected project update timestamp is required'
            using errcode = '22023';

    end if;

    if v_existing.updated_at
       is distinct from p_expected_updated_at then

        raise exception
            'Project has been modified. Reload before deleting'
            using errcode = '40001';

    end if;


    -- =============================================
    -- 4. Retrieve all project activity identifiers
    -- =============================================

    select coalesce(

        array_agg(a.id order by a.id),

        array[]::uuid[]

    )
    into v_activity_ids

    from public.activities a

    where a.project_id = p_project_id;


    -- =============================================
    -- 5. Prepare Audit History context
    -- =============================================

    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(
        v_reason
    );


    -- =============================================
    -- 6. Soft-delete all project activities
    -- =============================================

    v_result :=
        private.soft_delete_activity_records(
            p_project_id,
            v_activity_ids,
            v_user_id,
            v_reason
        );


    -- =============================================
    -- 7. Deactivate any remaining dependencies
    -- =============================================

    update public.activity_dependencies

    set
        is_active = false,
        removed_at = clock_timestamp(),
        removed_by = v_user_id,
        updated_by = v_user_id

    where project_id = p_project_id
      and is_active = true;

    get diagnostics
        v_remaining_dependency_count = row_count;


    -- =============================================
    -- 8. Soft-delete remaining project attachments
    -- =============================================

    update public.attachments

    set
        is_deleted = true,
        deleted_at = clock_timestamp(),
        deleted_by = v_user_id,
        deletion_reason = v_reason

    where project_id = p_project_id
      and is_deleted = false;

    get diagnostics
        v_general_attachment_count = row_count;


    -- =============================================
    -- 9. Deactivate project team assignments
    -- =============================================

    update public.project_members

    set
        is_active = false,
        removed_at = clock_timestamp(),
        removed_by = v_user_id

    where project_id = p_project_id
      and is_active = true;

    get diagnostics v_team_count = row_count;


    -- =============================================
    -- 10. Disable deadline reminders
    -- =============================================

    update public.project_reminder_settings

    set
        is_enabled = false,
        updated_by = v_user_id

    where project_id = p_project_id
      and is_enabled = true;

    get diagnostics v_reminder_count = row_count;


    -- =============================================
    -- 11. Soft-delete the project itself
    -- =============================================

    update public.projects

    set
        is_deleted = true,
        deleted_at = clock_timestamp(),
        deleted_by = v_user_id,
        deletion_reason = v_reason,
        updated_by = v_user_id

    where id = p_project_id
      and is_deleted = false;


    -- =============================================
    -- 12. Restore previous audit context
    -- =============================================

    perform private.set_audit_reason(
        v_previous_reason
    );


    -- =============================================
    -- 13. Return complete deletion summary
    -- =============================================

    return jsonb_build_object(

        'project_id',
            p_project_id,

        'project_deleted',
            true,

        'activities_deleted',
            (v_result ->> 'activities_deleted')::integer,

        'attachments_deleted',
            (v_result ->> 'attachments_deleted')::integer
            + v_general_attachment_count,

        'dependencies_deactivated',
            (v_result ->> 'dependencies_deactivated')::integer
            + v_remaining_dependency_count,

        'team_members_deactivated',
            v_team_count,

        'reminders_disabled',
            v_reminder_count,

        'deletion_reason',
            v_reason

    );

end;
$$;


ALTER FUNCTION "public"."delete_project"("p_project_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."delete_project"("p_project_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") IS 'Internal project deletion implementation. Never grant direct application execution.';



CREATE OR REPLACE FUNCTION "public"."delete_project"("p_project_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text", "p_expected_snapshot_token" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin

    perform private.begin_project_mutation(
        p_project_id
    );

    perform private.validate_deletion_snapshot(
        p_project_id,
        null::uuid,
        p_expected_snapshot_token
    );

    return public.delete_project(
        p_project_id,
        p_expected_updated_at,
        p_reason
    );

end;
$$;


ALTER FUNCTION "public"."delete_project"("p_project_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text", "p_expected_snapshot_token" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."delete_project"("p_project_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text", "p_expected_snapshot_token" "text") IS 'Snapshot-protected cascading project deletion.';



CREATE OR REPLACE FUNCTION "public"."dismiss_deadline_notification"("p_project_id" "uuid", "p_notification_type" "public"."notification_type", "p_notification_date" "date") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;
    v_today date;

    v_dismissed_at timestamptz;

    v_inserted integer;

begin

    v_user_id := private.require_active_user();

    v_today := private.application_today();


    -- Users may dismiss notifications only
    -- for accessible projects.

    if not private.can_access_project(p_project_id)
    then

        raise exception
            using
                errcode = '42501',
                message = 'Project access denied';

    end if;


    -- Reject invalid or outdated notification requests.

    if p_notification_type is null

    or p_notification_date is distinct from v_today

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid notification date or type';

    end if;


    -- Repeated dismissal is an idempotent operation.

    select d.dismissed_at

    into v_dismissed_at

    from public.notification_dismissals d

    where d.user_id = v_user_id

      and d.project_id = p_project_id

      and d.notification_type = p_notification_type

      and d.notification_date = p_notification_date;


    if found then

        return jsonb_build_object(

            'project_id', p_project_id,

            'notification_type', p_notification_type,

            'notification_date', p_notification_date,

            'dismissed', true,

            'changed', false,

            'dismissed_at', v_dismissed_at

        );

    end if;


    -- Verify that this notification is currently eligible.

    if not exists (

        select 1

        from
            private.get_eligible_deadline_notifications()
                n

        where n.project_id = p_project_id

          and n.notification_type =
                p_notification_type

          and n.notification_date =
                p_notification_date

    ) then

        raise exception
            using
                errcode = '22023',
                message =
                    'Notification is no longer eligible';

    end if;


    insert into public.notification_dismissals (

        user_id,
        project_id,
        notification_type,
        notification_date

    )

    values (

        v_user_id,
        p_project_id,
        p_notification_type,
        p_notification_date

    )

    on conflict (

        user_id,
        project_id,
        notification_type,
        notification_date

    )

    do nothing;


    get diagnostics v_inserted = row_count;


    select d.dismissed_at

    into strict v_dismissed_at

    from public.notification_dismissals d

    where d.user_id = v_user_id

      and d.project_id = p_project_id

      and d.notification_type = p_notification_type

      and d.notification_date = p_notification_date;


    return jsonb_build_object(

        'project_id', p_project_id,

        'notification_type', p_notification_type,

        'notification_date', p_notification_date,

        'dismissed', true,

        'changed', v_inserted = 1,

        'dismissed_at', v_dismissed_at

    );

end;
$$;


ALTER FUNCTION "public"."dismiss_deadline_notification"("p_project_id" "uuid", "p_notification_type" "public"."notification_type", "p_notification_date" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."finalize_attachment_upload"("p_upload_id" "uuid", "p_field_definition_id" "uuid" DEFAULT NULL::"uuid", "p_field_snapshot_token" "text" DEFAULT NULL::"text", "p_reason" "text" DEFAULT NULL::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_actor uuid;

    v_reservation
        private.attachment_upload_reservations;

    v_attachment public.attachments;

    v_object storage.objects;

    v_previous_reason text;

    v_field_result jsonb;

begin

    v_actor := private.require_active_user();


    select r.*

    into v_reservation

    from private.attachment_upload_reservations r

    where r.id = p_upload_id

      and r.requested_by = v_actor;


    if not found then

        raise exception using
            errcode = '42501',
            message = 'Upload authorization unavailable';

    end if;


    perform private.begin_project_mutation(
        v_reservation.project_id
    );


    select r.*

    into strict v_reservation

    from private.attachment_upload_reservations r

    where r.id = p_upload_id

    for update;


    if v_reservation.pending_activity_id is not null then
        raise exception 'Pending activity attachment must be registered during activity creation' using errcode = '22023';
    end if;
    -- Safe retry after a successful registration.

    if v_reservation.finalized_at is not null then

        select a.*

        into v_attachment

        from public.attachments a

        where a.id = p_upload_id

          and not a.is_deleted;


        if not found then

            raise exception using
                errcode = '22023',
                message = 'Registered attachment unavailable';

        end if;


        return private.build_attachment_response(
            v_attachment
        ) || jsonb_build_object(
            'already_finalized', true
        );

    end if;


    if v_reservation.cancelled_at is not null

       or v_reservation.expires_at <= clock_timestamp()

    then

        raise exception using
            errcode = '22023',
            message = 'Upload authorization expired or cancelled';

    end if;


    perform private.validate_attachment_target(

        v_reservation.project_id,

        v_reservation.activity_id

    );


    select o.*

    into v_object

    from storage.objects o

    where o.bucket_id = 'project-attachments'

      and o.name = v_reservation.storage_path;


    if not found then

        raise exception using
            errcode = '22023',
            message = 'Uploaded file not found';

    end if;


    -- Verify storage-recorded owner, size and MIME type.

    if v_object.owner_id

        is distinct from v_actor::text

    then

        raise exception using
            errcode = '42501',
            message = 'Uploaded file ownership mismatch';

    end if;


    if (

        v_object.metadata ->> 'size'

    )::bigint is distinct from
        v_reservation.file_size_bytes

    or (

        v_object.metadata ->> 'mimetype'

    ) is distinct from
        v_reservation.mime_type

    then

        raise exception using
            errcode = '23514',
            message = 'Uploaded file metadata mismatch';

    end if;


    if (

        p_field_definition_id is null

    ) <> (

        p_field_snapshot_token is null

    ) then

        raise exception using
            errcode = '22023',
            message = 'Custom field and snapshot token must be provided together';

    end if;


    if p_field_definition_id is not null

       and not exists (

           select 1

           from public.custom_field_definitions d

           where d.id = p_field_definition_id

             and d.project_id =
                 v_reservation.project_id

             and d.is_active

             and d.field_type = 'file'

       )

    then

        raise exception using
            errcode = '22023',
            message = 'Invalid file custom field';

    end if;


    v_previous_reason := private.get_audit_reason();


    perform private.set_audit_reason(

        coalesce(

            nullif(btrim(p_reason), ''),

            'Attachment uploaded'

        )

    );


    insert into public.attachments (

        id,
        project_id,
        activity_id,
        original_file_name,
        storage_bucket,
        storage_path,
        mime_type,
        file_size_bytes,
        description,
        uploaded_by

    )
    values (

        v_reservation.id,
        v_reservation.project_id,
        v_reservation.activity_id,
        v_reservation.original_file_name,
        'project-attachments',
        v_reservation.storage_path,
        v_reservation.mime_type,
        v_reservation.file_size_bytes,
        v_reservation.description,
        v_actor

    )
    returning * into v_attachment;


    if p_field_definition_id is not null then

        v_field_result :=
            public.upsert_custom_field_value(

                v_reservation.project_id,

                v_reservation.activity_id,

                p_field_definition_id,

                to_jsonb(v_attachment.id::text),

                p_field_snapshot_token,

                coalesce(
                    nullif(btrim(p_reason), ''),
                    'Attachment assigned to custom field'
                )

            );

    end if;


    update private.attachment_upload_reservations

    set finalized_at = clock_timestamp()

    where id = p_upload_id;


    perform private.set_audit_reason(
        v_previous_reason
    );


    return private.build_attachment_response(
        v_attachment
    ) || jsonb_build_object(

        'already_finalized', false,

        'custom_field_result', v_field_result

    );

end;
$$;


ALTER FUNCTION "public"."finalize_attachment_upload"("p_upload_id" "uuid", "p_field_definition_id" "uuid", "p_field_snapshot_token" "text", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."generate_completed_project_report"("p_project_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text" DEFAULT NULL::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $_$
declare

    v_user_id uuid;

    v_project public.projects;

    v_current_data jsonb;

    v_current_token text;

    v_report public.project_reports;

begin

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );


    v_project :=
        private.require_active_project(
            p_project_id
        );


    if v_project.status <> 'completed' then

        raise exception
            using
                errcode = '22023',
                message =
                    'Report generation requires a completed project';

    end if;


    if p_expected_snapshot_token is null

       or p_expected_snapshot_token
          !~ '^[0-9a-f]{64}$'

    then

        raise exception
            using
                errcode = '22023',
                message = 'A valid report preview token is required';

    end if;


    v_current_data :=
        private.build_complete_report_payload(
            p_project_id
        );


    v_current_token :=
        private.calculate_report_content_hash(
            v_current_data
        );


    if v_current_token
        is distinct from p_expected_snapshot_token

    then

        raise exception
            using
                errcode = '40001',
                message =
                    'Report content changed. Refresh the report preview.';

    end if;


    v_report :=
        private.persist_completed_project_report(

            p_project_id,

            p_reason

        );


    -- Verify that the actual persisted content matches
    -- the preview, excluding new generation metadata.
    --
    -- This also protects against report-relevant changes
    -- outside the normal project mutation lock.

    if (

        v_report.report_data - 'generation'

    ) is distinct from v_current_data

    or private.calculate_report_content_hash(

        v_report.report_data - 'generation'

    ) is distinct from p_expected_snapshot_token

    then

        raise exception
            using
                errcode = '40001',
                message =
                    'Report content changed during generation. Refresh the preview.';

    end if;


    return private.build_project_report_response(

        v_report,

        true

    )

    || jsonb_build_object(

        'generated', true,

        'is_preview', false,

        'is_persisted', true,

        'integrity_verified', true

    );

end;
$_$;


ALTER FUNCTION "public"."generate_completed_project_report"("p_project_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_activity_details"("p_project_id" "uuid", "p_activity_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_activity public.activities;

    v_owner jsonb;

    v_child_count bigint;

begin

    perform private.require_project_read_access(
        p_project_id
    );


    select a.*

    into v_activity

    from public.activities a

    where a.id = p_activity_id

      and a.project_id = p_project_id

      and not a.is_deleted;


    -- Use the same response for missing, deleted and
    -- cross-project activity identifiers.

    if not found then

        raise exception
            using
                errcode = '42501',
                message = 'Activity unavailable';

    end if;


    select jsonb_build_object(

        'id', p.id,

        'full_name', p.full_name,

        'department', p.department,

        'designation', p.designation,

        'is_active', p.is_active

    )

    into v_owner

    from public.profiles p

    where p.id = v_activity.owner_id;


    select count(*)

    into v_child_count

    from public.activities a

    where a.project_id = p_project_id

      and a.parent_id = p_activity_id

      and not a.is_deleted;


    return jsonb_build_object(

        'activity', to_jsonb(v_activity),

        'owner', v_owner,

        'hierarchy_path',
            private.get_activity_hierarchy_path(
                p_activity_id
            ),

        'effective_progress',
            private.calculate_activity_progress(
                p_project_id,
                p_activity_id
            ),

        'schedule_health',
            private.get_activity_schedule_health(
                p_project_id,
                p_activity_id
            ),

        'days_remaining',
            private.calculate_days_remaining(
                v_activity.planned_completion_date
            ),

        'child_count', v_child_count,

        'is_leaf', v_child_count = 0,

        'is_main_stage',
            v_activity.parent_id is null,

        'planned_date_locked', true,

        'can_manage_project',
            private.can_manage_project(p_project_id)

    );

end;
$$;


ALTER FUNCTION "public"."get_activity_details"("p_project_id" "uuid", "p_activity_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."get_activity_details"("p_project_id" "uuid", "p_activity_id" "uuid") IS 'Authorized individual activity retrieval. Deleted and cross-project activity identifiers are rejected.';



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


CREATE OR REPLACE FUNCTION "public"."get_assignable_project_users"("p_project_id" "uuid", "p_search" "text" DEFAULT NULL::"text", "p_limit" integer DEFAULT 50, "p_offset" integer DEFAULT 0) RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project public.projects%rowtype;
    v_search text;
    v_users jsonb;
    v_total bigint;

begin

    perform private.require_project_manager(
        p_project_id
    );

    v_project :=
        private.require_active_project(
            p_project_id
        );

    if p_limit is null
       or p_limit < 1
       or p_limit > 100 then

        raise exception
            'Page size must be between 1 and 100'
            using errcode = '22023';

    end if;

    if p_offset is null
       or p_offset < 0 then

        raise exception
            'Page offset must not be negative'
            using errcode = '22023';

    end if;

    v_search :=
        nullif(
            btrim(p_search),
            ''
        );

    if length(v_search) > 250 then

        raise exception
            'Search text exceeds 250 characters'
            using errcode = '22023';

    end if;


    with eligible_users as (

        select
            p.id,
            p.full_name,
            p.role,
            p.department,
            p.designation,
            p.avatar_path

        from public.profiles p

        where p.is_active = true

          and p.role in (
              'project_manager',
              'technical_evaluation_team'
          )

          and p.id <>
              v_project.project_manager_id

          and not exists (

              select 1
              from public.project_members m

              where m.project_id = p_project_id
                and m.user_id = p.id
                and m.is_active = true

          )

          and (

              v_search is null

              or strpos(
                  lower(p.full_name),
                  lower(v_search)
              ) > 0

              or strpos(
                  lower(coalesce(p.department, '')),
                  lower(v_search)
              ) > 0

              or strpos(
                  lower(coalesce(p.designation, '')),
                  lower(v_search)
              ) > 0

          )

    ),

    paginated_users as (

        select *
        from eligible_users

        order by full_name, id

        limit p_limit
        offset p_offset

    )

    select

        (
            select count(*)
            from eligible_users
        ),

        (
            select coalesce(

                jsonb_agg(
                    to_jsonb(u)
                    order by u.full_name, u.id
                ),

                '[]'::jsonb

            )
            from paginated_users u
        )

    into v_total, v_users;


    return jsonb_build_object(

        'project_id', p_project_id,
        'users', v_users,
        'total_count', v_total,
        'limit', p_limit,
        'offset', p_offset

    );

end;
$$;


ALTER FUNCTION "public"."get_assignable_project_users"("p_project_id" "uuid", "p_search" "text", "p_limit" integer, "p_offset" integer) OWNER TO "postgres";


COMMENT ON FUNCTION "public"."get_assignable_project_users"("p_project_id" "uuid", "p_search" "text", "p_limit" integer, "p_offset" integer) IS 'Returns active eligible PM and TET accounts with search and pagination.';



CREATE OR REPLACE FUNCTION "public"."get_attachment_details"("p_attachment_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_attachment public.attachments;

begin

    perform private.require_active_user();


    select a.*

    into v_attachment

    from public.attachments a

    where a.id = p_attachment_id

      and not a.is_deleted

      and private.can_download_attachment_object(

          a.storage_bucket,

          a.storage_path

      );


    if not found then

        raise exception using
            errcode = '42501',
            message = 'Attachment unavailable';

    end if;


    return private.build_attachment_response(
        v_attachment
    );

end;
$$;


ALTER FUNCTION "public"."get_attachment_details"("p_attachment_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_audit_entry"("p_audit_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_entry public.audit_logs;

    v_project_is_deleted boolean;

begin

    perform private.require_active_user();


    select a.*

    into v_entry

    from public.audit_logs a

    where a.id = p_audit_id

      and private.can_access_project_audit(
          a.project_id
      );


    -- Missing and unauthorized records produce
    -- the same response.

    if not found then

        raise exception
            using
                errcode = '42501',
                message = 'Audit entry unavailable';

    end if;


    select p.is_deleted

    into strict v_project_is_deleted

    from public.projects p

    where p.id = v_entry.project_id;


    return private.build_audit_entry_response(

        v_entry,

        true

    )

    || jsonb_build_object(

        'project_is_deleted',

        v_project_is_deleted

    );

end;
$$;


ALTER FUNCTION "public"."get_audit_entry"("p_audit_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."get_audit_entry"("p_audit_id" "uuid") IS 'Returns an immutable authorized audit record, including before and after values and original planned dates.';



CREATE OR REPLACE FUNCTION "public"."get_audit_project_details"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project public.projects;

    v_manager_name text;

    v_deleted_by_name text;

    v_statistics jsonb;

    v_report_count bigint;

begin

    perform private.require_active_user();


    if not private.can_access_project_audit(
        p_project_id
    ) then

        raise exception
            using
                errcode = '42501',
                message = 'Historical project unavailable';

    end if;


    select p.*

    into strict v_project

    from public.projects p

    where p.id = p_project_id;


    select p.full_name

    into v_manager_name

    from public.profiles p

    where p.id = v_project.project_manager_id;


    select p.full_name

    into v_deleted_by_name

    from public.profiles p

    where p.id = v_project.deleted_by;


    select jsonb_build_object(

        'total_entries', count(*),

        'first_audit_at', min(a.performed_at),

        'latest_audit_at', max(a.performed_at),

        'project_deletion_count',

            count(*) filter (

                where a.action_type::text =
                    'project_deleted'

            ),

        'activity_deletion_count',

            count(*) filter (

                where a.action_type::text =
                    'activity_deleted'

            ),

        'report_generation_count',

            count(*) filter (

                where a.action_type::text =
                    'report_generated'

            )

    )

    into v_statistics

    from public.audit_logs a

    where a.project_id = p_project_id;


    select count(*)

    into v_report_count

    from public.project_reports r

    where r.project_id = p_project_id;


    return jsonb_build_object(

        'project_id', v_project.id,

        'project_code', v_project.project_code,

        'project_name', v_project.name,

        'description', v_project.description,

        'department', v_project.department,

        'category', v_project.category,

        'status', v_project.status,

        'priority', v_project.priority,

        'project_manager_id',
            v_project.project_manager_id,

        'project_manager_name',
            v_manager_name,

        'planned_start_date',
            v_project.planned_start_date,

        'planned_completion_date',
            v_project.planned_completion_date,

        'actual_start_date',
            v_project.actual_start_date,

        'actual_completion_date',
            v_project.actual_completion_date,

        'is_deleted', v_project.is_deleted,

        'deleted_at', v_project.deleted_at,

        'deleted_by', v_project.deleted_by,

        'deleted_by_name', v_deleted_by_name,

        'deletion_reason', v_project.deletion_reason,

        'created_at', v_project.created_at,

        'updated_at', v_project.updated_at,

        'audit_statistics', v_statistics,

        'preserved_report_count', v_report_count,

        'can_access_live_project',

            private.can_access_project(p_project_id),

        'is_read_only', true,

        'can_restore', false

    );

end;
$$;


ALTER FUNCTION "public"."get_audit_project_details"("p_project_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."get_audit_project_details"("p_project_id" "uuid") IS 'Read-only historical project information without restoring ordinary project access.';



CREATE OR REPLACE FUNCTION "public"."get_current_user_context"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_profile jsonb;

    v_preferences jsonb;

    v_is_pm boolean;

begin

    v_profile :=
        private.get_current_user_profile_data();


    v_preferences :=
        public.get_my_preferences();


    v_is_pm :=
        v_profile ->> 'role' = 'project_manager';


    return jsonb_build_object(

        'is_authenticated', true,

        'has_application_access', true,

        'user_id', v_profile ->> 'id',

        'role', v_profile ->> 'role',

        'profile', v_profile,

        'preferences', v_preferences,

        'permissions', jsonb_build_object(

            'can_create_projects', v_is_pm,

            'can_manage_assigned_projects', v_is_pm,

            'can_generate_project_reports', v_is_pm,

            'can_view_assigned_projects', true,

            'can_view_authorized_reports', true,

            'can_update_own_profile', true,

            'can_update_own_preferences', true,

            'is_project_read_only', not v_is_pm

        )

    );

end;
$$;


ALTER FUNCTION "public"."get_current_user_context"() OWNER TO "postgres";


COMMENT ON FUNCTION "public"."get_current_user_context"() IS 'Authenticated PMS session initialization. Requires an active application profile. Role capabilities do not replace project-specific authorization.';



CREATE OR REPLACE FUNCTION "public"."get_custom_field_definition_details"("p_project_id" "uuid", "p_definition_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_definition public.custom_field_definitions%rowtype;

    v_targets jsonb;

    v_value_count integer;

    v_locked_value_count integer;

    v_missing_required_count integer;

begin

    v_user_id :=
        private.require_project_manager(
            p_project_id
        );


    v_definition :=
        private.require_custom_field_definition(
            p_project_id,
            p_definition_id,
            false
        );


    select

        count(*)::integer,

        count(*) filter (
            where v.is_locked
        )::integer

    into

        v_value_count,

        v_locked_value_count

    from public.custom_field_values v

    where v.project_id = p_project_id

      and v.field_definition_id =
          p_definition_id;


    -- Inactive definitions are retained for history.
    -- Active value-entry targets are not returned.

    if not v_definition.is_active then

        return jsonb_build_object(

            'definition', to_jsonb(v_definition),

            'targets', '[]'::jsonb,

            'target_count', 0,

            'value_count', v_value_count,

            'locked_value_count',
                v_locked_value_count,

            'missing_required_count', 0,

            'can_manage_fields', false,

            'snapshot_token',

                private.get_custom_field_definition_snapshot(
                    p_project_id,
                    p_definition_id
                )

        );

    end if;


    with targets as (

        -- Main project target.

        select

            null::uuid as activity_id,

            p.name as target_name,

            p.name as hierarchy_path,

            0 as target_order

        from public.projects p

        where p.id = p_project_id

          and p.is_deleted = false

          and v_definition.field_scope
              in ('project', 'both')


        union all


        -- All applicable non-deleted activities.

        select

            a.id,

            a.name,

            private.get_activity_hierarchy_path(
                a.id
            ),

            1

        from public.activities a

        where a.project_id = p_project_id

          and a.is_deleted = false

          and v_definition.field_scope
              in ('activity', 'both')

    )

    select coalesce(

        jsonb_agg(

            jsonb_build_object(

                'activity_id', t.activity_id,

                'target_name', t.target_name,

                'hierarchy_path',
                    t.hierarchy_path,

                'target_type',

                    case

                        when t.activity_id is null
                            then 'project'

                        else 'activity'

                    end,

                'field',

                    private.build_custom_field_value_response(

                        p_project_id,

                        t.activity_id,

                        p_definition_id,

                        true

                    )

            )

            order by

                t.target_order,

                t.hierarchy_path,

                t.activity_id

        ),

        '[]'::jsonb

    )

    into v_targets

    from targets t;


    select count(*)::integer

    into v_missing_required_count

    from jsonb_array_elements(v_targets) t(value)

    where (

        t.value -> 'field'
                ->> 'is_missing_required'

    )::boolean = true;


    return jsonb_build_object(

        'definition', to_jsonb(v_definition),

        'targets', v_targets,

        'target_count',

            jsonb_array_length(v_targets),

        'value_count', v_value_count,

        'locked_value_count',
            v_locked_value_count,

        'missing_required_count',
            v_missing_required_count,

        'can_manage_fields', true,

        'snapshot_token',

            private.get_custom_field_definition_snapshot(

                p_project_id,

                p_definition_id

            )

    );

end;
$$;


ALTER FUNCTION "public"."get_custom_field_definition_details"("p_project_id" "uuid", "p_definition_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."get_custom_field_definition_details"("p_project_id" "uuid", "p_definition_id" "uuid") IS 'Returns PM-authorized definition details and applicable project and activity targets for field management.';



CREATE OR REPLACE FUNCTION "public"."get_custom_field_definitions"("p_project_id" "uuid", "p_include_inactive" boolean DEFAULT false) RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_can_manage boolean;

    v_definitions jsonb;

begin

    v_user_id :=
        private.require_active_user();


    if not private.can_access_project(
        p_project_id
    ) then

        raise exception
            'Project access denied'
            using errcode = '42501';

    end if;


    perform private.require_active_project(
        p_project_id
    );


    v_can_manage :=
        private.can_manage_project(
            p_project_id
        );


    if coalesce(p_include_inactive, false)
       and not v_can_manage then

        raise exception
            'Only Project Managers can view inactive custom field definitions'
            using errcode = '42501';

    end if;


    select coalesce(

        jsonb_agg(

            jsonb_build_object(

                'id', d.id,

                'project_id', d.project_id,

                'field_key', d.field_key,

                'field_label', d.field_label,

                'description', d.description,

                'field_type', d.field_type,

                'field_scope', d.field_scope,

                'is_required', d.is_required,

                'options', d.options,

                'sort_order', d.sort_order,

                'is_active', d.is_active,

                'created_at', d.created_at,

                'updated_at', d.updated_at,

                'value_count',
                    stats.value_count,

                'locked_value_count',
                    stats.locked_value_count,

                'has_values',
                    stats.value_count > 0,

                'has_locked_values',
                    stats.locked_value_count > 0,

                'can_edit_definition',
                    v_can_manage and d.is_active,

                'can_change_type',

                    v_can_manage
                    and d.is_active
                    and stats.value_count = 0,

                'can_change_scope',

                    v_can_manage
                    and d.is_active
                    and stats.value_count = 0,

                'can_deactivate',

                    v_can_manage
                    and d.is_active
                    and stats.locked_value_count = 0,

                'snapshot_token',

                    case

                        when v_can_manage then

                            private.get_custom_field_definition_snapshot(
                                p_project_id,
                                d.id
                            )

                        else null

                    end

            )

            order by
                d.sort_order,
                d.field_label,
                d.id

        ),

        '[]'::jsonb

    )

    into v_definitions

    from public.custom_field_definitions d

    cross join lateral (

        select

            count(*) as value_count,

            count(*) filter (
                where v.is_locked
            ) as locked_value_count

        from public.custom_field_values v

        where v.project_id = p_project_id

          and v.field_definition_id = d.id

    ) stats

    where d.project_id = p_project_id

      and (

          d.is_active = true

          or (

              v_can_manage

              and coalesce(
                  p_include_inactive,
                  false
              )

          )

      );


    return jsonb_build_object(

        'project_id', p_project_id,

        'can_manage_fields', v_can_manage,

        'definitions', v_definitions,

        'definition_count',

            jsonb_array_length(
                v_definitions
            )

    );

end;
$$;


ALTER FUNCTION "public"."get_custom_field_definitions"("p_project_id" "uuid", "p_include_inactive" boolean) OWNER TO "postgres";


COMMENT ON FUNCTION "public"."get_custom_field_definitions"("p_project_id" "uuid", "p_include_inactive" boolean) IS 'Returns authorized project custom field definitions and configuration permissions.';



CREATE OR REPLACE FUNCTION "public"."get_custom_field_values"("p_project_id" "uuid", "p_activity_id" "uuid" DEFAULT NULL::"uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_can_manage boolean;

    v_fields jsonb;

    v_missing_required_count integer;

begin

    v_user_id :=
        private.require_active_user();


    if not private.can_access_project(
        p_project_id
    ) then

        raise exception
            'Project access denied'
            using errcode = '42501';

    end if;


    perform private.require_active_project(
        p_project_id
    );


    if p_activity_id is not null then

        perform private.require_active_activity(
            p_project_id,
            p_activity_id
        );

    end if;


    v_can_manage :=
        private.can_manage_project(
            p_project_id
        );


    select coalesce(

        jsonb_agg(

            private.build_custom_field_value_response(

                p_project_id,

                p_activity_id,

                d.id,

                v_can_manage

            )

            order by
                d.sort_order,
                d.field_label,
                d.id

        ),

        '[]'::jsonb

    )

    into v_fields

    from public.custom_field_definitions d

    where d.project_id = p_project_id

      and d.is_active = true

      and (

          d.field_scope = 'both'

          or (

              p_activity_id is null

              and d.field_scope = 'project'

          )

          or (

              p_activity_id is not null

              and d.field_scope = 'activity'

          )

      );


    select count(*)::integer

    into v_missing_required_count

    from jsonb_array_elements(v_fields) f(value)

    where (

        f.value ->> 'is_missing_required'

    )::boolean = true;


    return jsonb_build_object(

        'project_id', p_project_id,

        'activity_id', p_activity_id,

        'target_type',

            case

                when p_activity_id is null
                    then 'project'

                else 'activity'

            end,

        'can_manage_fields', v_can_manage,

        'fields', v_fields,

        'field_count',

            jsonb_array_length(v_fields),

        'missing_required_count',

            v_missing_required_count,

        'required_fields_complete',

            v_missing_required_count = 0

    );

end;
$$;


ALTER FUNCTION "public"."get_custom_field_values"("p_project_id" "uuid", "p_activity_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."get_custom_field_values"("p_project_id" "uuid", "p_activity_id" "uuid") IS 'Returns applicable project or activity custom fields, including unsaved fields and immutable planned date metadata.';



CREATE OR REPLACE FUNCTION "public"."get_deadline_notification_preference"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;
    v_enabled boolean;

begin

    v_user_id := private.require_active_user();

    select p.deadline_popups_enabled

    into v_enabled

    from public.user_preferences p

    where p.user_id = v_user_id;

    return jsonb_build_object(

        'user_id', v_user_id,

        'deadline_popups_enabled',
            coalesce(v_enabled, true)

    );

end;
$$;


ALTER FUNCTION "public"."get_deadline_notification_preference"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_deadline_notifications"("p_limit" integer DEFAULT 20) RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;
    v_today date;

    v_enabled boolean;
    v_result jsonb;

begin

    v_user_id := private.require_active_user();

    v_today := private.application_today();


    if p_limit is null
       or p_limit not between 1 and 100

    then

        raise exception
            using
                errcode = '22023',
                message =
                    'Notification limit must be between 1 and 100';

    end if;


    select coalesce(

        (
            select p.deadline_popups_enabled
            from public.user_preferences p
            where p.user_id = v_user_id
        ),

        true

    )

    into v_enabled;


    if not v_enabled then

        return jsonb_build_object(

            'user_id', v_user_id,

            'as_of_date', v_today,

            'popups_enabled', false,

            'total_count', 0,

            'returned_count', 0,

            'has_more', false,

            'notifications', '[]'::jsonb

        );

    end if;


    with eligible as materialized (

        select

            n.*,

            case n.notification_type

                when 'project_overdue' then 1

                when 'project_due_today' then 2

                else 3

            end as severity_order

        from
            private.get_eligible_deadline_notifications()
                n

        where not exists (

            select 1

            from public.notification_dismissals d

            where d.user_id = v_user_id

              and d.project_id = n.project_id

              and d.notification_type =
                    n.notification_type

              and d.notification_date =
                    n.notification_date

        )

    ),

    selected as (

        select *

        from eligible

        order by

            severity_order,

            planned_completion_date,

            project_id

        limit p_limit

    )

    select jsonb_build_object(

        'user_id', v_user_id,

        'as_of_date', v_today,

        'popups_enabled', true,

        'total_count',
            (select count(*) from eligible),

        'returned_count',
            (select count(*) from selected),

        'has_more',
            (select count(*) from eligible) > p_limit,

        'notifications',

            coalesce(

                (

                    select jsonb_agg(

                        jsonb_build_object(

                            'project_id',
                                s.project_id,

                            'project_code',
                                s.project_code,

                            'project_name',
                                s.project_name,

                            'priority',
                                s.priority,

                            'status',
                                s.status,

                            'progress',
                                s.progress,

                            'planned_completion_date',
                                s.planned_completion_date,

                            'days_remaining',
                                s.days_remaining,

                            'notification_type',
                                s.notification_type,

                            'notification_date',
                                s.notification_date,

                            'reminder_days',
                                s.reminder_days

                        )

                        order by

                            s.severity_order,

                            s.planned_completion_date,

                            s.project_id

                    )

                    from selected s

                ),

                '[]'::jsonb

            )

    )

    into v_result;


    return v_result;

end;
$$;


ALTER FUNCTION "public"."get_deadline_notifications"("p_limit" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_my_preferences"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_preferences public.user_preferences;

begin

    v_user_id := private.require_active_user();


    select p.*

    into v_preferences

    from public.user_preferences p

    where p.user_id = v_user_id;


    if not found then

        return jsonb_build_object(

            'user_id', v_user_id,

            'theme', 'system',

            'project_view', 'grid',

            'sidebar_collapsed', false,

            'deadline_popups_enabled', true,

            'reduced_motion', false,

            'page_size', 12,

            'is_persisted', false,

            'created_at', null,

            'updated_at', null

        );

    end if;


    return jsonb_build_object(

        'user_id', v_preferences.user_id,

        'theme', v_preferences.theme,

        'project_view', v_preferences.project_view,

        'sidebar_collapsed',
            v_preferences.sidebar_collapsed,

        'deadline_popups_enabled',
            v_preferences.deadline_popups_enabled,

        'reduced_motion',
            v_preferences.reduced_motion,

        'page_size', v_preferences.page_size,

        'is_persisted', true,

        'created_at', v_preferences.created_at,

        'updated_at', v_preferences.updated_at

    );

end;
$$;


ALTER FUNCTION "public"."get_my_preferences"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_my_profile"() RETURNS "jsonb"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    select private.get_current_user_profile_data();

$$;


ALTER FUNCTION "public"."get_my_profile"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_portfolio_dashboard"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;
    v_result jsonb;

begin

    v_user_id := private.require_active_user();

    with portfolio as materialized (

        select *
        from private.get_accessible_portfolio_projects()

    ),

    summary as (

        select jsonb_build_object(

            'total_projects', count(*),

            'not_started', count(*) filter (
                where status = 'not_started'
            ),

            'in_progress', count(*) filter (
                where status = 'in_progress'
            ),

            'under_review', count(*) filter (
                where status = 'under_review'
            ),

            'on_hold', count(*) filter (
                where status = 'on_hold'
            ),

            'blocked', count(*) filter (
                where status = 'blocked'
            ),

            'completed', count(*) filter (
                where status = 'completed'
            ),

            'cancelled', count(*) filter (
                where status = 'cancelled'
            ),

            'overdue', count(*) filter (
                where schedule_health = 'overdue'
            ),

            'due_today', count(*) filter (
                where schedule_health = 'due_today'
            ),

            'due_soon', count(*) filter (
                where schedule_health = 'due_soon'
            ),

            'on_track', count(*) filter (
                where schedule_health = 'on_track'
            ),

            'overall_progress',

                coalesce(
                    round(
                        avg(progress) filter (
                            where status <> 'cancelled'
                        ),
                        2
                    ),
                    0
                )

        ) as data

        from portfolio

    ),

    status_distribution as (

        select jsonb_agg(

            jsonb_build_object(
                'status', s.value,
                'count', (
                    select count(*)
                    from portfolio p
                    where p.status = s.value
                )
            )

            order by s.ordinality

        ) as data

        from unnest(
            enum_range(null::public.project_status)
        ) with ordinality as s(value, ordinality)

    ),

    priority_distribution as (

        select jsonb_agg(

            jsonb_build_object(
                'priority', s.value,
                'count', (
                    select count(*)
                    from portfolio p
                    where p.priority = s.value
                )
            )

            order by s.ordinality

        ) as data

        from unnest(
            enum_range(null::public.priority_level)
        ) with ordinality as s(value, ordinality)

    ),

    health_distribution as (

        select jsonb_agg(

            jsonb_build_object(
                'schedule_health', s.value,
                'count', (
                    select count(*)
                    from portfolio p
                    where p.schedule_health = s.value
                )
            )

            order by s.ordinality

        ) as data

        from unnest(
            enum_range(null::public.schedule_health)
        ) with ordinality as s(value, ordinality)

    ),

    upcoming_deadlines as (

        select coalesce(

            jsonb_agg(
                to_jsonb(d)
                order by
                    d.planned_completion_date,
                    d.project_id
            ),

            '[]'::jsonb

        ) as data

        from (

            select
                project_id,
                project_code,
                project_name,
                priority,
                status,
                planned_completion_date,
                progress,
                schedule_health,
                days_remaining

            from portfolio

            where status not in (
                'completed',
                'cancelled'
            )

              and days_remaining >= 0

            order by
                planned_completion_date,
                project_id

            limit 10

        ) d

    ),

    overdue_projects as (

        select coalesce(

            jsonb_agg(
                to_jsonb(d)
                order by
                    d.planned_completion_date,
                    d.project_id
            ),

            '[]'::jsonb

        ) as data

        from (

            select
                project_id,
                project_code,
                project_name,
                priority,
                status,
                planned_completion_date,
                progress,
                schedule_health,
                days_remaining

            from portfolio

            where schedule_health = 'overdue'

            order by
                planned_completion_date,
                project_id

            limit 10

        ) d

    ),

    recent_projects as (

        select coalesce(

            jsonb_agg(
                to_jsonb(r)
                order by
                    r.updated_at desc,
                    r.project_id
            ),

            '[]'::jsonb

        ) as data

        from (

            select *
            from portfolio

            order by
                updated_at desc,
                project_id

            limit 10

        ) r

    )

    select jsonb_build_object(

        'user_id', v_user_id,

        'role', private.current_user_role(),

        'as_of_date', private.application_today(),

        'summary', summary.data,
        'projects', coalesce((select jsonb_agg(
            jsonb_build_object('project_id', p.project_id, 'project_code', p.project_code,
              'project_name', p.project_name, 'status', p.status, 'priority', p.priority,
              'progress', p.progress, 'schedule_health', p.schedule_health,
              'days_remaining', p.days_remaining, 'planned_completion_date', p.planned_completion_date,
              'actual_completion_date', p.actual_completion_date,
              'stages', coalesce((select jsonb_agg(jsonb_build_object(
                'id', a.id, 'name', a.name, 'status', a.status,
                'planned_completion_date', a.planned_completion_date,
                'actual_completion_date', a.actual_completion_date,
                'schedule_health', private.get_activity_schedule_health(p.project_id, a.id)
              ) order by h.sort_path, a.id)
              from private.get_project_dashboard_activities(p.project_id) h
              join public.activities a on a.id = h.activity_id and a.project_id = p.project_id
              where a.parent_id is null and not a.is_deleted), '[]'::jsonb))
            order by p.updated_at desc, p.project_id) from portfolio p), '[]'::jsonb),

        'status_distribution',
            status_distribution.data,

        'priority_distribution',
            priority_distribution.data,

        'schedule_health_distribution',
            health_distribution.data,

        'upcoming_deadlines',
            upcoming_deadlines.data,

        'overdue_projects',
            overdue_projects.data,

        'recent_projects',
            recent_projects.data

    )

    into v_result

    from summary
    cross join status_distribution
    cross join priority_distribution
    cross join health_distribution
    cross join upcoming_deadlines
    cross join overdue_projects
    cross join recent_projects;

    return v_result;

end;
$$;


ALTER FUNCTION "public"."get_portfolio_dashboard"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_project_activities"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_activities jsonb;

begin

    perform private.require_project_read_access(
        p_project_id
    );


    select coalesce(

        jsonb_agg(

            to_jsonb(h)

            || jsonb_build_object(

                'name', a.name,

                'description', a.description,

                'department', a.department,

                'owner_id', a.owner_id,
                'responsible', a.responsible,

                'owner_name', owner.full_name,

                'remarks', a.remarks,

                'planned_date_locked', true,

                'created_at', a.created_at

            )

            order by h.sort_path, h.activity_id

        ),

        '[]'::jsonb

    )

    into v_activities

    from private.get_project_dashboard_activities(
        p_project_id
    ) h

    join public.activities a

        on a.id = h.activity_id

       and a.project_id = p_project_id

       and not a.is_deleted

    left join public.profiles owner

        on owner.id = a.owner_id;


    return jsonb_build_object(

        'project_id', p_project_id,

        'activities', v_activities,

        'total_count',
            jsonb_array_length(v_activities),

        'can_manage_project',
            private.can_manage_project(p_project_id),

        'hierarchy_format',
            'ordered_flat_hierarchy'

    );

end;
$$;


ALTER FUNCTION "public"."get_project_activities"("p_project_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."get_project_activities"("p_project_id" "uuid") IS 'Ordered flat activity hierarchy with parent references, effective progress and immutable planned dates.';



CREATE OR REPLACE FUNCTION "public"."get_project_closure_details"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;
    v_project public.projects;
    v_closure public.project_closure_details;
    v_exists boolean;

begin

    v_user_id := private.require_active_user();

    if not private.can_access_project(p_project_id) then

        raise exception
            using
                errcode = '42501',
                message = 'Project access denied';

    end if;


    v_project :=
        private.require_active_project(p_project_id);


    select c.*
    into v_closure
    from public.project_closure_details c
    where c.project_id = p_project_id;

    v_exists := found;


    return jsonb_build_object(

        'project_id', p_project_id,

        'status', v_project.status,

        'has_closure', v_exists,

        'closure',
            case
                when v_exists then to_jsonb(v_closure)
                else null
            end,

        'can_edit_closure',
            v_exists
            and v_project.status = 'completed'
            and private.can_manage_project(p_project_id),

        'report_eligible',
            v_exists
            and v_project.status = 'completed'

    );

end;
$$;


ALTER FUNCTION "public"."get_project_closure_details"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_project_completion_eligibility"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;
    v_project public.projects;
    v_blockers jsonb;
    v_can_manage boolean;
    v_latest_actual_date date;

begin

    v_user_id := private.require_active_user();

    if not private.can_access_project(p_project_id) then

        raise exception
            using
                errcode = '42501',
                message = 'Project access denied';

    end if;

    v_project :=
        private.require_active_project(p_project_id);

    v_can_manage :=
        private.can_manage_project(p_project_id);

    v_blockers :=
        private.get_project_completion_blockers(
            p_project_id
        );


    select max(a.actual_completion_date)
    into v_latest_actual_date

    from private.get_eligible_activities(p_project_id) e

    join public.activities a
        on a.id = e.id;


    return jsonb_build_object(

        'project_id', p_project_id,

        'project_name', v_project.name,

        'status', v_project.status,

        'overall_progress',
            private.calculate_project_progress(
                p_project_id
            ),

        'planned_completion_date',
            v_project.planned_completion_date,

        'actual_start_date',
            v_project.actual_start_date,

        'actual_completion_date',
            v_project.actual_completion_date,

        'latest_activity_completion_date',
            v_latest_actual_date,

        'maximum_actual_completion_date',
            private.application_today(),

        'can_manage_project',
            v_can_manage,

        'is_eligible',
            jsonb_array_length(v_blockers) = 0,

        'can_complete',
            v_can_manage
            and jsonb_array_length(v_blockers) = 0,

        'blocker_count',
            jsonb_array_length(v_blockers),

        'blockers',
            v_blockers,

        'snapshot_token',
            case
                when v_can_manage then
                    private.get_project_completion_snapshot(
                        p_project_id
                    )
                else null
            end

    );

end;
$$;


ALTER FUNCTION "public"."get_project_completion_eligibility"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_project_creation_users"("p_search" "text" DEFAULT NULL::"text", "p_limit" integer DEFAULT 50, "p_offset" integer DEFAULT 0) RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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
$$;


ALTER FUNCTION "public"."get_project_creation_users"("p_search" "text", "p_limit" integer, "p_offset" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_project_dashboard"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;
    v_project public.projects;
    v_can_manage boolean;
    v_result jsonb;

begin

    -- Authenticate and authorize.

    v_user_id :=
        private.require_active_user();

    if not private.can_access_project(p_project_id)
    then

        raise exception
            using
                errcode = '42501',
                message = 'Project access denied';

    end if;

    v_project :=
        private.require_active_project(
            p_project_id
        );

    v_can_manage :=
        private.can_manage_project(
            p_project_id
        );


    with activities as materialized (

        select *
        from private.get_project_dashboard_activities(
            p_project_id
        )

    ),

    activity_summary as (

        select jsonb_build_object(

            'total_activities', count(*),

            'total_stages', count(*) filter (
                where parent_id is null
            ),

            'total_subparts', count(*) filter (
                where parent_id is not null
            ),

            'leaf_activities', count(*) filter (
                where is_leaf
            ),

            'eligible_activities', count(*) filter (
                where is_eligible
            ),

            'not_started', count(*) filter (
                where status = 'not_started'
            ),

            'in_progress', count(*) filter (
                where status = 'in_progress'
            ),

            'under_review', count(*) filter (
                where status = 'under_review'
            ),

            'on_hold', count(*) filter (
                where status = 'on_hold'
            ),

            'blocked', count(*) filter (
                where status = 'blocked'
            ),

            'completed', count(*) filter (
                where status = 'completed'
            ),

            'cancelled', count(*) filter (
                where status = 'cancelled'
            ),

            'overdue', count(*) filter (
                where schedule_health = 'overdue'
                  and is_eligible
            ),

            'due_today', count(*) filter (
                where schedule_health = 'due_today'
                  and is_eligible
            ),

            'due_soon', count(*) filter (
                where schedule_health = 'due_soon'
                  and is_eligible
            )

        ) as data

        from activities

    ),

    status_distribution as (

        select jsonb_agg(

            jsonb_build_object(

                'status', s.value,

                'count', (
                    select count(*)
                    from activities a
                    where a.status = s.value
                )

            )

            order by s.ordinality

        ) as data

        from unnest(
            enum_range(null::public.activity_status)
        ) with ordinality as s(value, ordinality)

    ),

    priority_distribution as (

        select jsonb_agg(

            jsonb_build_object(

                'priority', s.value,

                'count', (
                    select count(*)
                    from activities a
                    where a.priority = s.value
                )

            )

            order by s.ordinality

        ) as data

        from unnest(
            enum_range(null::public.priority_level)
        ) with ordinality as s(value, ordinality)

    ),

    health_distribution as (

        select jsonb_agg(

            jsonb_build_object(

                'schedule_health', s.value,

                'count', (
                    select count(*)
                    from activities a
                    where a.schedule_health = s.value
                )

            )

            order by s.ordinality

        ) as data

        from unnest(
            enum_range(null::public.schedule_health)
        ) with ordinality as s(value, ordinality)

    ),

    stage_progress as (

        select coalesce(

            jsonb_agg(

                to_jsonb(s)

                order by
                    s.sort_order,
                    s.activity_id

            ),

            '[]'::jsonb

        ) as data

        from (

            select

                activity_id,
                activity_name,
                sort_order,
                priority,
                status,
                progress,
                planned_completion_date,
                actual_completion_date,
                schedule_health,
                days_remaining,
                child_count,
                is_eligible

            from activities

            where parent_id is null

        ) s

    ),

    stage_schedule as (

        select coalesce(

            jsonb_agg(

                jsonb_build_object(

                    'activity_id',
                        a.activity_id,

                    'stage_name',
                        a.activity_name,

                    'sort_order',
                        a.sort_order,

                    'status',
                        a.status,

                    'planned_completion_date',
                        a.planned_completion_date,

                    'actual_completion_date',
                        a.actual_completion_date

                )

                order by
                    a.sort_order,
                    a.activity_id

            ),

            '[]'::jsonb

        ) as data

        from activities a

        where a.parent_id is null
          and a.is_eligible

    ),

    activity_hierarchy as (

        select coalesce(

            jsonb_agg(

                to_jsonb(a)

                order by
                    a.sort_path,
                    a.activity_id

            ),

            '[]'::jsonb

        ) as data

        from activities a

    ),

    overdue_activities as (

        select coalesce(

            jsonb_agg(

                to_jsonb(a)

                order by
                    a.planned_completion_date,
                    a.activity_id

            ),

            '[]'::jsonb

        ) as data

        from (

            select
                activity_id,
                parent_id,
                activity_name,
                hierarchy_path,
                priority,
                status,
                progress,
                planned_completion_date,
                days_remaining,
                schedule_health

            from activities

            where schedule_health = 'overdue'
              and is_eligible

            order by
                planned_completion_date,
                activity_id

            limit 10

        ) a

    ),

    upcoming_activities as (

        select coalesce(

            jsonb_agg(

                to_jsonb(a)

                order by
                    a.planned_completion_date,
                    a.activity_id

            ),

            '[]'::jsonb

        ) as data

        from (

            select
                activity_id,
                parent_id,
                activity_name,
                hierarchy_path,
                priority,
                status,
                progress,
                planned_completion_date,
                days_remaining,
                schedule_health

            from activities

            where status not in (
                'completed',
                'cancelled'
            )

              and is_eligible
              and days_remaining >= 0

            order by
                planned_completion_date,
                activity_id

            limit 10

        ) a

    )

    select jsonb_build_object(

        'project_id',
            p_project_id,

        'user_id',
            v_user_id,

        'role',
            private.current_user_role(),

        'can_manage_project',
            v_can_manage,

        'as_of_date',
            private.application_today(),

        'project',
            to_jsonb(v_project),

        'summary',

            jsonb_build_object(

                'overall_progress',

                    private.calculate_project_progress(
                        p_project_id
                    ),

                'schedule_health',

                    private.get_project_schedule_health(
                        p_project_id
                    ),

                'days_remaining',

                    private.calculate_days_remaining(
                        v_project.planned_completion_date
                    )

            ) || activity_summary.data,

        'status_distribution',
            status_distribution.data,

        'priority_distribution',
            priority_distribution.data,

        'schedule_health_distribution',
            health_distribution.data,

        'stage_progress',
            stage_progress.data,

        'stage_schedule',
            stage_schedule.data,

        'activity_hierarchy',
            activity_hierarchy.data,

        'overdue_activities',
            overdue_activities.data,

        'upcoming_activities',
            upcoming_activities.data

    )

    into v_result

    from activity_summary
    cross join status_distribution
    cross join priority_distribution
    cross join health_distribution
    cross join stage_progress
    cross join stage_schedule
    cross join activity_hierarchy
    cross join overdue_activities
    cross join upcoming_activities;

    return v_result;

end;
$$;


ALTER FUNCTION "public"."get_project_dashboard"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_project_details"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project public.projects;

    v_manager jsonb;

    v_can_manage boolean;

begin

    perform private.require_project_read_access(
        p_project_id
    );


    select p.*

    into strict v_project

    from public.projects p

    where p.id = p_project_id

      and not p.is_deleted;


    select jsonb_build_object(

        'id', p.id,

        'full_name', p.full_name,

        'department', p.department,

        'designation', p.designation,

        'is_active', p.is_active

    )

    into v_manager

    from public.profiles p

    where p.id = v_project.project_manager_id;


    v_can_manage :=
        private.can_manage_project(p_project_id);


    return jsonb_build_object(

        'project', to_jsonb(v_project),

        'project_manager', v_manager,

        'overall_progress',
            private.calculate_project_progress(
                p_project_id
            ),

        'schedule_health',
            private.get_project_schedule_health(
                p_project_id
            ),

        'days_remaining',
            private.calculate_days_remaining(
                v_project.planned_completion_date
            ),

        'planned_dates_locked', true,

        'can_manage_project', v_can_manage,

        'is_project_read_only', not v_can_manage,

        'is_completed',
            v_project.status = 'completed',

        'activity_count',

            (

                select count(*)

                from public.activities a

                where a.project_id = p_project_id

                  and not a.is_deleted

            ),

        'main_stage_count',

            (

                select count(*)

                from public.activities a

                where a.project_id = p_project_id

                  and a.parent_id is null

                  and not a.is_deleted

            ),

        'report_eligible',

            v_project.status = 'completed'

            and exists (

                select 1

                from public.project_closure_details c

                where c.project_id = p_project_id

            )

    );

end;
$$;


ALTER FUNCTION "public"."get_project_details"("p_project_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."get_project_details"("p_project_id" "uuid") IS 'Detailed project retrieval requiring an active profile and current project authorization.';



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


CREATE OR REPLACE FUNCTION "public"."get_project_reminder_settings"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_settings public.project_reminder_settings;

begin

    v_user_id := private.require_active_user();

    if not private.can_access_project(p_project_id)
    then

        raise exception
            using
                errcode = '42501',
                message = 'Project access denied';

    end if;

    perform private.require_active_project(
        p_project_id
    );

    select r.*
    into v_settings
    from public.project_reminder_settings r
    where r.project_id = p_project_id;

    return jsonb_build_object(

        'project_id', p_project_id,

        'is_enabled',
            coalesce(v_settings.is_enabled, true),

        'reminder_days',
            coalesce(v_settings.reminder_days, 7),

        'notify_due_soon',
            coalesce(v_settings.notify_due_soon, true),

        'notify_due_today',
            coalesce(v_settings.notify_due_today, true),

        'notify_overdue',
            coalesce(v_settings.notify_overdue, true),

        'updated_at',
            v_settings.updated_at,

        'can_manage_settings',
            private.can_manage_project(p_project_id)

    );

end;
$$;


ALTER FUNCTION "public"."get_project_reminder_settings"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_project_report"("p_report_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_report public.project_reports;

begin

    v_report :=
        private.require_accessible_project_report(
            p_report_id
        );


    if private.verify_project_report_integrity(
        v_report.id
    ) is distinct from true

    then

        raise exception
            using
                errcode = '23514',
                message =
                    'Stored report integrity verification failed';

    end if;


    return private.build_project_report_response(

        v_report,

        true

    )

    || jsonb_build_object(

        'is_preview', false,

        'is_persisted', true,

        'integrity_verified', true

    );

end;
$$;


ALTER FUNCTION "public"."get_project_report"("p_report_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_project_report_audit"("p_report_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_report public.project_reports;

    v_audit public.audit_logs;

    v_has_audit boolean;

    v_integrity_valid boolean := false;

    v_audit_data jsonb;

begin

    perform private.require_active_user();


    select r.*

    into v_report

    from public.project_reports r

    where r.id = p_report_id

      and private.can_access_project_audit(
          r.project_id
      );


    if not found then

        raise exception
            using
                errcode = '42501',
                message = 'Report audit unavailable';

    end if;


    select a.*

    into v_audit

    from public.audit_logs a

    where a.project_id = v_report.project_id

      and a.entity_id = v_report.id

      and a.entity_type::text = 'report'

      and a.action_type::text = 'report_generated';


    v_has_audit := found;


    if v_has_audit then

        v_integrity_valid := coalesce(

            v_audit.performed_by =
                v_report.generated_by

            and v_audit.performed_by_role =
                v_report.generated_by_role

            and v_audit.entity_name =
                v_report.report_reference

            and (

                v_audit.after_data
                    ->> 'content_hash'

            ) = v_report.content_hash,

            false

        );


        v_audit_data :=
            private.build_audit_entry_response(
                v_audit,
                true
            );

    end if;


    return jsonb_build_object(

        'report_id', v_report.id,

        'project_id', v_report.project_id,

        'report_reference',
            v_report.report_reference,

        'has_generation_audit', v_has_audit,

        'audit_integrity_valid', v_integrity_valid,

        'audit', v_audit_data

    );

end;
$$;


ALTER FUNCTION "public"."get_project_report_audit"("p_report_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."get_project_report_audit"("p_report_id" "uuid") IS 'Authorized report generation audit retrieval, including owner-only access after project deletion.';



CREATE OR REPLACE FUNCTION "public"."get_project_report_eligibility"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project public.projects;

    v_can_manage boolean;

    v_is_eligible boolean := false;

    v_report_count bigint;

    v_latest_report jsonb;

    v_blockers jsonb := '[]'::jsonb;

begin

    v_project :=
        private.require_report_project_access(
            p_project_id
        );

    v_can_manage := coalesce(

        private.can_manage_project(p_project_id),

        false

    );


    if v_project.status <> 'completed' then

        v_blockers := jsonb_build_array(

            jsonb_build_object(

                'code', 'project_not_completed',

                'message',
                    'Reports require a completed project'

            )

        );

    else

        begin

            perform
                private.validate_formal_completion_integrity(
                    p_project_id
                );

            v_is_eligible := true;

        exception

            when sqlstate '23514'
              or sqlstate '22023'

            then

                v_blockers := jsonb_build_array(

                    jsonb_build_object(

                        'code',
                            'project_integrity_failed',

                        'message',
                            'Completed project integrity validation failed'

                    )

                );

        end;

    end if;


    select count(*)
    into v_report_count
    from public.project_reports r
    where r.project_id = p_project_id;


    select private.build_project_report_response(
        r,
        false
    )
    into v_latest_report
    from public.project_reports r
    where r.project_id = p_project_id
    order by r.generated_at desc, r.id desc
    limit 1;


    return jsonb_build_object(

        'project_id', p_project_id,

        'project_code', v_project.project_code,

        'project_name', v_project.name,

        'project_status', v_project.status,

        'is_eligible', v_is_eligible,

        'can_preview', v_is_eligible,

        'can_generate',
            v_is_eligible and v_can_manage,

        'can_view_history', true,

        'can_manage_project', v_can_manage,

        'report_count', v_report_count,

        'has_reports', v_report_count > 0,

        'latest_report', v_latest_report,

        'blocker_count',
            jsonb_array_length(v_blockers),

        'blockers', v_blockers

    );

end;
$$;


ALTER FUNCTION "public"."get_project_report_eligibility"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_project_team"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project public.projects%rowtype;

    v_owner jsonb;
    v_members jsonb;

    v_can_manage boolean;
    v_snapshot_token text;

begin

    perform private.require_active_user();

    if not private.can_access_project(
        p_project_id
    ) then

        raise exception
            'Project access denied'
            using errcode = '42501';

    end if;

    v_project :=
        private.require_active_project(
            p_project_id
        );

    v_can_manage :=
        private.can_manage_project(
            p_project_id
        );

    select jsonb_build_object(

        'user_id', p.id,
        'full_name', p.full_name,
        'role', p.role,
        'department', p.department,
        'designation', p.designation,
        'avatar_path', p.avatar_path,
        'is_active', p.is_active,
        'is_project_owner', true

    )
    into v_owner

    from public.profiles p

    where p.id =
        v_project.project_manager_id;


    select coalesce(

        jsonb_agg(

            jsonb_build_object(

                'membership_id', m.id,
                'user_id', p.id,
                'full_name', p.full_name,
                'role', p.role,
                'department', p.department,
                'designation', p.designation,
                'avatar_path', p.avatar_path,
                'is_active', p.is_active,
                'assigned_at', m.assigned_at,
                'assigned_by', m.assigned_by,
                'is_project_owner', false

            )

            order by p.full_name, p.id

        ),

        '[]'::jsonb

    )
    into v_members

    from public.project_members m

    join public.profiles p
        on p.id = m.user_id

    where m.project_id = p_project_id
      and m.is_active = true;


    if v_can_manage then

        v_snapshot_token :=
            private.get_project_team_snapshot(
                p_project_id
            );

    end if;


    return jsonb_build_object(

        'project_id', p_project_id,
        'project_owner', v_owner,
        'members', v_members,
        'member_count',
            jsonb_array_length(v_members),
        'can_manage_team', v_can_manage,
        'snapshot_token', v_snapshot_token

    );

end;
$$;


ALTER FUNCTION "public"."get_project_team"("p_project_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."get_project_team"("p_project_id" "uuid") IS 'Returns authorized project team information and a management snapshot token for authorized project managers.';



CREATE OR REPLACE FUNCTION "public"."list_attachments"("p_project_id" "uuid", "p_activity_id" "uuid" DEFAULT NULL::"uuid", "p_include_activity_attachments" boolean DEFAULT false, "p_limit" integer DEFAULT 24, "p_offset" integer DEFAULT 0) RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_result jsonb;

begin

    perform private.require_active_user();


    if not private.can_access_project(
        p_project_id
    ) then

        raise exception using
            errcode = '42501',
            message = 'Attachment access denied';

    end if;


    perform private.validate_attachment_target(
        p_project_id,
        p_activity_id
    );


    if p_limit is null
       or p_limit not between 1 and 100
       or p_offset is null
       or p_offset < 0
       or p_include_activity_attachments is null
    then

        raise exception using
            errcode = '22023',
            message = 'Invalid attachment list parameters';

    end if;


    with filtered as materialized (

        select a.*

        from public.attachments a

        where a.project_id = p_project_id

          and not a.is_deleted

          and (

              a.activity_id is not distinct from
                  p_activity_id

              or (

                  p_activity_id is null

                  and p_include_activity_attachments

              )

          )

          and (

              a.activity_id is null

              or exists (

                  select 1

                  from public.activities activity

                  where activity.id = a.activity_id

                    and not activity.is_deleted

              )

          )

    ),

    paginated as (

        select f.*

        from filtered f

        order by f.uploaded_at desc, f.id desc

        limit p_limit

        offset p_offset

    )

    select jsonb_build_object(

        'project_id', p_project_id,

        'activity_id', p_activity_id,

        'attachments', coalesce(

            (

                select jsonb_agg(

                    private.build_attachment_response(p)

                    order by p.uploaded_at desc, p.id desc

                )

                from paginated p

            ),

            '[]'::jsonb

        ),

        'total_count',

            (select count(*) from filtered),

        'returned_count',

            (select count(*) from paginated),

        'limit', p_limit,

        'offset', p_offset,

        'has_more',

            (select count(*) from filtered)
                > p_offset::bigint + p_limit

    )

    into v_result;


    return v_result;

end;
$$;


ALTER FUNCTION "public"."list_attachments"("p_project_id" "uuid", "p_activity_id" "uuid", "p_include_activity_attachments" boolean, "p_limit" integer, "p_offset" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."list_audit_history"("p_project_id" "uuid" DEFAULT NULL::"uuid", "p_entity_type" "text" DEFAULT NULL::"text", "p_entity_id" "uuid" DEFAULT NULL::"uuid", "p_action_type" "text" DEFAULT NULL::"text", "p_performed_by" "uuid" DEFAULT NULL::"uuid", "p_from" timestamp with time zone DEFAULT NULL::timestamp with time zone, "p_to" timestamp with time zone DEFAULT NULL::timestamp with time zone, "p_search" "text" DEFAULT NULL::"text", "p_include_deleted_projects" boolean DEFAULT true, "p_limit" integer DEFAULT 24, "p_offset" integer DEFAULT 0) RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_search text;

    v_result jsonb;

begin

    perform private.require_active_user();


    -- Explicit project requests must be authorized.

    if p_project_id is not null

       and not private.can_access_project_audit(
           p_project_id
       )

    then

        raise exception
            using
                errcode = '42501',
                message = 'Audit History access denied';

    end if;


    -- Validate pagination.

    if p_limit is null

       or p_limit not between 1 and 100

       or p_offset is null

       or p_offset < 0

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid audit pagination';

    end if;


    if p_include_deleted_projects is null then

        raise exception
            using
                errcode = '22023',
                message = 'Deleted project filter is required';

    end if;


    -- Date range uses inclusive start and exclusive end.

    if p_from is not null

       and p_to is not null

       and p_from >= p_to

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid audit date range';

    end if;


    v_search := nullif(btrim(p_search), '');


    if length(v_search) > 250

       or length(p_entity_type) > 100

       or length(p_action_type) > 100

    then

        raise exception
            using
                errcode = '22023',
                message = 'Audit filter exceeds maximum length';

    end if;


    with authorized_projects as materialized (

        select

            p.id,

            p.is_deleted

        from public.projects p

        where (

            p_project_id is null

            or p.id = p_project_id

        )

        and (

            p_include_deleted_projects

            or not p.is_deleted

        )

        and private.can_access_project_audit(p.id)

    ),

    filtered_entries as materialized (

        select

            a.id,

            a.performed_at,

            p.is_deleted as project_is_deleted

        from public.audit_logs a

        join authorized_projects p

            on p.id = a.project_id

        where (

            p_entity_type is null

            or a.entity_type::text = p_entity_type

        )

        and (

            p_entity_id is null

            or a.entity_id = p_entity_id

        )

        and (

            p_action_type is null

            or a.action_type::text = p_action_type

        )

        and (

            p_performed_by is null

            or a.performed_by = p_performed_by

        )

        and (

            p_from is null

            or a.performed_at >= p_from

        )

        and (

            p_to is null

            or a.performed_at < p_to

        )

        and (

            v_search is null

            or strpos(

                lower(coalesce(a.project_name, '')),

                lower(v_search)

            ) > 0

            or strpos(

                lower(coalesce(a.entity_name, '')),

                lower(v_search)

            ) > 0

            or strpos(

                lower(coalesce(a.hierarchy_path, '')),

                lower(v_search)

            ) > 0

            or strpos(

                lower(coalesce(a.performed_by_name, '')),

                lower(v_search)

            ) > 0

            or strpos(

                lower(coalesce(a.reason, '')),

                lower(v_search)

            ) > 0

            or strpos(

                lower(a.action_type::text),

                lower(v_search)

            ) > 0

        )

    ),

    paginated_entries as materialized (

        select f.*

        from filtered_entries f

        order by

            f.performed_at desc,

            f.id desc

        limit p_limit

        offset p_offset

    )

    select jsonb_build_object(

        'entries',

        coalesce(

            (

                select jsonb_agg(

                    private.build_audit_entry_response(
                        a,
                        false
                    )

                    || jsonb_build_object(

                        'project_is_deleted',

                        f.project_is_deleted

                    )

                    order by

                        f.performed_at desc,

                        f.id desc

                )

                from paginated_entries f

                join public.audit_logs a

                    on a.id = f.id

            ),

            '[]'::jsonb

        ),

        'project_id', p_project_id,

        'total_count',

            (select count(*) from filtered_entries),

        'returned_count',

            (select count(*) from paginated_entries),

        'limit', p_limit,

        'offset', p_offset,

        'has_more',

            (

                select count(*)

                from filtered_entries

            ) > p_offset::bigint + p_limit,

        'includes_deleted_projects',

            p_include_deleted_projects,

        'sort_order', 'newest_first'

    )

    into v_result;


    return v_result;

end;
$$;


ALTER FUNCTION "public"."list_audit_history"("p_project_id" "uuid", "p_entity_type" "text", "p_entity_id" "uuid", "p_action_type" "text", "p_performed_by" "uuid", "p_from" timestamp with time zone, "p_to" timestamp with time zone, "p_search" "text", "p_include_deleted_projects" boolean, "p_limit" integer, "p_offset" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."list_audit_projects"("p_search" "text" DEFAULT NULL::"text", "p_visibility" "text" DEFAULT 'all'::"text", "p_limit" integer DEFAULT 24, "p_offset" integer DEFAULT 0) RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_search text;

    v_result jsonb;

begin

    perform private.require_active_user();


    if p_visibility is null

       or p_visibility not in (

           'all',

           'active',

           'deleted'

       )

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid historical project filter';

    end if;


    if p_limit is null

       or p_limit not between 1 and 100

       or p_offset is null

       or p_offset < 0

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid pagination parameters';

    end if;


    v_search := nullif(btrim(p_search), '');


    if length(v_search) > 250 then

        raise exception
            using
                errcode = '22023',
                message = 'Search exceeds maximum length';

    end if;


    with authorized_projects as materialized (

        select p.*

        from public.projects p

        where private.can_access_project_audit(p.id)

          and (

              p_visibility = 'all'

              or (

                  p_visibility = 'active'

                  and not p.is_deleted

              )

              or (

                  p_visibility = 'deleted'

                  and p.is_deleted

              )

          )

          and (

              v_search is null

              or strpos(

                  lower(p.name),

                  lower(v_search)

              ) > 0

              or strpos(

                  lower(p.project_code),

                  lower(v_search)

              ) > 0

          )

    ),

    project_history as materialized (

        select

            p.*,

            history.audit_count,

            history.latest_audit_at

        from authorized_projects p

        cross join lateral (

            select

                count(*) as audit_count,

                max(a.performed_at)
                    as latest_audit_at

            from public.audit_logs a

            where a.project_id = p.id

        ) history

    ),

    paginated_projects as materialized (

        select p.*

        from project_history p

        order by

            p.latest_audit_at desc nulls last,

            p.id desc

        limit p_limit

        offset p_offset

    )

    select jsonb_build_object(

        'projects',

        coalesce(

            (

                select jsonb_agg(

                    jsonb_build_object(

                        'project_id', p.id,

                        'project_code', p.project_code,

                        'project_name', p.name,

                        'status', p.status,

                        'is_deleted', p.is_deleted,

                        'deleted_at', p.deleted_at,

                        'project_manager_id',
                            p.project_manager_id,

                        'project_manager_name',
                            manager.full_name,

                        'audit_count', p.audit_count,

                        'latest_audit_at',
                            p.latest_audit_at

                    )

                    order by

                        p.latest_audit_at desc nulls last,

                        p.id desc

                )

                from paginated_projects p

                join public.profiles manager

                    on manager.id = p.project_manager_id

            ),

            '[]'::jsonb

        ),

        'visibility', p_visibility,

        'total_count',

            (select count(*) from project_history),

        'returned_count',

            (select count(*) from paginated_projects),

        'limit', p_limit,

        'offset', p_offset,

        'has_more',

            (

                select count(*)

                from project_history

            ) > p_offset::bigint + p_limit

    )

    into v_result;


    return v_result;

end;
$$;


ALTER FUNCTION "public"."list_audit_projects"("p_search" "text", "p_visibility" "text", "p_limit" integer, "p_offset" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."list_project_reports"("p_project_id" "uuid", "p_limit" integer DEFAULT 20, "p_offset" integer DEFAULT 0) RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project public.projects;

    v_total_count bigint;

    v_reports jsonb;

begin

    v_project :=
        private.require_report_project_access(
            p_project_id
        );


    if p_limit is null

       or p_limit < 1

       or p_limit > 100

    then

        raise exception
            using
                errcode = '22023',
                message =
                    'Report page size must be between 1 and 100';

    end if;


    if p_offset is null or p_offset < 0 then

        raise exception
            using
                errcode = '22023',
                message =
                    'Report page offset must be nonnegative';

    end if;


    select count(*)

    into v_total_count

    from public.project_reports r

    where r.project_id = p_project_id;


    select coalesce(

        jsonb_agg(

            private.build_project_report_response(
                q.report_row,
                false
            )

            order by q.generated_at desc, q.id desc

        ),

        '[]'::jsonb

    )

    into v_reports

    from (

        select

            r as report_row,

            r.generated_at,

            r.id

        from public.project_reports r

        where r.project_id = p_project_id

        order by r.generated_at desc, r.id desc

        limit p_limit

        offset p_offset

    ) q;


    return jsonb_build_object(

        'project_id', p_project_id,

        'project_name', v_project.name,

        'total_count', v_total_count,

        'returned_count',
            jsonb_array_length(v_reports),

        'limit', p_limit,

        'offset', p_offset,

        'has_more',

            p_offset::bigint
            + jsonb_array_length(v_reports)
            < v_total_count,

        'reports', v_reports

    );

end;
$$;


ALTER FUNCTION "public"."list_project_reports"("p_project_id" "uuid", "p_limit" integer, "p_offset" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."list_projects"("p_search" "text" DEFAULT NULL::"text", "p_status" "public"."project_status" DEFAULT NULL::"public"."project_status", "p_priority" "public"."priority_level" DEFAULT NULL::"public"."priority_level", "p_schedule_health" "public"."schedule_health" DEFAULT NULL::"public"."schedule_health", "p_sort_by" "text" DEFAULT 'updated_at'::"text", "p_sort_direction" "text" DEFAULT 'desc'::"text", "p_limit" integer DEFAULT 12, "p_offset" integer DEFAULT 0) RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_search text;

    v_result jsonb;

begin

    v_user_id := private.require_active_user();

    v_search := nullif(btrim(p_search), '');


    -- Validate pagination and sorting.

    if p_limit is null
       or p_limit not between 1 and 100

       or p_offset is null
       or p_offset < 0

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid pagination parameters';

    end if;


    if p_sort_by is null

       or p_sort_by not in (

           'name',
           'project_code',
           'created_at',
           'updated_at',
           'planned_completion_date'

       )

       or p_sort_direction is null

       or p_sort_direction not in ('asc', 'desc')

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid project sorting parameters';

    end if;


    if length(v_search) > 250 then

        raise exception
            using
                errcode = '22023',
                message = 'Search exceeds 250 characters';

    end if;


    with authorized_projects as materialized (

        select

            p.*,

            private.get_project_schedule_health(
                p.id
            ) as schedule_health

        from public.projects p

        where not p.is_deleted

          and private.can_access_project(p.id)

          and (

              p_status is null

              or p.status = p_status

          )

          and (

              p_priority is null

              or p.priority = p_priority

          )

          and (

              v_search is null

              or strpos(
                  lower(p.name),
                  lower(v_search)
              ) > 0

              or strpos(
                  lower(p.project_code),
                  lower(v_search)
              ) > 0

              or strpos(
                  lower(coalesce(p.description, '')),
                  lower(v_search)
              ) > 0

              or strpos(
                  lower(coalesce(p.department, '')),
                  lower(v_search)
              ) > 0

          )

    ),

    filtered_projects as materialized (

        select p.*

        from authorized_projects p

        where p_schedule_health is null

           or p.schedule_health::text =
              p_schedule_health::text

    ),

    ordered_projects as (

        select

            p.*,

            row_number() over (

                order by

                    case when
                        p_sort_by = 'name'
                        and p_sort_direction = 'asc'
                    then lower(p.name) end asc,

                    case when
                        p_sort_by = 'name'
                        and p_sort_direction = 'desc'
                    then lower(p.name) end desc,

                    case when
                        p_sort_by = 'project_code'
                        and p_sort_direction = 'asc'
                    then lower(p.project_code) end asc,

                    case when
                        p_sort_by = 'project_code'
                        and p_sort_direction = 'desc'
                    then lower(p.project_code) end desc,

                    case when
                        p_sort_by = 'created_at'
                        and p_sort_direction = 'asc'
                    then p.created_at end asc,

                    case when
                        p_sort_by = 'created_at'
                        and p_sort_direction = 'desc'
                    then p.created_at end desc,

                    case when
                        p_sort_by = 'updated_at'
                        and p_sort_direction = 'asc'
                    then p.updated_at end asc,

                    case when
                        p_sort_by = 'updated_at'
                        and p_sort_direction = 'desc'
                    then p.updated_at end desc,

                    case when
                        p_sort_by = 'planned_completion_date'
                        and p_sort_direction = 'asc'
                    then p.planned_completion_date end asc,

                    case when
                        p_sort_by = 'planned_completion_date'
                        and p_sort_direction = 'desc'
                    then p.planned_completion_date end desc,

                    p.id asc

            ) as result_order

        from filtered_projects p

    ),

    paginated_projects as materialized (

        select p.*

        from ordered_projects p

        order by p.result_order

        limit p_limit

        offset p_offset

    )

    select jsonb_build_object(

        'projects',

        coalesce(

            (

                select jsonb_agg(

                    jsonb_build_object(

                        'id', p.id,

                        'project_code', p.project_code,

                        'name', p.name,

                        'description', p.description,

                        'department', p.department,

                        'category', p.category,

                        'priority', p.priority,

                        'status', p.status,

                        'project_manager_id',
                            p.project_manager_id,

                        'project_manager_name',
                            manager.full_name,

                        'planned_start_date',
                            p.planned_start_date,

                        'planned_completion_date',
                            p.planned_completion_date,

                        'actual_start_date',
                            p.actual_start_date,

                        'actual_completion_date',
                            p.actual_completion_date,

                        'overall_progress',
                            private.calculate_project_progress(
                                p.id
                            ),

                        'schedule_health',
                            p.schedule_health,

                        'days_remaining',
                            private.calculate_days_remaining(
                                p.planned_completion_date
                            ),

                        'can_manage_project',
                            private.can_manage_project(p.id),

                        'created_at', p.created_at,

                        'updated_at', p.updated_at

                    )

                    order by p.result_order

                )

                from paginated_projects p

                join public.profiles manager

                    on manager.id = p.project_manager_id

            ),

            '[]'::jsonb

        ),

        'total_count',

            (select count(*) from filtered_projects),

        'limit', p_limit,

        'offset', p_offset,

        'has_more',

            (

                select count(*)

                from filtered_projects

            ) > p_offset::bigint + p_limit,

        'sort_by', p_sort_by,

        'sort_direction', p_sort_direction

    )

    into v_result;


    return v_result;

end;
$$;


ALTER FUNCTION "public"."list_projects"("p_search" "text", "p_status" "public"."project_status", "p_priority" "public"."priority_level", "p_schedule_health" "public"."schedule_health", "p_sort_by" "text", "p_sort_direction" "text", "p_limit" integer, "p_offset" integer) OWNER TO "postgres";


COMMENT ON FUNCTION "public"."list_projects"("p_search" "text", "p_status" "public"."project_status", "p_priority" "public"."priority_level", "p_schedule_health" "public"."schedule_health", "p_sort_by" "text", "p_sort_direction" "text", "p_limit" integer, "p_offset" integer) IS 'Authorized project listing with literal text search, validated filters, deterministic sorting and bounded pagination.';



CREATE OR REPLACE FUNCTION "public"."move_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_new_parent_id" "uuid", "p_new_position" integer, "p_expected_updated_at" timestamp with time zone, "p_expected_source_order" "uuid"[], "p_expected_destination_order" "uuid"[], "p_reason" "text" DEFAULT NULL::"text") RETURNS "public"."activities"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_existing public.activities%rowtype;
    v_result public.activities%rowtype;

    v_old_parent_id uuid;

    v_source_order uuid[];
    v_destination_order uuid[];

    v_new_source_order uuid[];
    v_new_destination_order uuid[];

    v_destination_count integer;

    v_same_parent boolean;
    v_cycle_detected boolean;

    v_source_becomes_leaf boolean := false;
    v_destination_becomes_parent boolean := false;

    v_old_parent_progress numeric;

    v_previous_reason text;

begin

    -- =============================================
    -- 1. Authorization and project mutation lock
    -- =============================================

    v_user_id :=
        private.begin_project_mutation(p_project_id);

    perform private.require_editable_activity_structure(
        p_project_id
    );

    perform private.require_active_activity(
        p_project_id,
        p_activity_id
    );

    select a.*
    into strict v_existing
    from public.activities a
    where a.id = p_activity_id
      and a.project_id = p_project_id
      and a.is_deleted = false
    for update;

    v_old_parent_id := v_existing.parent_id;

    v_same_parent :=
        v_old_parent_id
        is not distinct from p_new_parent_id;


    -- =============================================
    -- 2. Optimistic concurrency validation
    -- =============================================

    if p_expected_updated_at is null then

        raise exception
            'Expected activity update timestamp is required'
            using errcode = '22023';

    end if;

    if v_existing.updated_at
       is distinct from p_expected_updated_at then

        raise exception
            'Activity has been modified. Reload the project hierarchy'
            using errcode = '40001';

    end if;


    -- =============================================
    -- 3. Validate source and destination branches
    -- =============================================

    perform private.validate_activity_structure_branch(
        p_project_id,
        v_old_parent_id
    );

    perform private.validate_activity_structure_branch(
        p_project_id,
        p_new_parent_id
    );


    -- =============================================
    -- 4. Prevent self-parenting
    -- =============================================

    if p_new_parent_id = p_activity_id then

        raise exception
            'An activity cannot be its own parent'
            using errcode = '23514';

    end if;


    -- =============================================
    -- 5. Prevent recursive hierarchy cycles
    -- =============================================

    if not v_same_parent
       and p_new_parent_id is not null then

        with recursive descendants as (

            select a.id
            from public.activities a
            where a.project_id = p_project_id
              and a.parent_id = p_activity_id

            union

            select a.id
            from public.activities a
            join descendants d
              on a.parent_id = d.id
            where a.project_id = p_project_id

        )

        select exists (
            select 1
            from descendants
            where id = p_new_parent_id
        )
        into v_cycle_detected;

        if v_cycle_detected then

            raise exception
                'An activity cannot be moved beneath its own descendant'
                using errcode = '23514';

        end if;

    end if;


    -- =============================================
    -- 6. Retrieve current sibling ordering
    -- =============================================

    v_source_order :=
        private.get_activity_sibling_order(
            p_project_id,
            v_old_parent_id
        );

    v_destination_order :=
        private.get_activity_sibling_order(
            p_project_id,
            p_new_parent_id
        );


    -- =============================================
    -- 7. Validate sibling concurrency snapshots
    -- =============================================

    if p_expected_source_order is null
       or p_expected_destination_order is null then

        raise exception
            'Source and destination sibling snapshots are required'
            using errcode = '22023';

    end if;

    if v_source_order
           is distinct from p_expected_source_order

       or v_destination_order
           is distinct from p_expected_destination_order

    then

        raise exception
            'Activity hierarchy has changed. Reload the latest sibling ordering'
            using errcode = '40001';

    end if;


    -- =============================================
    -- 8. Calculate final sibling ordering
    -- =============================================

    v_new_source_order :=
        array_remove(
            v_source_order,
            p_activity_id
        );

    if v_same_parent then

        v_new_destination_order :=
            v_new_source_order;

    else

        v_new_destination_order :=
            v_destination_order;

    end if;

    v_destination_count :=
        cardinality(v_new_destination_order);

    if p_new_position is null
       or p_new_position < 0
       or p_new_position > v_destination_count then

        raise exception
            'Destination position must be between 0 and %',
            v_destination_count
            using errcode = '22023';

    end if;

    v_new_destination_order :=

        coalesce(
            v_new_destination_order[
                1:p_new_position
            ],
            array[]::uuid[]
        )

        || array[p_activity_id]

        || coalesce(
            v_new_destination_order[
                (p_new_position + 1):v_destination_count
            ],
            array[]::uuid[]
        );


    -- =============================================
    -- 9. Skip unnecessary structural updates
    -- =============================================

    if v_same_parent

       and v_new_destination_order
           is not distinct from v_source_order

       and not exists (

           select 1

           from unnest(v_source_order)
               with ordinality as x(activity_id, position)

           join public.activities a
               on a.id = x.activity_id

           where a.sort_order
               is distinct from (x.position - 1)::integer

       )

    then

        return v_existing;

    end if;


    -- =============================================
    -- 10. Detect structural progress transitions
    -- =============================================

    if not v_same_parent then

        -- Source parent loses its final child.

        if v_old_parent_id is not null then

            select not exists (

                select 1
                from public.activities a
                where a.project_id = p_project_id
                  and a.parent_id = v_old_parent_id
                  and a.id <> p_activity_id
                  and a.is_deleted = false

            )
            into v_source_becomes_leaf;

            if v_source_becomes_leaf then

                v_old_parent_progress :=
                    private.calculate_activity_progress(
                        p_project_id,
                        v_old_parent_id
                    );

            end if;

        end if;


        -- Destination receives its first child.

        if p_new_parent_id is not null then

            select not exists (

                select 1
                from public.activities a
                where a.project_id = p_project_id
                  and a.parent_id = p_new_parent_id
                  and a.is_deleted = false

            )
            into v_destination_becomes_parent;

        end if;

    end if;


    -- =============================================
    -- 11. Prepare Audit History context
    -- =============================================

    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(

        coalesce(
            nullif(btrim(p_reason), ''),

            case
                when v_same_parent
                    then 'Activity reordered'
                else 'Activity moved'
            end
        )

    );


    -- =============================================
    -- 12. Move activity to destination
    -- =============================================

    if not v_same_parent then

        update public.activities

        set
            parent_id = p_new_parent_id,
            sort_order = p_new_position,
            updated_by = v_user_id

        where id = p_activity_id
          and project_id = p_project_id
          and is_deleted = false;


        -- Normalize source sibling group.

        perform private.apply_activity_sibling_order(
            p_project_id,
            v_old_parent_id,
            v_new_source_order,
            v_user_id
        );

    end if;


    -- =============================================
    -- 13. Normalize destination sibling group
    -- =============================================

    perform private.apply_activity_sibling_order(
        p_project_id,
        p_new_parent_id,
        v_new_destination_order,
        v_user_id
    );


    -- =============================================
    -- 14. Parent-to-leaf progress retention
    -- =============================================

    if v_source_becomes_leaf then

        update public.activities

        set
            progress = private.validate_progress(
                v_old_parent_progress
            ),
            updated_by = v_user_id

        where id = v_old_parent_id
          and project_id = p_project_id
          and is_deleted = false
          and progress is distinct from
              v_old_parent_progress;

    end if;


    -- =============================================
    -- 15. Leaf-to-parent progress reset
    -- =============================================

    if v_destination_becomes_parent then

        update public.activities

        set
            progress = 0,
            updated_by = v_user_id

        where id = p_new_parent_id
          and project_id = p_project_id
          and is_deleted = false
          and progress <> 0;

    end if;


    -- =============================================
    -- 16. Restore previous audit context
    -- =============================================

    perform private.rollup_activity_completion(p_project_id);

    perform private.set_audit_reason(
        v_previous_reason
    );


    -- =============================================
    -- 17. Return latest activity record
    -- =============================================

    select a.*
    into strict v_result
    from public.activities a
    where a.id = p_activity_id
      and a.project_id = p_project_id
      and a.is_deleted = false;

    return v_result;

end;
$$;


ALTER FUNCTION "public"."move_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_new_parent_id" "uuid", "p_new_position" integer, "p_expected_updated_at" timestamp with time zone, "p_expected_source_order" "uuid"[], "p_expected_destination_order" "uuid"[], "p_reason" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."move_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_new_parent_id" "uuid", "p_new_position" integer, "p_expected_updated_at" timestamp with time zone, "p_expected_source_order" "uuid"[], "p_expected_destination_order" "uuid"[], "p_reason" "text") IS 'Atomic activity moving and reordering with recursive hierarchy protection, cycle prevention, optimistic concurrency, immutable planned dates, structural progress transitions and automatic Audit History.';



CREATE OR REPLACE FUNCTION "public"."prepare_attachment_upload"("p_project_id" "uuid", "p_activity_id" "uuid", "p_file_name" "text", "p_mime_type" "text", "p_file_size_bytes" bigint, "p_description" "text" DEFAULT NULL::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_actor uuid;

    v_id uuid := gen_random_uuid();

    v_path text;

    v_expiry timestamptz :=
        clock_timestamp() + interval '30 minutes';

begin

    v_actor := private.begin_project_mutation(
        p_project_id
    );


    perform private.validate_attachment_target(
        p_project_id,
        p_activity_id
    );


    perform private.validate_attachment_upload_input(
        p_file_name,
        p_mime_type,
        p_file_size_bytes
    );


    if length(p_description) > 5000 then

        raise exception using
            errcode = '22023',
            message = 'Attachment description too long';

    end if;


    -- Limit outstanding reservations per user.

    perform pg_advisory_xact_lock(
        hashtextextended(
            'attachment-upload:' || v_actor::text,
            0
        )
    );


    if (

        select count(*)

        from private.attachment_upload_reservations r

        where r.requested_by = v_actor

          and r.finalized_at is null

          and r.cancelled_at is null

          and r.expires_at > clock_timestamp()

    ) >= 20 then

        raise exception using
            errcode = '22023',
            message = 'Too many pending attachment uploads';

    end if;


    v_path := case

        when p_activity_id is null then

            p_project_id::text
                || '/general/'
                || v_id::text

        else

            p_project_id::text
                || '/activities/'
                || p_activity_id::text
                || '/'
                || v_id::text

    end;


    insert into private.attachment_upload_reservations (

        id,
        project_id,
        activity_id,
        requested_by,
        original_file_name,
        mime_type,
        file_size_bytes,
        description,
        storage_path,
        expires_at

    )
    values (

        v_id,
        p_project_id,
        p_activity_id,
        v_actor,
        btrim(p_file_name),
        p_mime_type,
        p_file_size_bytes,
        nullif(btrim(p_description), ''),
        v_path,
        v_expiry

    );


    return jsonb_build_object(

        'upload_id', v_id,

        'storage_bucket', 'project-attachments',

        'storage_path', v_path,

        'expires_at', v_expiry,

        'mime_type', p_mime_type,

        'file_size_bytes', p_file_size_bytes,

        'upsert', false

    );

end;
$$;


ALTER FUNCTION "public"."prepare_attachment_upload"("p_project_id" "uuid", "p_activity_id" "uuid", "p_file_name" "text", "p_mime_type" "text", "p_file_size_bytes" bigint, "p_description" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."prepare_custom_field_creation"("p_project_id" "uuid", "p_field_scope" "public"."custom_field_scope") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_user_id uuid;
    v_targets jsonb;
    v_reserved_keys jsonb;
begin

    v_user_id :=
        private.require_project_manager(
            p_project_id
        );


    perform private.require_active_project(
        p_project_id
    );


    if p_field_scope is null then

        raise exception
            'Custom field scope is required'
            using errcode = '22023';

    end if;


    with targets as (

        select
            null::uuid as activity_id,
            p.name as target_name,
            p.name as hierarchy_path,
            0 as target_order

        from public.projects p

        where p.id = p_project_id
          and p.is_deleted = false
          and p_field_scope in ('project', 'both')


        union all


        select
            a.id,
            a.name,
            private.get_activity_hierarchy_path(a.id),
            1

        from public.activities a

        where a.project_id = p_project_id
          and a.is_deleted = false
          and p_field_scope in ('activity', 'both')

    )

    select coalesce(

        jsonb_agg(

            jsonb_build_object(
                'activity_id', t.activity_id,
                'target_name', t.target_name,
                'hierarchy_path', t.hierarchy_path,
                'target_type',
                    case
                        when t.activity_id is null
                            then 'project'
                        else 'activity'
                    end
            )

            order by
                t.target_order,
                t.hierarchy_path,
                t.activity_id

        ),

        '[]'::jsonb

    )

    into v_targets
    from targets t;


    select coalesce(

        jsonb_agg(
            d.field_key
            order by d.field_key
        ),

        '[]'::jsonb

    )

    into v_reserved_keys

    from public.custom_field_definitions d

    where d.project_id = p_project_id;


    return jsonb_build_object(

        'project_id', p_project_id,

        'field_scope', p_field_scope,

        'targets', v_targets,

        'target_count',
            jsonb_array_length(v_targets),

        'reserved_field_keys',
            v_reserved_keys,

        'can_create_field', true,

        'snapshot_token',

            private.get_custom_field_creation_snapshot(
                p_project_id
            )

    );

end;
$$;


ALTER FUNCTION "public"."prepare_custom_field_creation"("p_project_id" "uuid", "p_field_scope" "public"."custom_field_scope") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."prepare_custom_field_creation"("p_project_id" "uuid", "p_field_scope" "public"."custom_field_scope") IS 'Returns PM-authorized field creation targets, reserved keys and a concurrency token.';



CREATE OR REPLACE FUNCTION "public"."prepare_pending_activity_attachment"("p_project_id" "uuid", "p_pending_activity_id" "uuid", "p_file_name" "text", "p_mime_type" "text", "p_file_size_bytes" bigint, "p_description" "text" DEFAULT NULL::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_actor uuid;

    v_id uuid := gen_random_uuid();

    v_path text;

    v_expiry timestamptz :=
        clock_timestamp() + interval '30 minutes';

begin

    v_actor := private.begin_project_mutation(
        p_project_id
    );


    if p_pending_activity_id is null or exists (select 1 from public.activities where id = p_pending_activity_id) then
        raise exception 'Invalid pending activity identifier' using errcode = '22023';
    end if;
    perform private.validate_activity_creation_context(p_project_id, null);


    perform private.validate_attachment_upload_input(
        p_file_name,
        p_mime_type,
        p_file_size_bytes
    );


    if length(p_description) > 5000 then

        raise exception using
            errcode = '22023',
            message = 'Attachment description too long';

    end if;


    -- Limit outstanding reservations per user.

    perform pg_advisory_xact_lock(
        hashtextextended(
            'attachment-upload:' || v_actor::text,
            0
        )
    );


    if (

        select count(*)

        from private.attachment_upload_reservations r

        where r.requested_by = v_actor

          and r.finalized_at is null

          and r.cancelled_at is null

          and r.expires_at > clock_timestamp()

    ) >= 20 then

        raise exception using
            errcode = '22023',
            message = 'Too many pending attachment uploads';

    end if;


    v_path := case

        when p_pending_activity_id is null then

            p_project_id::text
                || '/general/'
                || v_id::text

        else

            p_project_id::text
                || '/activities/'
                || p_pending_activity_id::text
                || '/'
                || v_id::text

    end;


    insert into private.attachment_upload_reservations (

        id,
        project_id,
        pending_activity_id,
        requested_by,
        original_file_name,
        mime_type,
        file_size_bytes,
        description,
        storage_path,
        expires_at

    )
    values (

        v_id,
        p_project_id,
        p_pending_activity_id,
        v_actor,
        btrim(p_file_name),
        p_mime_type,
        p_file_size_bytes,
        nullif(btrim(p_description), ''),
        v_path,
        v_expiry

    );


    return jsonb_build_object(

        'upload_id', v_id,

        'storage_bucket', 'project-attachments',

        'storage_path', v_path,

        'expires_at', v_expiry,

        'mime_type', p_mime_type,

        'file_size_bytes', p_file_size_bytes,

        'upsert', false

    );

end;
$$;


ALTER FUNCTION "public"."prepare_pending_activity_attachment"("p_project_id" "uuid", "p_pending_activity_id" "uuid", "p_file_name" "text", "p_mime_type" "text", "p_file_size_bytes" bigint, "p_description" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."preview_completed_project_report"("p_project_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_project public.projects;

    v_report_data jsonb;

    v_can_manage boolean;

    v_snapshot_token text;

begin

    v_project :=
        private.require_report_project_access(
            p_project_id
        );

    if v_project.status <> 'completed' then

        raise exception
            using
                errcode = '22023',
                message =
                    'Report preview requires a completed project';

    end if;


    v_report_data :=
        private.build_complete_report_payload(
            p_project_id
        );


    perform private.validate_report_snapshot_payload(

        p_project_id,

        v_report_data

    );


    v_can_manage := coalesce(

        private.can_manage_project(p_project_id),

        false

    );


    if v_can_manage then

        v_snapshot_token :=
            private.calculate_report_content_hash(
                v_report_data
            );

    end if;


    return jsonb_build_object(

        'project_id', p_project_id,

        'is_preview', true,

        'is_persisted', false,

        'can_generate', v_can_manage,

        'previewed_at', statement_timestamp(),

        'snapshot_token', v_snapshot_token,

        'report_data', v_report_data

    );

end;
$$;


ALTER FUNCTION "public"."preview_completed_project_report"("p_project_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."preview_deletion"("p_project_id" "uuid", "p_activity_id" "uuid" DEFAULT NULL::"uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin

    perform private.begin_project_mutation(
        p_project_id
    );

    if p_activity_id is not null then

        perform private.require_editable_activity_structure(
            p_project_id
        );

        perform private.validate_activity_structure_branch(
            p_project_id,
            (
                private.require_active_activity(
                    p_project_id,
                    p_activity_id
                )
            ).parent_id
        );

    end if;

    return private.get_deletion_snapshot(
        p_project_id,
        p_activity_id
    );

end;
$$;


ALTER FUNCTION "public"."preview_deletion"("p_project_id" "uuid", "p_activity_id" "uuid") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."preview_deletion"("p_project_id" "uuid", "p_activity_id" "uuid") IS 'Authorized deletion preview with affected record counts and deterministic snapshot token.';



CREATE OR REPLACE FUNCTION "public"."remove_custom_field_value"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_user_id uuid;
    v_value public.custom_field_values%rowtype;
    v_has_value boolean;
    v_reason text;
    v_previous_reason text;
    v_current_token text;
    v_deleted_count integer;
begin

    -- Authorize PM and acquire project transaction lock.

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );


    -- Require an explicit removal reason.

    v_reason :=
        private.require_deletion_reason(
            p_reason
        );


    -- Validate the target and active definition.

    perform private.validate_custom_field_target(
        p_project_id,
        p_activity_id,
        p_definition_id
    );


    -- Lock the current value when present.

    select v.*
    into v_value
    from public.custom_field_values v
    where v.project_id = p_project_id
      and v.field_definition_id = p_definition_id
      and v.activity_id
          is not distinct from p_activity_id
    for update;

    v_has_value := found;


    -- Reject stale removal requests.

    v_current_token :=
        private.get_custom_field_value_snapshot(
            p_project_id,
            p_activity_id,
            p_definition_id
        );

    perform private.validate_custom_field_snapshot(
        v_current_token,
        p_expected_snapshot_token
    );


    -- Enforce removal eligibility.

    perform private.validate_custom_field_value_removal(
        p_project_id,
        p_activity_id,
        p_definition_id
    );


    -- Empty optional field: return without mutation or audit.

    if not v_has_value then

        return
            private.build_custom_field_value_removal_response(
                p_project_id,
                p_activity_id,
                p_definition_id,
                false,
                null
            );

    end if;


    -- Preserve the previous transaction audit context.

    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(
        v_reason
    );


    -- Remove only the saved value.
    -- Existing triggers enforce protection and write Audit History.
    -- The field definition and attachment remain unchanged.

    delete from public.custom_field_values
    where id = v_value.id
      and project_id = p_project_id
      and field_definition_id = p_definition_id
      and activity_id
          is not distinct from p_activity_id;

    get diagnostics v_deleted_count = row_count;

    if v_deleted_count <> 1 then
        raise exception
            'Custom field value removal did not affect exactly one record'
            using errcode = '40001';
    end if;


    -- Restore transaction audit context.

    perform private.set_audit_reason(
        v_previous_reason
    );


    -- Return the empty field and refreshed snapshots.

    return
        private.build_custom_field_value_removal_response(
            p_project_id,
            p_activity_id,
            p_definition_id,
            true,
            v_value.id
        );

end;
$$;


ALTER FUNCTION "public"."remove_custom_field_value"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."remove_project_member"("p_project_id" "uuid", "p_member_user_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_project public.projects%rowtype;
    v_existing public.project_members%rowtype;
    v_result public.project_members%rowtype;

    v_owned_activity_count bigint;

    v_reason text;
    v_previous_reason text;

begin

    -- Authorization and project mutation lock.

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );

    v_project :=
        private.require_active_project(
            p_project_id
        );


    -- Validate mandatory removal reason.

    v_reason :=
        private.require_deletion_reason(
            p_reason
        );


    -- Validate concurrency snapshot.

    perform private.validate_project_team_snapshot(
        p_project_id,
        p_expected_snapshot_token
    );


    -- Protect project owner and current user.

    if p_member_user_id is null then

        raise exception
            'Member user identifier is required'
            using errcode = '22023';

    end if;

    if p_member_user_id =
       v_project.project_manager_id then

        raise exception
            'The project owner cannot be removed'
            using errcode = '22023';

    end if;

    if p_member_user_id = v_user_id then

        raise exception
            'You cannot remove your own project membership'
            using errcode = '22023';

    end if;


    -- Retrieve active membership.

    select m.*
    into v_existing

    from public.project_members m

    where m.project_id = p_project_id
      and m.user_id = p_member_user_id
      and m.is_active = true

    for update;

    if not found then

        raise exception
            'Active project membership not found'
            using errcode = '22023';

    end if;


    -- Prevent orphaned activity ownership.

    select count(*)
    into v_owned_activity_count

    from public.activities a

    where a.project_id = p_project_id
      and a.owner_id = p_member_user_id
      and a.is_deleted = false;

    if v_owned_activity_count > 0 then

        raise exception
            'Member owns % non-deleted activities. Reassign or clear activity ownership before removing the member',
            v_owned_activity_count

            using errcode = '22023';

    end if;


    -- Prepare Audit History context.

    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(
        v_reason
    );


    -- Deactivate membership.

    update public.project_members

    set
        is_active = false,
        removed_at = clock_timestamp(),
        removed_by = v_user_id

    where id = v_existing.id

    returning *
    into v_result;


    -- Restore Audit History context.

    perform private.set_audit_reason(
        v_previous_reason
    );


    -- Return removal information.

    return jsonb_build_object(

        'project_id', p_project_id,
        'membership_id', v_result.id,
        'user_id', v_result.user_id,
        'is_active', v_result.is_active,
        'removed_at', v_result.removed_at,
        'removed_by', v_result.removed_by,
        'removal_reason', v_reason,

        'snapshot_token',
            private.get_project_team_snapshot(
                p_project_id
            )

    );

end;
$$;


ALTER FUNCTION "public"."remove_project_member"("p_project_id" "uuid", "p_member_user_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."remove_project_member"("p_project_id" "uuid", "p_member_user_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") IS 'Atomic project membership deactivation with mandatory reason, activity ownership protection, optimistic concurrency and Audit History.';



CREATE OR REPLACE FUNCTION "public"."update_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text" DEFAULT NULL::"text") RETURNS "public"."activities"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_existing public.activities%rowtype;
    v_updated public.activities%rowtype;

    v_previous_reason text;

begin

    -- =============================================
    -- 1. Authentication and project locking
    -- =============================================

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );

    -- =============================================
    -- 2. Retrieve and lock the active activity
    -- =============================================

    perform private.require_active_activity(
        p_project_id,
        p_activity_id
    );

    select a.*
    into strict v_existing

    from public.activities a

    where a.id = p_activity_id
      and a.project_id = p_project_id
      and a.is_deleted = false

    for update;

    -- =============================================
    -- 3. Optimistic concurrency validation
    -- =============================================

    if p_expected_updated_at is null then

        raise exception
            'Expected activity update timestamp is required'
            using errcode = '22023';

    end if;

    if v_existing.updated_at
       is distinct from p_expected_updated_at
    then

        raise exception
            'Activity has been modified. Reload the latest record before saving'
            using errcode = '40001';

    end if;

    -- =============================================
    -- 4. Validate editable fields
    -- =============================================

    perform private.validate_activity_update_fields(
        p_changes
    );

    -- Preserve all unspecified fields.

    v_updated := v_existing;

    -- =============================================
    -- 5. Apply submitted changes
    -- =============================================

    if p_changes ? 'name' then

        v_updated.name :=
            private.require_record_name(
                p_changes ->> 'name'
            );

    end if;

    if p_changes ? 'description' then

        v_updated.description :=
            p_changes ->> 'description';

    end if;

    if p_changes ? 'owner_id' then

        v_updated.owner_id :=
            (p_changes ->> 'owner_id')::uuid;

    end if;

    if p_changes ? 'responsible' then
        v_updated.responsible := private.normalize_responsible(p_changes -> 'responsible');
    end if;

    if p_changes ? 'department' then

        v_updated.department :=
            p_changes ->> 'department';

    end if;

    if p_changes ? 'priority' then

        v_updated.priority :=
            (p_changes ->> 'priority')
                ::public.priority_level;

    end if;

    if p_changes ? 'status' then

        v_updated.status :=
            (p_changes ->> 'status')
                ::public.activity_status;

    end if;

    if p_changes ? 'progress' then

        v_updated.progress :=
            private.validate_progress(
                (p_changes ->> 'progress')::numeric
            );

    end if;

    if p_changes ? 'actual_completion_date' then

        v_updated.actual_completion_date :=
            private.parse_input_date(
                p_changes ->> 'actual_completion_date',
                'Activity actual completion date'
            );

    end if;

    if p_changes ? 'remarks' then

        v_updated.remarks :=
            p_changes ->> 'remarks';

    end if;

    -- =============================================
    -- 6. Validate resulting activity state
    -- =============================================

    v_updated :=
        private.validate_activity_update_state(
            v_existing,
            v_updated,
            p_changes
        );

    -- =============================================
    -- 7. Skip unnecessary database updates
    -- =============================================

    if coalesce(

        cardinality(
            private.get_changed_fields(
                to_jsonb(v_existing),
                to_jsonb(v_updated)
            )
        ),

        0

    ) = 0 then

        return v_existing;

    end if;

    -- =============================================
    -- 8. Prepare Audit History context
    -- =============================================

    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(

        coalesce(
            nullif(btrim(p_reason), ''),
            'Activity information updated'
        )

    );

    -- =============================================
    -- 9. Update only authorized fields
    -- =============================================

    update public.activities

    set

        name = v_updated.name,

        description = v_updated.description,

        owner_id = v_updated.owner_id,
        responsible = v_updated.responsible,

        department = v_updated.department,

        priority = v_updated.priority,

        status = v_updated.status,

        progress = v_updated.progress,

        actual_completion_date =
            v_updated.actual_completion_date,

        remarks = v_updated.remarks,

        updated_by = v_user_id

    where id = p_activity_id
      and project_id = p_project_id
      and is_deleted = false

    returning *
    into strict v_updated;

    -- Existing database triggers maintain updated_at
    -- and automatically generate Audit History.

    -- =============================================
    -- 10. Restore audit context
    -- =============================================

    perform private.rollup_activity_completion(p_project_id);

    perform private.set_audit_reason(
        v_previous_reason
    );

    -- Return the latest complete activity record.

    select * into strict v_updated from public.activities where id=p_activity_id;
    return v_updated;

end;
$$;


ALTER FUNCTION "public"."update_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."update_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") IS 'Authorized atomic activity editing with immutable planned dates, recursive hierarchy validation, optimistic concurrency and automatic Audit History.';



CREATE OR REPLACE FUNCTION "public"."update_attachment_description"("p_project_id" "uuid", "p_attachment_id" "uuid", "p_description" "text", "p_snapshot_token" "text", "p_reason" "text" DEFAULT NULL::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_attachment public.attachments;

    v_previous_reason text;

    v_description text :=
        nullif(btrim(p_description), '');

begin

    perform private.begin_project_mutation(
        p_project_id
    );


    select a.*

    into v_attachment

    from public.attachments a

    where a.id = p_attachment_id

      and a.project_id = p_project_id

      and not a.is_deleted

    for update;


    if not found then

        raise exception using
            errcode = '22023',
            message = 'Attachment unavailable';

    end if;


    perform private.validate_attachment_target(

        p_project_id,

        v_attachment.activity_id

    );


    perform private.validate_custom_field_snapshot(

        private.build_attachment_response(
            v_attachment
        ) ->> 'snapshot_token',

        p_snapshot_token

    );


    if length(v_description) > 5000 then

        raise exception using
            errcode = '22023',
            message = 'Attachment description too long';

    end if;


    if v_description is not distinct from
        v_attachment.description
    then

        return private.build_attachment_response(
            v_attachment
        ) || jsonb_build_object(
            'changed', false
        );

    end if;


    v_previous_reason := private.get_audit_reason();


    perform private.set_audit_reason(

        coalesce(
            nullif(btrim(p_reason), ''),
            'Attachment description updated'
        )

    );


    update public.attachments

    set description = v_description

    where id = p_attachment_id

    returning * into v_attachment;


    perform private.set_audit_reason(
        v_previous_reason
    );


    return private.build_attachment_response(
        v_attachment
    ) || jsonb_build_object(
        'changed', true
    );

end;
$$;


ALTER FUNCTION "public"."update_attachment_description"("p_project_id" "uuid", "p_attachment_id" "uuid", "p_description" "text", "p_snapshot_token" "text", "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."update_custom_field_definition"("p_project_id" "uuid", "p_definition_id" "uuid", "p_changes" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text" DEFAULT NULL::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
    v_user_id uuid;

    v_existing public.custom_field_definitions%rowtype;
    v_updated public.custom_field_definitions%rowtype;

    v_current_token text;
    v_previous_reason text;
    v_reason text;

    v_changed boolean := false;
begin

    -- Authorize and serialize project mutations.

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );


    perform private.require_custom_field_definition(
        p_project_id,
        p_definition_id,
        true
    );


    select d.*

    into strict v_existing

    from public.custom_field_definitions d

    where d.project_id = p_project_id
      and d.id = p_definition_id

    for update;


    -- Optimistic concurrency protection.

    v_current_token :=
        private.get_custom_field_definition_snapshot(
            p_project_id,
            p_definition_id
        );


    perform private.validate_custom_field_snapshot(
        v_current_token,
        p_expected_snapshot_token
    );


    perform private.validate_custom_field_definition_update_fields(
        p_changes
    );


    -- Preserve properties not included in the request.

    v_updated := v_existing;


    if p_changes ? 'field_label' then

        v_updated.field_label :=
            private.require_record_name(
                p_changes ->> 'field_label'
            );

    end if;


    if p_changes ? 'description' then

        v_updated.description :=
            p_changes ->> 'description';

    end if;


    begin

        if p_changes ? 'field_type' then

            v_updated.field_type :=
                (p_changes ->> 'field_type')
                    ::public.custom_field_type;

        end if;


        if p_changes ? 'field_scope' then

            v_updated.field_scope :=
                (p_changes ->> 'field_scope')
                    ::public.custom_field_scope;

        end if;

    exception

        when invalid_text_representation then

            raise exception
                'Unsupported custom field type or scope'
                using errcode = '22023';

    end;


    if p_changes ? 'is_required' then

        v_updated.is_required :=
            (p_changes ->> 'is_required')::boolean;

    end if;


    if p_changes ? 'options' then

        v_updated.options :=
            p_changes -> 'options';

    end if;


    if p_changes ? 'sort_order' then

        v_updated.sort_order :=
            ((p_changes ->> 'sort_order')::numeric)
                ::integer;

    end if;


    -- Validate the proposed definition.

    perform private.validate_custom_field_definition_transition(
        v_existing,
        v_updated
    );


    -- Avoid unnecessary updates and audit entries.

    v_changed :=

        cardinality(

            private.get_changed_fields(
                to_jsonb(v_existing),
                to_jsonb(v_updated)
            )

        ) > 0;


    if not v_changed then

        return jsonb_build_object(

            'project_id', p_project_id,

            'definition_id', p_definition_id,

            'definition', to_jsonb(v_existing),

            'changed', false,

            'definition_snapshot_token',
                v_current_token,

            'creation_snapshot_token',

                private.get_custom_field_creation_snapshot(
                    p_project_id
                )

        );

    end if;


    -- Preserve transaction-local audit context.

    v_previous_reason :=
        private.get_audit_reason();


    v_reason := coalesce(

        nullif(btrim(p_reason), ''),

        'Custom field definition updated'

    );


    perform private.set_audit_reason(
        v_reason
    );


    -- Apply only explicitly permitted properties.

    update public.custom_field_definitions

    set

        field_label =
            v_updated.field_label,

        description =
            v_updated.description,

        field_type =
            v_updated.field_type,

        field_scope =
            v_updated.field_scope,

        is_required =
            v_updated.is_required,

        options =
            v_updated.options,

        sort_order =
            v_updated.sort_order,

        updated_by =
            v_user_id

    where project_id = p_project_id
      and id = p_definition_id

    returning *
    into v_updated;


    -- Validate the resulting required-field configuration.
    -- Any failure rolls back the definition update and audit.

    if v_updated.is_required then

        perform private.validate_required_custom_fields(
            p_project_id,
            p_definition_id
        );

    end if;


    perform private.set_audit_reason(
        v_previous_reason
    );


    return jsonb_build_object(

        'project_id', p_project_id,

        'definition_id', p_definition_id,

        'definition', to_jsonb(v_updated),

        'changed', true,

        'definition_snapshot_token',

            private.get_custom_field_definition_snapshot(
                p_project_id,
                p_definition_id
            ),

        'creation_snapshot_token',

            private.get_custom_field_creation_snapshot(
                p_project_id
            )

    );

end;
$$;


ALTER FUNCTION "public"."update_custom_field_definition"("p_project_id" "uuid", "p_definition_id" "uuid", "p_changes" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."update_custom_field_definition"("p_project_id" "uuid", "p_definition_id" "uuid", "p_changes" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text") IS 'Atomically updates authorized custom field definitions with optimistic concurrency, required-field validation and permanent Audit History.';



CREATE OR REPLACE FUNCTION "public"."update_deadline_notification_preference"("p_enabled" boolean) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

begin

    v_user_id := private.require_active_user();

    if p_enabled is null then

        raise exception
            using
                errcode = '22023',
                message = 'Popup preference is required';

    end if;


    insert into public.user_preferences (

        user_id,
        deadline_popups_enabled

    )

    values (

        v_user_id,
        p_enabled

    )

    on conflict (user_id)

    do update set

        deadline_popups_enabled =
            excluded.deadline_popups_enabled

    where public.user_preferences.deadline_popups_enabled
        is distinct from excluded.deadline_popups_enabled;


    return
        public.get_deadline_notification_preference();

end;
$$;


ALTER FUNCTION "public"."update_deadline_notification_preference"("p_enabled" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."update_my_preferences"("p_changes" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_preferences public.user_preferences;

    v_new public.user_preferences;

    v_key text;

    v_page_size numeric;

begin

    v_user_id := private.require_active_user();


    perform private.require_json_object(
        p_changes,
        'Preference changes'
    );


    -- Validate all supplied fields before writing.

    for v_key in

        select jsonb_object_keys(p_changes)

    loop

        case v_key

            when 'theme' then

                if jsonb_typeof(
                    p_changes -> v_key
                ) is distinct from 'string'

                or p_changes ->> v_key
                    not in ('light', 'dark', 'system')

                then

                    raise exception
                        using
                            errcode = '22023',
                            message = 'Invalid theme preference';

                end if;


            when 'project_view' then

                if jsonb_typeof(
                    p_changes -> v_key
                ) is distinct from 'string'

                or p_changes ->> v_key
                    not in ('grid', 'list')

                then

                    raise exception
                        using
                            errcode = '22023',
                            message = 'Invalid project view';

                end if;


            when 'sidebar_collapsed',
                 'deadline_popups_enabled',
                 'reduced_motion'

            then

                if jsonb_typeof(
                    p_changes -> v_key
                ) is distinct from 'boolean'

                then

                    raise exception
                        using
                            errcode = '22023',
                            message = format(
                                'Preference %s must be boolean',
                                v_key
                            );

                end if;


            when 'page_size' then

                if jsonb_typeof(
                    p_changes -> v_key
                ) is distinct from 'number'

                then

                    raise exception
                        using
                            errcode = '22023',
                            message = 'Page size must be numeric';

                end if;


                v_page_size :=
                    (p_changes ->> v_key)::numeric;


                if v_page_size not in (12, 24, 48) then

                    raise exception
                        using
                            errcode = '22023',
                            message =
                                'Page size must be 12, 24 or 48';

                end if;


            else

                raise exception
                    using
                        errcode = '22023',
                        message = format(
                            'Unsupported preference: %s',
                            v_key
                        );

        end case;

    end loop;


    -- Empty changes do not create a preference row.

    if p_changes = '{}'::jsonb then

        return public.get_my_preferences();

    end if;


    -- Initialize preferences only when required.

    insert into public.user_preferences (
        user_id
    )

    values (
        v_user_id
    )

    on conflict (user_id)
    do nothing;


    -- Serialize concurrent preference updates.

    select p.*

    into strict v_preferences

    from public.user_preferences p

    where p.user_id = v_user_id

    for update;


    -- Revalidate active account after acquiring the lock.

    perform private.require_active_user();


    -- Merge only validated keys.
    --
    -- jsonb_populate_record preserves existing values
    -- for fields not present in p_changes.

    v_new := jsonb_populate_record(
        v_preferences,
        p_changes
    );


    if v_new.theme
        is not distinct from v_preferences.theme

    and v_new.project_view
        is not distinct from v_preferences.project_view

    and v_new.sidebar_collapsed
        is not distinct from v_preferences.sidebar_collapsed

    and v_new.deadline_popups_enabled
        is not distinct from v_preferences.deadline_popups_enabled

    and v_new.reduced_motion
        is not distinct from v_preferences.reduced_motion

    and v_new.page_size
        is not distinct from v_preferences.page_size

    then

        return public.get_my_preferences();

    end if;


    update public.user_preferences

    set

        theme = v_new.theme,

        project_view = v_new.project_view,

        sidebar_collapsed = v_new.sidebar_collapsed,

        deadline_popups_enabled =
            v_new.deadline_popups_enabled,

        reduced_motion = v_new.reduced_motion,

        page_size = v_new.page_size

    where user_id = v_user_id;


    return public.get_my_preferences();

end;
$$;


ALTER FUNCTION "public"."update_my_preferences"("p_changes" "jsonb") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."update_my_preferences"("p_changes" "jsonb") IS 'Updates validated personal preferences for the authenticated user only.';



CREATE OR REPLACE FUNCTION "public"."update_my_profile"("p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_profile public.profiles;

    v_full_name text;

    v_phone text;

    v_key text;

begin

    v_user_id := private.require_active_user();


    perform private.require_json_object(
        p_changes,
        'Profile changes'
    );


    for v_key in

        select jsonb_object_keys(p_changes)

    loop

        if v_key not in ('full_name', 'phone') then

            raise exception
                using
                    errcode = '22023',
                    message = format(
                        'Profile field cannot be modified: %s',
                        v_key
                    );

        end if;

    end loop;


    select p.*

    into strict v_profile

    from public.profiles p

    where p.id = v_user_id

    for update;


    if not v_profile.is_active then

        raise exception
            using
                errcode = '42501',
                message = 'Application account is inactive';

    end if;


    if p_expected_updated_at is null then

        raise exception
            using
                errcode = '22023',
                message = 'Profile revision timestamp is required';

    end if;


    if v_profile.updated_at
        is distinct from p_expected_updated_at

    then

        raise exception
            using
                errcode = '40001',
                message =
                    'Profile changed. Refresh before updating.';

    end if;


    v_full_name := v_profile.full_name;

    v_phone := v_profile.phone;


    if p_changes ? 'full_name' then

        if jsonb_typeof(p_changes -> 'full_name')
            is distinct from 'string'

        then

            raise exception
                using
                    errcode = '22023',
                    message = 'Full name must be a string';

        end if;


        v_full_name :=
            private.require_record_name(
                p_changes ->> 'full_name'
            );

    end if;


    if p_changes ? 'phone' then

        if jsonb_typeof(p_changes -> 'phone')
            not in ('string', 'null')

        then

            raise exception
                using
                    errcode = '22023',
                    message = 'Phone must be a string or null';

        end if;


        v_phone := nullif(

            btrim(p_changes ->> 'phone'),

            ''

        );


        if length(v_phone) > 50 then

            raise exception
                using
                    errcode = '22023',
                    message = 'Phone exceeds 50 characters';

        end if;

    end if;


    -- Avoid unnecessary writes.

    if v_full_name is not distinct from v_profile.full_name

       and v_phone is not distinct from v_profile.phone

    then

        return private.get_current_user_profile_data();

    end if;


    update public.profiles

    set

        full_name = v_full_name,

        phone = v_phone

    where id = v_user_id;


    return private.get_current_user_profile_data();

end;
$$;


ALTER FUNCTION "public"."update_my_profile"("p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone) OWNER TO "postgres";


COMMENT ON FUNCTION "public"."update_my_profile"("p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone) IS 'Updates only the authenticated user full name and phone. Application role and administrative profile fields are protected.';



CREATE OR REPLACE FUNCTION "public"."update_project"("p_project_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text" DEFAULT NULL::"text") RETURNS "public"."projects"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_existing public.projects%rowtype;
    v_updated public.projects%rowtype;

    v_previous_reason text;

begin

    -- =============================================
    -- 1. Authorization and transaction locking
    -- =============================================

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );

    -- Lock the project row for the current transaction.

    select *
    into v_existing
    from public.projects
    where id = p_project_id
      and is_deleted = false
    for update;

    if not found then

        raise exception 'Active project not found'
            using errcode = 'P0002';

    end if;

    -- =============================================
    -- 2. Optimistic concurrency protection
    -- =============================================

    if p_expected_updated_at is null then

        raise exception
            'Expected project update timestamp is required'
            using errcode = '22023';

    end if;

    if v_existing.updated_at
       is distinct from p_expected_updated_at
    then

        raise exception
            'Project has been modified. Reload the latest project information before saving.'
            using errcode = '40001';

    end if;

    -- =============================================
    -- 3. Validate requested changes
    -- =============================================

    perform private.validate_project_update_fields(
        p_changes
    );

    -- Begin with the existing record.

    v_updated := v_existing;

    -- =============================================
    -- 4. Project code and name
    -- =============================================

    if p_changes ? 'project_code' then

        v_updated.project_code :=
            private.require_record_name(
                p_changes ->> 'project_code'
            );

    end if;

    if p_changes ? 'name' then

        v_updated.name :=
            private.require_record_name(
                p_changes ->> 'name'
            );

    end if;

    -- =============================================
    -- 5. General project information
    -- =============================================

    if p_changes ? 'description' then

        v_updated.description :=
            p_changes ->> 'description';

    end if;

    if p_changes ? 'objectives' then

        v_updated.objectives :=
            p_changes ->> 'objectives';

    end if;

    if p_changes ? 'scope' then

        v_updated.scope :=
            p_changes ->> 'scope';

    end if;

    if p_changes ? 'department' then

        v_updated.department :=
            p_changes ->> 'department';

    end if;

    if p_changes ? 'category' then

        v_updated.category :=
            p_changes ->> 'category';

    end if;

    if p_changes ? 'remarks' then

        v_updated.remarks :=
            p_changes ->> 'remarks';

    end if;

    -- =============================================
    -- 6. Project priority
    -- =============================================

    if p_changes ? 'priority' then

        v_updated.priority :=
            (p_changes ->> 'priority')
            ::public.priority_level;

        if v_updated.priority is null then

            raise exception
                'Project priority is required'
                using errcode = '22023';

        end if;

    end if;

    -- =============================================
    -- 7. Project status
    -- =============================================

    if p_changes ? 'status' then

        v_updated.status :=
            (p_changes ->> 'status')
            ::public.project_status;

    end if;

    perform private.validate_project_status_transition(
        v_existing.status,
        v_updated.status
    );

    -- =============================================
    -- 8. Actual dates
    -- =============================================

    if p_changes ? 'actual_start_date' then

        v_updated.actual_start_date :=
            private.parse_input_date(
                p_changes ->> 'actual_start_date',
                'Actual start date'
            );

    end if;

    if p_changes ? 'actual_completion_date' then

        v_updated.actual_completion_date :=
            private.parse_input_date(
                p_changes ->> 'actual_completion_date',
                'Actual completion date'
            );

    end if;

    perform private.validate_actual_dates(
        v_updated.actual_start_date,
        v_updated.actual_completion_date
    );

    if v_updated.status = 'completed'
       and v_updated.actual_completion_date is null
    then

        raise exception
            'Completed project requires an actual completion date'
            using errcode = '22023';

    end if;

    -- =============================================
    -- 9. Detect unchanged records
    -- =============================================

    if cardinality(
        private.get_changed_fields(
            to_jsonb(v_existing),
            to_jsonb(v_updated)
        )
    ) = 0
    then

        return v_existing;

    end if;

    -- =============================================
    -- 10. Prepare Audit History context
    -- =============================================

    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(
        coalesce(
            nullif(btrim(p_reason), ''),
            'Project information updated'
        )
    );

    -- =============================================
    -- 11. Save editable project fields only
    -- =============================================

    update public.projects
    set
        project_code = v_updated.project_code,
        name = v_updated.name,
        description = v_updated.description,
        objectives = v_updated.objectives,
        scope = v_updated.scope,
        department = v_updated.department,
        category = v_updated.category,
        priority = v_updated.priority,
        status = v_updated.status,
        actual_start_date = v_updated.actual_start_date,
        actual_completion_date =
            v_updated.actual_completion_date,
        remarks = v_updated.remarks,
        updated_by = v_user_id

    where id = p_project_id
      and is_deleted = false

    returning *
    into v_updated;

    if not found then

        raise exception 'Project update failed'
            using errcode = 'P0002';

    end if;

    -- Existing database triggers automatically:
    -- 1. Update the record timestamp.
    -- 2. Protect planned dates.
    -- 3. Protect the original creator.
    -- 4. Generate Audit History.

    -- Restore the previous transaction audit context.

    perform private.set_audit_reason(
        v_previous_reason
    );

    return v_updated;

end;
$$;


ALTER FUNCTION "public"."update_project"("p_project_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."update_project"("p_project_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") IS 'Authorized partial project update with immutable planned dates, optimistic concurrency protection and automatic Audit History.';



CREATE OR REPLACE FUNCTION "public"."update_project_closure_details"("p_project_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;
    v_project public.projects;

    v_current public.project_closure_details;
    v_next public.project_closure_details;

    v_reason text;
    v_previous_reason text;

begin

    v_user_id :=
        private.begin_project_mutation(p_project_id);

    v_project :=
        private.require_active_project(p_project_id);


    if v_project.status <> 'completed' then

        raise exception
            using
                errcode = '22023',
                message =
                    'Closure details can only be edited for completed projects';

    end if;


    v_reason :=
        private.require_deletion_reason(p_reason);


    perform private.validate_project_closure_input(
        p_changes
    );


    select c.*
    into strict v_current
    from public.project_closure_details c
    where c.project_id = p_project_id
    for update;


    if p_expected_updated_at is null

       or v_current.updated_at
          is distinct from p_expected_updated_at

    then

        raise exception
            using
                errcode = '40001',
                message =
                    'Closure details have changed. Refresh and try again.';

    end if;


    v_next := v_current;


    if p_changes ? 'executive_summary' then

        v_next.executive_summary :=
            nullif(
                btrim(p_changes ->> 'executive_summary'),
                ''
            );

    end if;


    if p_changes ? 'achievements' then

        v_next.achievements :=
            nullif(
                btrim(p_changes ->> 'achievements'),
                ''
            );

    end if;


    if p_changes ? 'challenges' then

        v_next.challenges :=
            nullif(
                btrim(p_changes ->> 'challenges'),
                ''
            );

    end if;


    if p_changes ? 'lessons_learned' then

        v_next.lessons_learned :=
            nullif(
                btrim(p_changes ->> 'lessons_learned'),
                ''
            );

    end if;


    if p_changes ? 'recommendations' then

        v_next.recommendations :=
            nullif(
                btrim(p_changes ->> 'recommendations'),
                ''
            );

    end if;


    if p_changes ? 'final_remarks' then

        v_next.final_remarks :=
            nullif(
                btrim(p_changes ->> 'final_remarks'),
                ''
            );

    end if;


    if nullif(
        btrim(v_next.executive_summary),
        ''
    ) is null then

        raise exception
            using
                errcode = '22023',
                message = 'Executive summary is required';

    end if;


    -- Avoid unnecessary updates and audit entries.

    if to_jsonb(v_next) = to_jsonb(v_current) then

        return public.get_project_closure_details(
            p_project_id
        ) || jsonb_build_object('changed', false);

    end if;


    v_previous_reason :=
        private.get_audit_reason();

    perform private.set_audit_reason(v_reason);


    update public.project_closure_details
    set

        executive_summary = v_next.executive_summary,

        achievements = v_next.achievements,

        challenges = v_next.challenges,

        lessons_learned = v_next.lessons_learned,

        recommendations = v_next.recommendations,

        final_remarks = v_next.final_remarks,

        updated_by = v_user_id

    where project_id = p_project_id;


    perform private.set_audit_reason(
        v_previous_reason
    );


    return public.get_project_closure_details(
        p_project_id
    ) || jsonb_build_object('changed', true);

end;
$$;


ALTER FUNCTION "public"."update_project_closure_details"("p_project_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."update_project_reminder_settings"("p_project_id" "uuid", "p_is_enabled" boolean, "p_reminder_days" integer, "p_notify_due_soon" boolean, "p_notify_due_today" boolean, "p_notify_overdue" boolean, "p_expected_updated_at" timestamp with time zone, "p_reason" "text" DEFAULT NULL::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_settings public.project_reminder_settings;

    v_exists boolean;

    v_previous_reason text;
    v_reason text;

begin

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );

    -- Validate all submitted settings.

    if p_is_enabled is null

    or p_notify_due_soon is null

    or p_notify_due_today is null

    or p_notify_overdue is null

    or p_reminder_days is null

    or p_reminder_days not between 1 and 365

    then

        raise exception
            using
                errcode = '22023',
                message = 'Invalid project reminder settings';

    end if;


    select r.*
    into v_settings
    from public.project_reminder_settings r
    where r.project_id = p_project_id
    for update;

    v_exists := found;


    -- Optimistic concurrency validation.

    if v_settings.updated_at
        is distinct from p_expected_updated_at

    then

        raise exception
            using
                errcode = '40001',
                message =
                    'Reminder settings have changed. Refresh and try again.';

    end if;


    -- Identical settings require no mutation.

    if v_exists

    and v_settings.is_enabled
        is not distinct from p_is_enabled

    and v_settings.reminder_days
        is not distinct from p_reminder_days

    and v_settings.notify_due_soon
        is not distinct from p_notify_due_soon

    and v_settings.notify_due_today
        is not distinct from p_notify_due_today

    and v_settings.notify_overdue
        is not distinct from p_notify_overdue

    then

        return
            public.get_project_reminder_settings(
                p_project_id
            )
            || jsonb_build_object(
                'changed', false
            );

    end if;


    -- Audit context.

    v_previous_reason :=
        private.get_audit_reason();

    v_reason := coalesce(

        nullif(btrim(p_reason), ''),

        'Project reminder settings updated'

    );

    perform private.set_audit_reason(v_reason);


    -- Create or update settings.

    insert into public.project_reminder_settings (

        project_id,
        is_enabled,
        reminder_days,
        notify_due_soon,
        notify_due_today,
        notify_overdue,
        updated_by

    )

    values (

        p_project_id,
        p_is_enabled,
        p_reminder_days,
        p_notify_due_soon,
        p_notify_due_today,
        p_notify_overdue,
        v_user_id

    )

    on conflict (project_id)

    do update set

        is_enabled =
            excluded.is_enabled,

        reminder_days =
            excluded.reminder_days,

        notify_due_soon =
            excluded.notify_due_soon,

        notify_due_today =
            excluded.notify_due_today,

        notify_overdue =
            excluded.notify_overdue,

        updated_by =
            excluded.updated_by;


    perform private.set_audit_reason(
        v_previous_reason
    );


    return

        public.get_project_reminder_settings(
            p_project_id
        )

        || jsonb_build_object(
            'changed', true
        );

end;
$$;


ALTER FUNCTION "public"."update_project_reminder_settings"("p_project_id" "uuid", "p_is_enabled" boolean, "p_reminder_days" integer, "p_notify_due_soon" boolean, "p_notify_due_today" boolean, "p_notify_overdue" boolean, "p_expected_updated_at" timestamp with time zone, "p_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."upsert_custom_field_value"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_value" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text" DEFAULT NULL::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_user_id uuid;

    v_existing public.custom_field_values%rowtype;

    v_current_token text;

    v_has_existing boolean;

    v_previous_reason text;

    v_reason text;

begin

    -- Authorize PM and serialize project mutations.

    v_user_id :=
        private.begin_project_mutation(
            p_project_id
        );


    -- Validate target and active definition.

    perform private.validate_custom_field_target(
        p_project_id,
        p_activity_id,
        p_definition_id
    );


    perform private.require_custom_field_definition(
        p_project_id,
        p_definition_id,
        true
    );


    -- Retrieve and lock the existing value, if present.

    select v.*

    into v_existing

    from public.custom_field_values v

    where v.project_id = p_project_id

      and v.field_definition_id =
          p_definition_id

      and v.activity_id
          is not distinct from p_activity_id

    for update;


    v_has_existing := found;


    -- Validate optimistic concurrency.

    v_current_token :=
        private.get_custom_field_value_snapshot(
            p_project_id,
            p_activity_id,
            p_definition_id
        );


    perform private.validate_custom_field_snapshot(
        v_current_token,
        p_expected_snapshot_token
    );


    

    -- Normalize file values before validation,
    -- equality comparison and persistence.

    p_value :=
        private.normalize_custom_field_value(

            (
                private.require_custom_field_definition(
                    p_project_id,
                    p_definition_id,
                    true
                )
            ).field_type,

            p_value

        );


    -- Validate mutation eligibility and typed value.



    perform private.validate_custom_field_value_mutation(
        p_project_id,
        p_activity_id,
        p_definition_id,
        p_value
    );


    -- Avoid unnecessary writes and audit entries.

    if v_has_existing

       and v_existing.field_value
           is not distinct from p_value

    then

        return private.build_custom_field_value_mutation_response(
            p_project_id,
            p_activity_id,
            p_definition_id,
            false,
            false
        );

    end if;


    -- Preserve the previous audit context.

    v_previous_reason :=
        private.get_audit_reason();


    v_reason := coalesce(

        nullif(btrim(p_reason), ''),

        case

            when v_has_existing then
                'Custom field value updated'

            else
                'Custom field value created'

        end

    );


    perform private.set_audit_reason(
        v_reason
    );


    -- Update existing value or create a new value.

    if v_has_existing then

        update public.custom_field_values

        set

            field_value = p_value,

            updated_by = v_user_id

        where id = v_existing.id;


    else

        insert into public.custom_field_values (

            project_id,

            activity_id,

            field_definition_id,

            field_value,

            created_by,

            updated_by

        )

        values (

            p_project_id,

            p_activity_id,

            p_definition_id,

            p_value,

            v_user_id,

            v_user_id

        );

    end if;


    -- Existing triggers handle:
    -- 1. Planned date locking
    -- 2. Timestamp management
    -- 3. Automatic Audit History


    -- Restore previous audit context.

    perform private.set_audit_reason(
        v_previous_reason
    );


    -- Return saved value and refreshed tokens.

    return private.build_custom_field_value_mutation_response(
        p_project_id,
        p_activity_id,
        p_definition_id,
        not v_has_existing,
        true
    );

end;
$$;


ALTER FUNCTION "public"."upsert_custom_field_value"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_value" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text") OWNER TO "postgres";


COMMENT ON FUNCTION "public"."upsert_custom_field_value"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_value" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text") IS 'Atomically creates or updates authorized custom field values with optimistic concurrency, typed validation and permanent Audit History.';



CREATE OR REPLACE FUNCTION "public"."verify_project_report"("p_report_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare

    v_report public.project_reports;

    v_is_valid boolean;

begin

    v_report :=
        private.require_accessible_project_report(
            p_report_id
        );


    v_is_valid := coalesce(

        private.verify_project_report_integrity(
            v_report.id
        ),

        false

    );


    return jsonb_build_object(

        'report_id', v_report.id,

        'project_id', v_report.project_id,

        'report_reference',
            v_report.report_reference,

        'content_hash',
            v_report.content_hash,

        'algorithm', 'SHA-256',

        'integrity_valid', v_is_valid,

        'verified_at', statement_timestamp()

    );

end;
$$;


ALTER FUNCTION "public"."verify_project_report"("p_report_id" "uuid") OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "private"."attachment_upload_reservations" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "project_id" "uuid" NOT NULL,
    "activity_id" "uuid",
    "requested_by" "uuid" NOT NULL,
    "original_file_name" "text" NOT NULL,
    "mime_type" "text" NOT NULL,
    "file_size_bytes" bigint NOT NULL,
    "description" "text",
    "storage_path" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "clock_timestamp"() NOT NULL,
    "expires_at" timestamp with time zone NOT NULL,
    "finalized_at" timestamp with time zone,
    "cancelled_at" timestamp with time zone,
    "pending_activity_id" "uuid",
    CONSTRAINT "pending_activity_target_exclusive" CHECK ((("pending_activity_id" IS NULL) OR ("activity_id" IS NULL))),
    CONSTRAINT "upload_reservation_valid_expiry" CHECK (("expires_at" > "created_at")),
    CONSTRAINT "upload_reservation_valid_size" CHECK ((("file_size_bytes" >= 1) AND ("file_size_bytes" <= 26214400))),
    CONSTRAINT "upload_reservation_valid_state" CHECK ((("finalized_at" IS NULL) OR ("cancelled_at" IS NULL)))
);


ALTER TABLE "private"."attachment_upload_reservations" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "private"."custom_field_definition_revisions" (
    "project_id" "uuid" NOT NULL,
    "field_definition_id" "uuid" NOT NULL,
    "revision" bigint DEFAULT 0 NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "clock_timestamp"() NOT NULL,
    CONSTRAINT "cf_definition_revision_nonnegative" CHECK (("revision" >= 0))
);


ALTER TABLE "private"."custom_field_definition_revisions" OWNER TO "postgres";


COMMENT ON TABLE "private"."custom_field_definition_revisions" IS 'Aggregate mutation revisions for custom field definitions.';



CREATE TABLE IF NOT EXISTS "private"."custom_field_value_revisions" (
    "project_id" "uuid" NOT NULL,
    "activity_id" "uuid",
    "field_definition_id" "uuid" NOT NULL,
    "revision" bigint DEFAULT 0 NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "clock_timestamp"() NOT NULL,
    CONSTRAINT "cf_value_revision_nonnegative" CHECK (("revision" >= 0))
);


ALTER TABLE "private"."custom_field_value_revisions" OWNER TO "postgres";


COMMENT ON TABLE "private"."custom_field_value_revisions" IS 'Persistent target revisions surviving custom field value removal.';



CREATE SEQUENCE IF NOT EXISTS "private"."project_report_reference_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    MAXVALUE 999999999999
    CACHE 1;


ALTER SEQUENCE "private"."project_report_reference_seq" OWNER TO "postgres";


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


COMMENT ON TABLE "public"."planned_baselines" IS 'Immutable original planned dates. Access is controlled through authorized application operations.';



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



ALTER TABLE ONLY "private"."attachment_upload_reservations"
    ADD CONSTRAINT "attachment_upload_reservations_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "private"."attachment_upload_reservations"
    ADD CONSTRAINT "attachment_upload_reservations_storage_path_key" UNIQUE ("storage_path");



ALTER TABLE ONLY "private"."custom_field_definition_revisions"
    ADD CONSTRAINT "cf_definition_revision_pk" PRIMARY KEY ("project_id", "field_definition_id");



ALTER TABLE ONLY "private"."custom_field_value_revisions"
    ADD CONSTRAINT "cf_value_revision_unique_target" UNIQUE NULLS NOT DISTINCT ("project_id", "activity_id", "field_definition_id");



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



ALTER TABLE ONLY "public"."project_reports"
    ADD CONSTRAINT "project_reports_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."project_reports"
    ADD CONSTRAINT "project_reports_reference_unique" UNIQUE ("report_reference");



ALTER TABLE ONLY "public"."projects"
    ADD CONSTRAINT "projects_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."projects"
    ADD CONSTRAINT "projects_project_code_key" UNIQUE ("project_code");



ALTER TABLE ONLY "public"."user_preferences"
    ADD CONSTRAINT "user_preferences_pkey" PRIMARY KEY ("user_id");



CREATE INDEX "attachment_upload_reservations_cleanup_idx" ON "private"."attachment_upload_reservations" USING "btree" ("expires_at") WHERE ("finalized_at" IS NULL);



CREATE INDEX "attachment_upload_reservations_user_idx" ON "private"."attachment_upload_reservations" USING "btree" ("requested_by", "expires_at") WHERE (("finalized_at" IS NULL) AND ("cancelled_at" IS NULL));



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



CREATE INDEX "audit_logs_history_action_idx" ON "public"."audit_logs" USING "btree" ("project_id", "action_type", "performed_at" DESC, "id" DESC);



CREATE INDEX "audit_logs_history_actor_idx" ON "public"."audit_logs" USING "btree" ("project_id", "performed_by", "performed_at" DESC, "id" DESC);



CREATE INDEX "audit_logs_history_entity_idx" ON "public"."audit_logs" USING "btree" ("project_id", "entity_type", "entity_id", "performed_at" DESC, "id" DESC);



CREATE INDEX "audit_logs_history_time_idx" ON "public"."audit_logs" USING "btree" ("performed_at" DESC, "id" DESC);



CREATE INDEX "audit_logs_project_date_idx" ON "public"."audit_logs" USING "btree" ("project_id", "performed_at" DESC);



CREATE INDEX "audit_logs_project_report_history_idx" ON "public"."audit_logs" USING "btree" ("project_id", "performed_at" DESC, "id" DESC) WHERE (("entity_type" = 'report'::"public"."audit_entity_type") AND ("action_type" = 'report_generated'::"public"."audit_action_type"));



CREATE UNIQUE INDEX "audit_logs_report_generation_unique_idx" ON "public"."audit_logs" USING "btree" ("entity_id") WHERE (("entity_type" = 'report'::"public"."audit_entity_type") AND ("action_type" = 'report_generated'::"public"."audit_action_type"));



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



CREATE INDEX "project_reports_generator_idx" ON "public"."project_reports" USING "btree" ("generated_by", "generated_at" DESC);



CREATE INDEX "project_reports_project_history_idx" ON "public"."project_reports" USING "btree" ("project_id", "generated_at" DESC, "id" DESC);



CREATE INDEX "projects_active_deadline_idx" ON "public"."projects" USING "btree" ("planned_completion_date") WHERE (("is_deleted" = false) AND ("status" <> ALL (ARRAY['completed'::"public"."project_status", 'cancelled'::"public"."project_status"])));



CREATE INDEX "projects_active_department_idx" ON "public"."projects" USING "btree" ("department") WHERE ("is_deleted" = false);



CREATE INDEX "projects_active_status_idx" ON "public"."projects" USING "btree" ("status") WHERE ("is_deleted" = false);



CREATE INDEX "projects_active_updated_idx" ON "public"."projects" USING "btree" ("updated_at" DESC) WHERE ("is_deleted" = false);



CREATE INDEX "projects_deleted_at_idx" ON "public"."projects" USING "btree" ("deleted_at" DESC) WHERE ("is_deleted" = true);



CREATE INDEX "projects_manager_idx" ON "public"."projects" USING "btree" ("project_manager_id");



CREATE OR REPLACE TRIGGER "trg_protect_cf_definition_revision_truncate" BEFORE TRUNCATE ON "private"."custom_field_definition_revisions" FOR EACH STATEMENT EXECUTE FUNCTION "private"."protect_custom_field_revision_history"();



CREATE OR REPLACE TRIGGER "trg_protect_cf_definition_revisions" BEFORE DELETE OR UPDATE ON "private"."custom_field_definition_revisions" FOR EACH ROW EXECUTE FUNCTION "private"."protect_custom_field_revision_history"();



CREATE OR REPLACE TRIGGER "trg_protect_cf_value_revision_truncate" BEFORE TRUNCATE ON "private"."custom_field_value_revisions" FOR EACH STATEMENT EXECUTE FUNCTION "private"."protect_custom_field_revision_history"();



CREATE OR REPLACE TRIGGER "trg_protect_cf_value_revisions" BEFORE DELETE OR UPDATE ON "private"."custom_field_value_revisions" FOR EACH ROW EXECUTE FUNCTION "private"."protect_custom_field_revision_history"();



CREATE OR REPLACE TRIGGER "aa_normalize_custom_field_value" BEFORE INSERT OR UPDATE ON "public"."custom_field_values" FOR EACH ROW EXECUTE FUNCTION "private"."normalize_custom_field_value_record"();



COMMENT ON TRIGGER "aa_normalize_custom_field_value" ON "public"."custom_field_values" IS 'Normalizes file custom field values before subsequent database validation and persistence.';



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



CREATE OR REPLACE TRIGGER "trg_10_prepare_project_report" BEFORE INSERT ON "public"."project_reports" FOR EACH ROW EXECUTE FUNCTION "private"."prepare_project_report_insert"();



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



CREATE OR REPLACE TRIGGER "trg_10_protect_project_report" BEFORE DELETE OR UPDATE ON "public"."project_reports" FOR EACH ROW EXECUTE FUNCTION "private"."protect_project_report_snapshot"();



CREATE OR REPLACE TRIGGER "trg_10_protect_project_report_truncate" BEFORE TRUNCATE ON "public"."project_reports" FOR EACH STATEMENT EXECUTE FUNCTION "private"."protect_project_report_snapshot"();



CREATE OR REPLACE TRIGGER "trg_10_validate_baseline" BEFORE INSERT ON "public"."planned_baselines" FOR EACH ROW EXECUTE FUNCTION "private"."validate_baseline_insert"();



CREATE OR REPLACE TRIGGER "trg_20_audit_project_report_generation" AFTER INSERT ON "public"."project_reports" FOR EACH ROW EXECUTE FUNCTION "private"."audit_project_report_generation"();



CREATE OR REPLACE TRIGGER "trg_20_create_activity_baseline" AFTER INSERT ON "public"."activities" FOR EACH ROW EXECUTE FUNCTION "private"."create_activity_baseline"();



CREATE OR REPLACE TRIGGER "trg_20_create_project_baselines" AFTER INSERT ON "public"."projects" FOR EACH ROW EXECUTE FUNCTION "private"."create_project_baselines"();



CREATE OR REPLACE TRIGGER "trg_20_custom_field_mutation_revision" AFTER INSERT OR DELETE OR UPDATE ON "public"."custom_field_values" FOR EACH ROW EXECUTE FUNCTION "private"."record_custom_field_mutation_revision"();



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



CREATE CONSTRAINT TRIGGER "trg_completed_integrity_activity" AFTER INSERT OR DELETE OR UPDATE ON "public"."activities" DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION "private"."check_completed_project_integrity"();



CREATE CONSTRAINT TRIGGER "trg_completed_integrity_closure" AFTER INSERT OR DELETE OR UPDATE ON "public"."project_closure_details" DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION "private"."check_completed_project_integrity"();



CREATE CONSTRAINT TRIGGER "trg_completed_integrity_project" AFTER INSERT OR UPDATE ON "public"."projects" DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION "private"."check_completed_project_integrity"();



CREATE OR REPLACE TRIGGER "trg_protect_completed_activity_structure" BEFORE INSERT OR DELETE OR UPDATE ON "public"."activities" FOR EACH ROW EXECUTE FUNCTION "private"."protect_completed_activity_structure"();



CREATE OR REPLACE TRIGGER "trg_protect_completed_project_status" BEFORE UPDATE OF "status" ON "public"."projects" FOR EACH ROW EXECUTE FUNCTION "private"."protect_completed_project_status"();



CREATE OR REPLACE TRIGGER "trg_protect_project_closure_history" BEFORE DELETE OR UPDATE ON "public"."project_closure_details" FOR EACH ROW EXECUTE FUNCTION "private"."protect_project_closure_history"();



CREATE OR REPLACE TRIGGER "trg_protect_project_closure_truncate" BEFORE TRUNCATE ON "public"."project_closure_details" FOR EACH STATEMENT EXECUTE FUNCTION "private"."protect_project_closure_history"();



CREATE CONSTRAINT TRIGGER "trg_required_fields_activity" AFTER INSERT OR UPDATE ON "public"."activities" DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION "private"."check_required_custom_field_integrity"();



CREATE CONSTRAINT TRIGGER "trg_required_fields_attachment" AFTER INSERT OR DELETE OR UPDATE ON "public"."attachments" DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION "private"."check_required_custom_field_integrity"();



CREATE CONSTRAINT TRIGGER "trg_required_fields_definition" AFTER INSERT OR DELETE OR UPDATE ON "public"."custom_field_definitions" DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION "private"."check_required_custom_field_integrity"();



CREATE CONSTRAINT TRIGGER "trg_required_fields_project" AFTER INSERT OR UPDATE ON "public"."projects" DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION "private"."check_required_custom_field_integrity"();



CREATE CONSTRAINT TRIGGER "trg_required_fields_value" AFTER INSERT OR DELETE OR UPDATE ON "public"."custom_field_values" DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION "private"."check_required_custom_field_integrity"();



ALTER TABLE ONLY "private"."attachment_upload_reservations"
    ADD CONSTRAINT "attachment_upload_reservations_activity_id_fkey" FOREIGN KEY ("activity_id") REFERENCES "public"."activities"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "private"."attachment_upload_reservations"
    ADD CONSTRAINT "attachment_upload_reservations_project_id_fkey" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "private"."attachment_upload_reservations"
    ADD CONSTRAINT "attachment_upload_reservations_requested_by_fkey" FOREIGN KEY ("requested_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "private"."custom_field_definition_revisions"
    ADD CONSTRAINT "cf_definition_revision_definition_fk" FOREIGN KEY ("field_definition_id") REFERENCES "public"."custom_field_definitions"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "private"."custom_field_definition_revisions"
    ADD CONSTRAINT "cf_definition_revision_project_fk" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "private"."custom_field_value_revisions"
    ADD CONSTRAINT "cf_value_revision_activity_fk" FOREIGN KEY ("activity_id") REFERENCES "public"."activities"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "private"."custom_field_value_revisions"
    ADD CONSTRAINT "cf_value_revision_definition_fk" FOREIGN KEY ("field_definition_id") REFERENCES "public"."custom_field_definitions"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "private"."custom_field_value_revisions"
    ADD CONSTRAINT "cf_value_revision_project_fk" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE RESTRICT;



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



ALTER TABLE ONLY "public"."project_reports"
    ADD CONSTRAINT "project_reports_generator_fk" FOREIGN KEY ("generated_by") REFERENCES "public"."profiles"("id") ON DELETE RESTRICT;



ALTER TABLE ONLY "public"."project_reports"
    ADD CONSTRAINT "project_reports_project_fk" FOREIGN KEY ("project_id") REFERENCES "public"."projects"("id") ON DELETE RESTRICT;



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



ALTER TABLE "private"."attachment_upload_reservations" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "private"."custom_field_definition_revisions" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "private"."custom_field_value_revisions" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."activities" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "activities_select_authorized" ON "public"."activities" FOR SELECT TO "authenticated" USING (((NOT "is_deleted") AND "private"."rls_can_read_project"("project_id")));



ALTER TABLE "public"."activity_dependencies" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "activity_dependencies_select_authorized" ON "public"."activity_dependencies" FOR SELECT TO "authenticated" USING (("is_active" AND "private"."rls_can_read_activity_target"("project_id", "predecessor_id") AND "private"."rls_can_read_activity_target"("project_id", "successor_id")));



ALTER TABLE "public"."attachments" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "attachments_select_authorized" ON "public"."attachments" FOR SELECT TO "authenticated" USING (((NOT "is_deleted") AND "private"."rls_can_read_activity_target"("project_id", "activity_id")));



ALTER TABLE "public"."audit_logs" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."custom_field_definitions" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "custom_field_definitions_select_authorized" ON "public"."custom_field_definitions" FOR SELECT TO "authenticated" USING (("is_active" AND "private"."rls_can_read_project"("project_id")));



ALTER TABLE "public"."custom_field_values" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "custom_field_values_select_authorized" ON "public"."custom_field_values" FOR SELECT TO "authenticated" USING ("private"."rls_can_read_custom_field_value"("project_id", "activity_id", "field_definition_id"));



ALTER TABLE "public"."notification_dismissals" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "notification_dismissals_select_own" ON "public"."notification_dismissals" FOR SELECT TO "authenticated" USING ((("user_id" = ( SELECT "auth"."uid"() AS "uid")) AND "private"."rls_can_read_project"("project_id")));



ALTER TABLE "public"."planned_baselines" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "planned_baselines_select_authorized" ON "public"."planned_baselines" FOR SELECT TO "authenticated" USING ("private"."rls_can_read_activity_target"("project_id", "activity_id"));



ALTER TABLE "public"."profiles" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "profiles_select_own_active" ON "public"."profiles" FOR SELECT TO "authenticated" USING ((("id" = ( SELECT "auth"."uid"() AS "uid")) AND "is_active"));



ALTER TABLE "public"."project_closure_details" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "project_closure_details_select_authorized" ON "public"."project_closure_details" FOR SELECT TO "authenticated" USING ("private"."rls_can_read_completed_project"("project_id"));



ALTER TABLE "public"."project_members" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "project_members_select_authorized" ON "public"."project_members" FOR SELECT TO "authenticated" USING (("is_active" AND "private"."rls_can_read_project"("project_id")));



ALTER TABLE "public"."project_reminder_settings" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "project_reminder_settings_select_authorized" ON "public"."project_reminder_settings" FOR SELECT TO "authenticated" USING ("private"."rls_can_read_project"("project_id"));



ALTER TABLE "public"."project_reports" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "project_reports_select_authorized" ON "public"."project_reports" FOR SELECT TO "authenticated" USING ("private"."rls_can_read_completed_project"("project_id"));



COMMENT ON POLICY "project_reports_select_authorized" ON "public"."project_reports" IS 'Ordinary report visibility requires current access to the nondeleted completed project.';



ALTER TABLE "public"."projects" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "projects_select_authorized" ON "public"."projects" FOR SELECT TO "authenticated" USING (((NOT "is_deleted") AND "private"."rls_can_read_project"("id")));



COMMENT ON POLICY "projects_select_authorized" ON "public"."projects" IS 'Defense-in-depth project visibility. Direct application table access remains revoked.';



ALTER TABLE "public"."user_preferences" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "user_preferences_select_own" ON "public"."user_preferences" FOR SELECT TO "authenticated" USING ((("user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ( SELECT "private"."rls_has_active_profile"() AS "rls_has_active_profile")));



GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role";



REVOKE ALL ON FUNCTION "private"."application_today"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."apply_activity_sibling_order"("p_project_id" "uuid", "p_parent_id" "uuid", "p_ordered_ids" "uuid"[], "p_user_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."audit_activity_changes"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."audit_baseline_creation"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."audit_project_changes"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."audit_project_report_generation"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."audit_supporting_record"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."begin_project_mutation"("p_project_id" "uuid") FROM PUBLIC;



GRANT ALL ON TABLE "public"."attachments" TO "service_role";



REVOKE ALL ON FUNCTION "private"."build_attachment_response"("p_attachment" "public"."attachments") FROM PUBLIC;



GRANT ALL ON TABLE "public"."audit_logs" TO "service_role";



REVOKE ALL ON FUNCTION "private"."build_audit_entry_response"("p_entry" "public"."audit_logs", "p_include_details" boolean) FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."build_complete_report_payload"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."build_completed_project_report_data"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."build_custom_field_value_mutation_response"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_created" boolean, "p_changed" boolean) FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."build_custom_field_value_removal_response"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_removed" boolean, "p_removed_value_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."build_custom_field_value_response"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_can_manage" boolean) FROM PUBLIC;



GRANT ALL ON TABLE "public"."project_reports" TO "service_role";



REVOKE ALL ON FUNCTION "private"."build_project_report_response"("p_report" "public"."project_reports", "p_include_data" boolean) FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."build_report_completion_distribution"("p_report" "jsonb", "p_scope" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."build_report_graph_datasets"("p_report" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."build_report_stage_date_graph"("p_report" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."build_report_summary"("p_report" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."build_report_variance_graph"("p_report" "jsonb", "p_scope" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."calculate_activity_progress"("p_project_id" "uuid", "p_activity_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."calculate_days_remaining"("p_planned_completion_date" "date") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."calculate_portfolio_progress"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."calculate_project_progress"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."calculate_report_content_hash"("p_report_data" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."calculate_report_content_size"("p_report_data" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."calculate_schedule_health"("p_status" "text", "p_planned_completion_date" "date", "p_reminder_days" integer, "p_today" "date") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."calculate_schedule_variance"("p_planned_date" "date", "p_actual_date" "date") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."can_access_project"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."can_access_project_audit"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."can_download_attachment_object"("p_bucket_id" "text", "p_storage_path" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "private"."can_download_attachment_object"("p_bucket_id" "text", "p_storage_path" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "private"."can_manage_project"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."can_upload_attachment_object"("p_bucket_id" "text", "p_storage_path" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "private"."can_upload_attachment_object"("p_bucket_id" "text", "p_storage_path" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "private"."check_completed_project_integrity"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."check_required_custom_field_integrity"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."classify_schedule_variance"("p_variance" integer) FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."create_activity_baseline"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."create_project_baselines"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."current_user_role"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."deactivate_activity_dependencies"("p_project_id" "uuid", "p_activity_ids" "uuid"[], "p_user_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."enforce_project_required_custom_fields"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."generate_project_report_reference"("p_generated_at" timestamp with time zone) FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_accessible_portfolio_projects"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_activity_hierarchy_path"("p_activity_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_activity_schedule_health"("p_project_id" "uuid", "p_activity_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_activity_schedule_variances"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_activity_sibling_order"("p_project_id" "uuid", "p_parent_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_activity_subtree_ids"("p_project_id" "uuid", "p_activity_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_audit_reason"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_changed_fields"("p_before" "jsonb", "p_after" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_current_user_profile_data"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_custom_field_creation_snapshot"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_custom_field_definition_revision"("p_project_id" "uuid", "p_definition_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_custom_field_definition_snapshot"("p_project_id" "uuid", "p_definition_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_custom_field_value_revision"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_custom_field_value_snapshot"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_deletion_snapshot"("p_project_id" "uuid", "p_activity_id" "uuid") FROM PUBLIC;



GRANT ALL ON TABLE "public"."activities" TO "service_role";



REVOKE ALL ON FUNCTION "private"."get_eligible_activities"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_eligible_deadline_notifications"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_next_activity_sort_order"("p_project_id" "uuid", "p_parent_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_project_completion_blockers"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_project_completion_snapshot"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_project_dashboard_activities"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_project_leaf_activities"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_project_schedule_health"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_project_schedule_variance"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_project_team_snapshot"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_report_activity_details"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_report_attachments"("p_project_id" "uuid", "p_activity_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_report_closure_details"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_report_custom_fields"("p_project_id" "uuid", "p_activity_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_report_planned_baseline"("p_project_id" "uuid", "p_activity_id" "uuid", "p_date_type" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_report_project_information"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_report_team_members"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."get_schedule_variance_summary"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."initialize_custom_field_definitions"("p_project_id" "uuid", "p_definitions" "jsonb", "p_user_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."initialize_custom_field_values"("p_project_id" "uuid", "p_activity_id" "uuid", "p_values" "jsonb", "p_user_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."initialize_project_reminders"("p_project_id" "uuid", "p_settings" "jsonb", "p_user_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."initialize_project_team"("p_project_id" "uuid", "p_members" "jsonb", "p_user_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."insert_activity_tree"("p_project_id" "uuid", "p_parent_id" "uuid", "p_activities" "jsonb", "p_user_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."insert_custom_field_initial_values"("p_project_id" "uuid", "p_definition_id" "uuid", "p_initial_values" "jsonb", "p_user_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."is_custom_field_value_present"("p_value" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."is_project_manager"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."lock_project_structure"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."normalize_custom_field_value"("p_field_type" "public"."custom_field_type", "p_value" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."normalize_custom_field_value_record"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."normalize_responsible"("p_value" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."parse_input_date"("p_value" "text", "p_label" "text", "p_required" boolean) FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."persist_completed_project_report"("p_project_id" "uuid", "p_reason" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."populate_audit_context"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."prepare_project_report_insert"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."prevent_destructive_operation"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_activity_creator"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_activity_planned_dates"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_baseline_records"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_completed_activity_structure"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_completed_project_status"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_custom_field_definition"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_custom_field_revision_history"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_custom_field_value"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_deleted_record"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_project_closure_history"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_project_identity"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_project_planned_dates"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."protect_project_report_snapshot"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."record_custom_field_mutation_revision"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."require_accessible_project_report"("p_report_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."require_active_activity"("p_project_id" "uuid", "p_activity_id" "uuid") FROM PUBLIC;



GRANT ALL ON TABLE "public"."projects" TO "service_role";



REVOKE ALL ON FUNCTION "private"."require_active_project"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."require_active_user"() FROM PUBLIC;



GRANT ALL ON TABLE "public"."custom_field_definitions" TO "service_role";



REVOKE ALL ON FUNCTION "private"."require_custom_field_definition"("p_project_id" "uuid", "p_definition_id" "uuid", "p_require_active" boolean) FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."require_deletion_reason"("p_reason" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."require_editable_activity_structure"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."require_json_array"("p_value" "jsonb", "p_label" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."require_json_object"("p_value" "jsonb", "p_label" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."require_pm_role"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."require_project_manager"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."require_project_read_access"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."require_record_name"("p_name" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."require_report_project_access"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."rls_can_read_activity_target"("p_project_id" "uuid", "p_activity_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "private"."rls_can_read_activity_target"("p_project_id" "uuid", "p_activity_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "private"."rls_can_read_completed_project"("p_project_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "private"."rls_can_read_completed_project"("p_project_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "private"."rls_can_read_custom_field_value"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "private"."rls_can_read_custom_field_value"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "private"."rls_can_read_project"("p_project_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "private"."rls_can_read_project"("p_project_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "private"."rls_has_active_profile"() FROM PUBLIC;
GRANT ALL ON FUNCTION "private"."rls_has_active_profile"() TO "authenticated";



REVOKE ALL ON FUNCTION "private"."rollup_activity_completion"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."set_audit_reason"("p_reason" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."set_record_timestamps"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."set_updated_at"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."soft_delete_activity_records"("p_project_id" "uuid", "p_activity_ids" "uuid"[], "p_user_id" "uuid", "p_reason" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_activity_creation_context"("p_project_id" "uuid", "p_parent_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_activity_dependency"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_activity_hierarchy"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_activity_owner"("p_project_id" "uuid", "p_owner_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_activity_structure_branch"("p_project_id" "uuid", "p_parent_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_activity_update_fields"("p_changes" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_activity_update_state"("p_existing" "public"."activities", "p_updated" "public"."activities", "p_changes" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_actual_dates"("p_actual_start_date" "date", "p_actual_completion_date" "date") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_assigned_user"("p_user_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_attachment_target"("p_project_id" "uuid", "p_activity_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_attachment_upload_input"("p_file_name" "text", "p_mime_type" "text", "p_file_size_bytes" bigint) FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_baseline_insert"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_completed_project_integrity"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_custom_field_creation_payload"("p_definition" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_custom_field_definition_transition"("p_existing" "public"."custom_field_definitions", "p_updated" "public"."custom_field_definitions") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_custom_field_definition_update_fields"("p_changes" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_custom_field_input"("p_type" "public"."custom_field_type", "p_value" "jsonb", "p_options" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_custom_field_option_compatibility"("p_project_id" "uuid", "p_definition_id" "uuid", "p_field_type" "public"."custom_field_type", "p_options" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_custom_field_options"("p_type" "public"."custom_field_type", "p_options" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_custom_field_snapshot"("p_current_snapshot_token" "text", "p_expected_snapshot_token" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_custom_field_target"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_custom_field_target_value"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_value" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_custom_field_value_mutation"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_value" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_custom_field_value_removal"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_deletion_snapshot"("p_project_id" "uuid", "p_activity_id" "uuid", "p_expected_snapshot_token" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_formal_completion_integrity"("p_project_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_progress"("p_progress" numeric) FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_project_closure_input"("p_closure" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_project_status_transition"("p_current_status" "public"."project_status", "p_new_status" "public"."project_status") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_project_team_snapshot"("p_project_id" "uuid", "p_expected_snapshot_token" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_project_update_fields"("p_changes" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_report_snapshot_payload"("p_project_id" "uuid", "p_report_data" "jsonb") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."validate_required_custom_fields"("p_project_id" "uuid", "p_definition_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."verify_project_report_integrity"("p_report_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."write_audit_log"("p_project_id" "uuid", "p_entity_type" "public"."audit_entity_type", "p_entity_id" "uuid", "p_entity_name" "text", "p_action_type" "public"."audit_action_type", "p_before_data" "jsonb", "p_after_data" "jsonb", "p_hierarchy_path" "text", "p_original_planned_dates" "jsonb", "p_reason" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."assign_project_member"("p_project_id" "uuid", "p_member_user_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."assign_project_member"("p_project_id" "uuid", "p_member_user_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."assign_project_member"("p_project_id" "uuid", "p_member_user_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."cancel_attachment_upload"("p_upload_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."cancel_attachment_upload"("p_upload_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."cancel_attachment_upload"("p_upload_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."claim_abandoned_attachment_uploads"("p_limit" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."claim_abandoned_attachment_uploads"("p_limit" integer) TO "service_role";



REVOKE ALL ON FUNCTION "public"."complete_project"("p_project_id" "uuid", "p_actual_completion_date" "date", "p_closure" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."complete_project"("p_project_id" "uuid", "p_actual_completion_date" "date", "p_closure" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."complete_project"("p_project_id" "uuid", "p_actual_completion_date" "date", "p_closure" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."create_activities"("p_project_id" "uuid", "p_parent_id" "uuid", "p_activities" "jsonb", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_activities"("p_project_id" "uuid", "p_parent_id" "uuid", "p_activities" "jsonb", "p_reason" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."create_activities"("p_project_id" "uuid", "p_parent_id" "uuid", "p_activities" "jsonb", "p_reason" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."create_custom_field_definition"("p_project_id" "uuid", "p_definition" "jsonb", "p_initial_values" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_custom_field_definition"("p_project_id" "uuid", "p_definition" "jsonb", "p_initial_values" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."create_custom_field_definition"("p_project_id" "uuid", "p_definition" "jsonb", "p_initial_values" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."create_project"("p_payload" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_project"("p_payload" "jsonb") TO "service_role";
GRANT ALL ON FUNCTION "public"."create_project"("p_payload" "jsonb") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."deactivate_custom_field_definition"("p_project_id" "uuid", "p_definition_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."deactivate_custom_field_definition"("p_project_id" "uuid", "p_definition_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."deactivate_custom_field_definition"("p_project_id" "uuid", "p_definition_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."delete_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."delete_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."delete_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text", "p_expected_snapshot_token" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."delete_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text", "p_expected_snapshot_token" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."delete_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text", "p_expected_snapshot_token" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."delete_attachment"("p_project_id" "uuid", "p_attachment_id" "uuid", "p_snapshot_token" "text", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."delete_attachment"("p_project_id" "uuid", "p_attachment_id" "uuid", "p_snapshot_token" "text", "p_reason" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."delete_attachment"("p_project_id" "uuid", "p_attachment_id" "uuid", "p_snapshot_token" "text", "p_reason" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."delete_project"("p_project_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."delete_project"("p_project_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."delete_project"("p_project_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text", "p_expected_snapshot_token" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."delete_project"("p_project_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text", "p_expected_snapshot_token" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."delete_project"("p_project_id" "uuid", "p_expected_updated_at" timestamp with time zone, "p_reason" "text", "p_expected_snapshot_token" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."dismiss_deadline_notification"("p_project_id" "uuid", "p_notification_type" "public"."notification_type", "p_notification_date" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."dismiss_deadline_notification"("p_project_id" "uuid", "p_notification_type" "public"."notification_type", "p_notification_date" "date") TO "service_role";
GRANT ALL ON FUNCTION "public"."dismiss_deadline_notification"("p_project_id" "uuid", "p_notification_type" "public"."notification_type", "p_notification_date" "date") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."finalize_attachment_upload"("p_upload_id" "uuid", "p_field_definition_id" "uuid", "p_field_snapshot_token" "text", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."finalize_attachment_upload"("p_upload_id" "uuid", "p_field_definition_id" "uuid", "p_field_snapshot_token" "text", "p_reason" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."finalize_attachment_upload"("p_upload_id" "uuid", "p_field_definition_id" "uuid", "p_field_snapshot_token" "text", "p_reason" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."generate_completed_project_report"("p_project_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."generate_completed_project_report"("p_project_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."generate_completed_project_report"("p_project_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_activity_details"("p_project_id" "uuid", "p_activity_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_activity_details"("p_project_id" "uuid", "p_activity_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."get_activity_details"("p_project_id" "uuid", "p_activity_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_activity_progress"("p_project_id" "uuid", "p_activity_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_activity_progress"("p_project_id" "uuid", "p_activity_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."get_activity_progress"("p_project_id" "uuid", "p_activity_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_assignable_project_users"("p_project_id" "uuid", "p_search" "text", "p_limit" integer, "p_offset" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_assignable_project_users"("p_project_id" "uuid", "p_search" "text", "p_limit" integer, "p_offset" integer) TO "service_role";
GRANT ALL ON FUNCTION "public"."get_assignable_project_users"("p_project_id" "uuid", "p_search" "text", "p_limit" integer, "p_offset" integer) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_attachment_details"("p_attachment_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_attachment_details"("p_attachment_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."get_attachment_details"("p_attachment_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_audit_entry"("p_audit_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_audit_entry"("p_audit_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."get_audit_entry"("p_audit_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_audit_project_details"("p_project_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_audit_project_details"("p_project_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."get_audit_project_details"("p_project_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_current_user_context"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_current_user_context"() TO "service_role";
GRANT ALL ON FUNCTION "public"."get_current_user_context"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_custom_field_definition_details"("p_project_id" "uuid", "p_definition_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_custom_field_definition_details"("p_project_id" "uuid", "p_definition_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."get_custom_field_definition_details"("p_project_id" "uuid", "p_definition_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_custom_field_definitions"("p_project_id" "uuid", "p_include_inactive" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_custom_field_definitions"("p_project_id" "uuid", "p_include_inactive" boolean) TO "service_role";
GRANT ALL ON FUNCTION "public"."get_custom_field_definitions"("p_project_id" "uuid", "p_include_inactive" boolean) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_custom_field_values"("p_project_id" "uuid", "p_activity_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_custom_field_values"("p_project_id" "uuid", "p_activity_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."get_custom_field_values"("p_project_id" "uuid", "p_activity_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_deadline_notification_preference"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_deadline_notification_preference"() TO "service_role";
GRANT ALL ON FUNCTION "public"."get_deadline_notification_preference"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_deadline_notifications"("p_limit" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_deadline_notifications"("p_limit" integer) TO "service_role";
GRANT ALL ON FUNCTION "public"."get_deadline_notifications"("p_limit" integer) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_my_preferences"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_my_preferences"() TO "service_role";
GRANT ALL ON FUNCTION "public"."get_my_preferences"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_my_profile"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_my_profile"() TO "service_role";
GRANT ALL ON FUNCTION "public"."get_my_profile"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_portfolio_dashboard"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_portfolio_dashboard"() TO "service_role";
GRANT ALL ON FUNCTION "public"."get_portfolio_dashboard"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_project_activities"("p_project_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_project_activities"("p_project_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."get_project_activities"("p_project_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_project_closure_details"("p_project_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_project_closure_details"("p_project_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."get_project_closure_details"("p_project_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_project_completion_eligibility"("p_project_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_project_completion_eligibility"("p_project_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."get_project_completion_eligibility"("p_project_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_project_creation_users"("p_search" "text", "p_limit" integer, "p_offset" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_project_creation_users"("p_search" "text", "p_limit" integer, "p_offset" integer) TO "service_role";
GRANT ALL ON FUNCTION "public"."get_project_creation_users"("p_search" "text", "p_limit" integer, "p_offset" integer) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_project_dashboard"("p_project_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_project_dashboard"("p_project_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."get_project_dashboard"("p_project_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_project_details"("p_project_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_project_details"("p_project_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."get_project_details"("p_project_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_project_progress"("p_project_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_project_progress"("p_project_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."get_project_progress"("p_project_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_project_reminder_settings"("p_project_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_project_reminder_settings"("p_project_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."get_project_reminder_settings"("p_project_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_project_report"("p_report_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_project_report"("p_report_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."get_project_report"("p_report_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_project_report_audit"("p_report_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_project_report_audit"("p_report_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."get_project_report_audit"("p_report_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_project_report_eligibility"("p_project_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_project_report_eligibility"("p_project_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."get_project_report_eligibility"("p_project_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_project_team"("p_project_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_project_team"("p_project_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."get_project_team"("p_project_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."list_attachments"("p_project_id" "uuid", "p_activity_id" "uuid", "p_include_activity_attachments" boolean, "p_limit" integer, "p_offset" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."list_attachments"("p_project_id" "uuid", "p_activity_id" "uuid", "p_include_activity_attachments" boolean, "p_limit" integer, "p_offset" integer) TO "service_role";
GRANT ALL ON FUNCTION "public"."list_attachments"("p_project_id" "uuid", "p_activity_id" "uuid", "p_include_activity_attachments" boolean, "p_limit" integer, "p_offset" integer) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."list_audit_history"("p_project_id" "uuid", "p_entity_type" "text", "p_entity_id" "uuid", "p_action_type" "text", "p_performed_by" "uuid", "p_from" timestamp with time zone, "p_to" timestamp with time zone, "p_search" "text", "p_include_deleted_projects" boolean, "p_limit" integer, "p_offset" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."list_audit_history"("p_project_id" "uuid", "p_entity_type" "text", "p_entity_id" "uuid", "p_action_type" "text", "p_performed_by" "uuid", "p_from" timestamp with time zone, "p_to" timestamp with time zone, "p_search" "text", "p_include_deleted_projects" boolean, "p_limit" integer, "p_offset" integer) TO "service_role";
GRANT ALL ON FUNCTION "public"."list_audit_history"("p_project_id" "uuid", "p_entity_type" "text", "p_entity_id" "uuid", "p_action_type" "text", "p_performed_by" "uuid", "p_from" timestamp with time zone, "p_to" timestamp with time zone, "p_search" "text", "p_include_deleted_projects" boolean, "p_limit" integer, "p_offset" integer) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."list_audit_projects"("p_search" "text", "p_visibility" "text", "p_limit" integer, "p_offset" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."list_audit_projects"("p_search" "text", "p_visibility" "text", "p_limit" integer, "p_offset" integer) TO "service_role";
GRANT ALL ON FUNCTION "public"."list_audit_projects"("p_search" "text", "p_visibility" "text", "p_limit" integer, "p_offset" integer) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."list_project_reports"("p_project_id" "uuid", "p_limit" integer, "p_offset" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."list_project_reports"("p_project_id" "uuid", "p_limit" integer, "p_offset" integer) TO "service_role";
GRANT ALL ON FUNCTION "public"."list_project_reports"("p_project_id" "uuid", "p_limit" integer, "p_offset" integer) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."list_projects"("p_search" "text", "p_status" "public"."project_status", "p_priority" "public"."priority_level", "p_schedule_health" "public"."schedule_health", "p_sort_by" "text", "p_sort_direction" "text", "p_limit" integer, "p_offset" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."list_projects"("p_search" "text", "p_status" "public"."project_status", "p_priority" "public"."priority_level", "p_schedule_health" "public"."schedule_health", "p_sort_by" "text", "p_sort_direction" "text", "p_limit" integer, "p_offset" integer) TO "service_role";
GRANT ALL ON FUNCTION "public"."list_projects"("p_search" "text", "p_status" "public"."project_status", "p_priority" "public"."priority_level", "p_schedule_health" "public"."schedule_health", "p_sort_by" "text", "p_sort_direction" "text", "p_limit" integer, "p_offset" integer) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."move_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_new_parent_id" "uuid", "p_new_position" integer, "p_expected_updated_at" timestamp with time zone, "p_expected_source_order" "uuid"[], "p_expected_destination_order" "uuid"[], "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."move_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_new_parent_id" "uuid", "p_new_position" integer, "p_expected_updated_at" timestamp with time zone, "p_expected_source_order" "uuid"[], "p_expected_destination_order" "uuid"[], "p_reason" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."move_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_new_parent_id" "uuid", "p_new_position" integer, "p_expected_updated_at" timestamp with time zone, "p_expected_source_order" "uuid"[], "p_expected_destination_order" "uuid"[], "p_reason" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."prepare_attachment_upload"("p_project_id" "uuid", "p_activity_id" "uuid", "p_file_name" "text", "p_mime_type" "text", "p_file_size_bytes" bigint, "p_description" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."prepare_attachment_upload"("p_project_id" "uuid", "p_activity_id" "uuid", "p_file_name" "text", "p_mime_type" "text", "p_file_size_bytes" bigint, "p_description" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."prepare_attachment_upload"("p_project_id" "uuid", "p_activity_id" "uuid", "p_file_name" "text", "p_mime_type" "text", "p_file_size_bytes" bigint, "p_description" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."prepare_custom_field_creation"("p_project_id" "uuid", "p_field_scope" "public"."custom_field_scope") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."prepare_custom_field_creation"("p_project_id" "uuid", "p_field_scope" "public"."custom_field_scope") TO "service_role";
GRANT ALL ON FUNCTION "public"."prepare_custom_field_creation"("p_project_id" "uuid", "p_field_scope" "public"."custom_field_scope") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."prepare_pending_activity_attachment"("p_project_id" "uuid", "p_pending_activity_id" "uuid", "p_file_name" "text", "p_mime_type" "text", "p_file_size_bytes" bigint, "p_description" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."prepare_pending_activity_attachment"("p_project_id" "uuid", "p_pending_activity_id" "uuid", "p_file_name" "text", "p_mime_type" "text", "p_file_size_bytes" bigint, "p_description" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."prepare_pending_activity_attachment"("p_project_id" "uuid", "p_pending_activity_id" "uuid", "p_file_name" "text", "p_mime_type" "text", "p_file_size_bytes" bigint, "p_description" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."preview_completed_project_report"("p_project_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."preview_completed_project_report"("p_project_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."preview_completed_project_report"("p_project_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."preview_deletion"("p_project_id" "uuid", "p_activity_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."preview_deletion"("p_project_id" "uuid", "p_activity_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."preview_deletion"("p_project_id" "uuid", "p_activity_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."remove_custom_field_value"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."remove_custom_field_value"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."remove_custom_field_value"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."remove_project_member"("p_project_id" "uuid", "p_member_user_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."remove_project_member"("p_project_id" "uuid", "p_member_user_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."remove_project_member"("p_project_id" "uuid", "p_member_user_id" "uuid", "p_expected_snapshot_token" "text", "p_reason" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."update_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."update_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."update_activity"("p_project_id" "uuid", "p_activity_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."update_attachment_description"("p_project_id" "uuid", "p_attachment_id" "uuid", "p_description" "text", "p_snapshot_token" "text", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."update_attachment_description"("p_project_id" "uuid", "p_attachment_id" "uuid", "p_description" "text", "p_snapshot_token" "text", "p_reason" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."update_attachment_description"("p_project_id" "uuid", "p_attachment_id" "uuid", "p_description" "text", "p_snapshot_token" "text", "p_reason" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."update_custom_field_definition"("p_project_id" "uuid", "p_definition_id" "uuid", "p_changes" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."update_custom_field_definition"("p_project_id" "uuid", "p_definition_id" "uuid", "p_changes" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."update_custom_field_definition"("p_project_id" "uuid", "p_definition_id" "uuid", "p_changes" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."update_deadline_notification_preference"("p_enabled" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."update_deadline_notification_preference"("p_enabled" boolean) TO "service_role";
GRANT ALL ON FUNCTION "public"."update_deadline_notification_preference"("p_enabled" boolean) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."update_my_preferences"("p_changes" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."update_my_preferences"("p_changes" "jsonb") TO "service_role";
GRANT ALL ON FUNCTION "public"."update_my_preferences"("p_changes" "jsonb") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."update_my_profile"("p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."update_my_profile"("p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone) TO "service_role";
GRANT ALL ON FUNCTION "public"."update_my_profile"("p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."update_project"("p_project_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."update_project"("p_project_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."update_project"("p_project_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."update_project_closure_details"("p_project_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."update_project_closure_details"("p_project_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."update_project_closure_details"("p_project_id" "uuid", "p_changes" "jsonb", "p_expected_updated_at" timestamp with time zone, "p_reason" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."update_project_reminder_settings"("p_project_id" "uuid", "p_is_enabled" boolean, "p_reminder_days" integer, "p_notify_due_soon" boolean, "p_notify_due_today" boolean, "p_notify_overdue" boolean, "p_expected_updated_at" timestamp with time zone, "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."update_project_reminder_settings"("p_project_id" "uuid", "p_is_enabled" boolean, "p_reminder_days" integer, "p_notify_due_soon" boolean, "p_notify_due_today" boolean, "p_notify_overdue" boolean, "p_expected_updated_at" timestamp with time zone, "p_reason" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."update_project_reminder_settings"("p_project_id" "uuid", "p_is_enabled" boolean, "p_reminder_days" integer, "p_notify_due_soon" boolean, "p_notify_due_today" boolean, "p_notify_overdue" boolean, "p_expected_updated_at" timestamp with time zone, "p_reason" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."upsert_custom_field_value"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_value" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."upsert_custom_field_value"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_value" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text") TO "service_role";
GRANT ALL ON FUNCTION "public"."upsert_custom_field_value"("p_project_id" "uuid", "p_activity_id" "uuid", "p_definition_id" "uuid", "p_value" "jsonb", "p_expected_snapshot_token" "text", "p_reason" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."verify_project_report"("p_report_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."verify_project_report"("p_report_id" "uuid") TO "service_role";
GRANT ALL ON FUNCTION "public"."verify_project_report"("p_report_id" "uuid") TO "authenticated";



GRANT ALL ON TABLE "public"."activity_dependencies" TO "service_role";



GRANT ALL ON TABLE "public"."custom_field_values" TO "service_role";



GRANT ALL ON TABLE "public"."notification_dismissals" TO "service_role";



GRANT ALL ON TABLE "public"."planned_baselines" TO "service_role";



GRANT ALL ON TABLE "public"."profiles" TO "service_role";



GRANT ALL ON TABLE "public"."project_closure_details" TO "service_role";



GRANT ALL ON TABLE "public"."project_members" TO "service_role";



GRANT ALL ON TABLE "public"."project_reminder_settings" TO "service_role";



GRANT ALL ON TABLE "public"."user_preferences" TO "service_role";



ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "service_role";








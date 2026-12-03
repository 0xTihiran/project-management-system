
SELECT

    (
        SELECT count(*)
        FROM public.custom_field_values
    ) AS total_custom_field_values,

    (
        SELECT count(*)
        FROM public.custom_field_values v
        JOIN public.projects p
            ON p.id = v.project_id
        WHERE p.is_deleted = true
    ) AS values_in_deleted_projects,

    (
        SELECT count(*)
        FROM public.custom_field_values v
        JOIN public.activities a
            ON a.id = v.activity_id
        WHERE a.is_deleted = true
    ) AS values_in_deleted_activities,

    (
        SELECT count(*)
        FROM public.custom_field_values v
        JOIN public.custom_field_definitions d
            ON d.id = v.field_definition_id
        WHERE d.is_active = false
    ) AS values_in_inactive_definitions,

    (
        SELECT count(*)
        FROM public.custom_field_values v
        JOIN public.custom_field_definitions d
            ON d.id = v.field_definition_id
        WHERE v.project_id <> d.project_id
    ) AS cross_project_definition_values,

    (
        SELECT count(*)
        FROM public.custom_field_values v
        JOIN public.activities a
            ON a.id = v.activity_id
        WHERE v.project_id <> a.project_id
    ) AS cross_project_activity_values,

    (
        SELECT count(*)
        FROM public.custom_field_values v
        WHERE private.get_custom_field_value_revision(
            v.project_id,
            v.activity_id,
            v.field_definition_id
        ) < 1
    ) AS values_without_revisions;

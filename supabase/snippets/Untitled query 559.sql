
BEGIN;

DO $test$
DECLARE

    v_pm uuid;
    v_tet uuid;

    v_project uuid;
    v_stage uuid;

    v_today date := private.application_today();

    v_updated_at timestamptz;

    v_eligibility jsonb;
    v_report jsonb;

    v_blocked boolean := false;

BEGIN

    -- Resolve test users.

    SELECT p.id INTO STRICT v_pm
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'pm.test@example.com'
      AND p.is_active = true
      AND p.role = 'project_manager';

    SELECT p.id INTO STRICT v_tet
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'tet.test@example.com'
      AND p.is_active = true
      AND p.role = 'technical_evaluation_team';


    PERFORM set_config(
        'request.jwt.claim.sub',
        v_pm::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_pm,
            'role', 'authenticated'
        )::text,
        true
    );


    -- Create temporary report fixture.

    v_project := public.create_project(

        jsonb_build_object(

            'project', jsonb_build_object(

                'project_code',
                    'REPORT-DATA-' ||
                    gen_random_uuid()::text,

                'name',
                    'Report Aggregation Verification',

                'description',
                    'Detailed report data verification.',

                'department',
                    'Information Technology',

                'status', 'in_progress',

                'planned_start_date',
                    v_today - 30,

                'actual_start_date',
                    v_today - 28,

                'planned_completion_date',
                    v_today - 5

            ),

            'team_members', jsonb_build_array(

                jsonb_build_object(
                    'user_id', v_tet
                )

            ),

            'custom_field_definitions',

                jsonb_build_array(

                    jsonb_build_object(

                        'field_key', 'reference',

                        'field_label',
                            'Project Reference',

                        'field_type', 'text',

                        'field_scope', 'both',

                        'is_required', true

                    )

                ),

            'custom_fields',

                jsonb_build_object(
                    'reference', 'PROJECT-REF'
                ),

            'activities',

                jsonb_build_array(

                    jsonb_build_object(

                        'name', 'Implementation Stage',

                        'status', 'in_progress',

                        'planned_completion_date',
                            v_today - 4,

                        'custom_fields',

                            jsonb_build_object(
                                'reference', 'STAGE-REF'
                            ),

                        'children',

                            jsonb_build_array(

                                jsonb_build_object(

                                    'name',
                                        'Technical Activity',

                                    'status', 'completed',

                                    'planned_completion_date',
                                        v_today - 6,

                                    'actual_completion_date',
                                        v_today - 2,

                                    'custom_fields',

                                        jsonb_build_object(
                                            'reference',
                                            'ACTIVITY-REF'
                                        )

                                ),

                                jsonb_build_object(

                                    'name',
                                        'Cancelled Activity',

                                    'status', 'cancelled',

                                    'planned_completion_date',
                                        v_today - 10,

                                    'custom_fields',

                                        jsonb_build_object(
                                            'reference',
                                            'CANCELLED-REF'
                                        )

                                )

                            )

                    )

                )

        )

    );


    -- TEST 01: Report generation restricted
    -- to completed projects.

    BEGIN

        PERFORM
            private.build_completed_project_report_data(
                v_project
            );

    EXCEPTION

        WHEN SQLSTATE '22023' THEN
            v_blocked := true;

    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 01 FAIL: Incomplete project report allowed';

    END IF;

    RAISE NOTICE
        'TEST 01 PASS: Completed-only report restriction';


    -- Complete parent stage.

    SELECT id, updated_at
    INTO STRICT v_stage, v_updated_at
    FROM public.activities
    WHERE project_id = v_project
      AND parent_id IS NULL;

    PERFORM public.update_activity(

        v_project,

        v_stage,

        jsonb_build_object(

            'status', 'completed',

            'actual_completion_date', v_today

        ),

        v_updated_at,

        'Report verification: complete stage'

    );


    -- Complete project.

    v_eligibility :=
        public.get_project_completion_eligibility(
            v_project
        );

    PERFORM public.complete_project(

        v_project,

        v_today,

        jsonb_build_object(

            'executive_summary',
                'Report aggregation verification.',

            'achievements',
                'Technical implementation completed.',

            'lessons_learned',
                'Maintain accurate planned baselines.'

        ),

        v_eligibility ->> 'snapshot_token'

    );


    SET CONSTRAINTS ALL IMMEDIATE;


    -- Build report.

    v_report :=
        private.build_completed_project_report_data(
            v_project
        );


    -- TEST 02: Project information.

    IF v_report ->> 'report_type'
        IS DISTINCT FROM 'completed_project'

    OR v_report #>> '{project,name}'
        IS DISTINCT FROM
            'Report Aggregation Verification'

    OR v_report #>> '{project,status}'
        IS DISTINCT FROM 'completed'

    OR (
        v_report #>> '{project,overall_progress}'
    )::numeric IS DISTINCT FROM 100

    OR (
        v_report #>> '{project,planned_completion_date}'
    )::date IS DISTINCT FROM v_today - 5

    THEN

        RAISE EXCEPTION
            'TEST 02 FAIL: Project information';

    END IF;

    RAISE NOTICE
        'TEST 02 PASS: Project information and baselines';


    -- TEST 03: Team information.

    IF v_report #>> '{team,project_manager,user_id}'
        IS DISTINCT FROM v_pm::text

    OR (
        v_report #>> '{team,total_team_count}'
    )::integer IS DISTINCT FROM 2

    OR NOT EXISTS (

        SELECT 1

        FROM jsonb_array_elements(
            v_report #> '{team,members}'
        ) m(value)

        WHERE m.value ->> 'user_id' = v_tet::text

          AND m.value ->> 'role'
              = 'technical_evaluation_team'

    )

    THEN

        RAISE EXCEPTION
            'TEST 03 FAIL: Team information';

    END IF;

    RAISE NOTICE
        'TEST 03 PASS: Project team information';


    -- TEST 04: Closure information.

    IF v_report #>> '{closure,executive_summary}'
        IS DISTINCT FROM
            'Report aggregation verification.'

    OR v_report #>> '{closure,achievements}'
        IS DISTINCT FROM
            'Technical implementation completed.'

    OR v_report #>> '{closure,closed_by}'
        IS DISTINCT FROM v_pm::text

    THEN

        RAISE EXCEPTION
            'TEST 04 FAIL: Closure information';

    END IF;

    RAISE NOTICE
        'TEST 04 PASS: Closure information';


    -- TEST 05: Activity hierarchy.

    IF jsonb_array_length(
        v_report -> 'activities'
    ) IS DISTINCT FROM 3

    OR v_report #>> '{activities,0,name}'
        IS DISTINCT FROM 'Implementation Stage'

    OR v_report #>> '{activities,1,hierarchy_path}'
        IS DISTINCT FROM
            'Implementation Stage / Technical Activity'

    OR (
        v_report #>> '{activities,1,hierarchy_depth}'
    )::integer IS DISTINCT FROM 1

    THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Activity hierarchy';

    END IF;

    RAISE NOTICE
        'TEST 05 PASS: Ordered activity hierarchy';


    -- TEST 06: Cancelled activity documentation.

    IF v_report #>> '{activities,2,status}'
        IS DISTINCT FROM 'cancelled'

    OR (
        v_report #>> '{activities,2,is_variance_eligible}'
    )::boolean IS DISTINCT FROM false

    OR v_report #>> '{activities,2,variance_days}'
        IS NOT NULL

    OR v_report #>> '{activities,2,variance_status}'
        IS DISTINCT FROM 'not_applicable'

    THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: Cancelled activity treatment';

    END IF;

    RAISE NOTICE
        'TEST 06 PASS: Cancelled activity treatment';


    -- TEST 07: Project and activity custom fields.

    IF v_report #>> '{custom_fields,0,field_value}'
        IS DISTINCT FROM 'PROJECT-REF'

    OR v_report #>>
        '{activities,0,custom_fields,0,field_value}'
        IS DISTINCT FROM 'STAGE-REF'

    OR v_report #>>
        '{activities,1,custom_fields,0,field_value}'
        IS DISTINCT FROM 'ACTIVITY-REF'

    THEN

        RAISE EXCEPTION
            'TEST 07 FAIL: Custom field aggregation';

    END IF;

    RAISE NOTICE
        'TEST 07 PASS: Custom field aggregation';


    -- TEST 08: Variance integration.

    IF (
        v_report #>>
        '{schedule_variance,project_variance,completion_variance_days}'
    )::integer IS DISTINCT FROM 5

    OR (
        v_report #>> '{activities,1,variance_days}'
    )::integer IS DISTINCT FROM 4

    OR (
        v_report #>>
        '{schedule_variance,activity_statistics,leaf_activities,total_count}'
    )::integer IS DISTINCT FROM 1

    THEN

        RAISE EXCEPTION
            'TEST 08 FAIL: Schedule variance integration';

    END IF;

    RAISE NOTICE
        'TEST 08 PASS: Schedule variance integration';


    -- TEST 09: Empty attachment arrays and metadata.

    IF v_report -> 'attachments'
        IS DISTINCT FROM '[]'::jsonb

    OR v_report #>> '{metadata,activity_structure}'
        IS DISTINCT FROM 'ordered_flat_hierarchy'

    OR (
        v_report #>> '{metadata,activity_count}'
    )::integer IS DISTINCT FROM 3

    OR (
        v_report #>> '{metadata,data_schema_version}'
    )::integer IS DISTINCT FROM 1

    THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: Report metadata';

    END IF;

    RAISE NOTICE
        'TEST 09 PASS: Attachment arrays and metadata';


    -- TEST 10: Internal function permissions.

    IF has_function_privilege(

        'authenticated',

        'private.build_completed_project_report_data(uuid)',

        'EXECUTE'

    )

    OR has_function_privilege(

        'anon',

        'private.build_completed_project_report_data(uuid)',

        'EXECUTE'

    )

    THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Internal report function exposed';

    END IF;

    RAISE NOTICE
        'TEST 10 PASS: Internal function permissions';


    RAISE NOTICE
        '========================================';

    RAISE NOTICE
        'ALL 10 REPORT DATA AGGREGATION CHECKS PASSED';

    RAISE NOTICE
        '========================================';

END;
$test$;

ROLLBACK;

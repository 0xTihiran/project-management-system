
BEGIN;

DO $test$
DECLARE

    v_pm uuid;
    v_project uuid;
    v_dashboard jsonb;
    v_today date := private.application_today();

BEGIN

    SELECT p.id INTO STRICT v_pm
    FROM public.profiles p
    JOIN auth.users u ON u.id = p.id
    WHERE u.email = 'pm.test@example.com'
      AND p.is_active = true
      AND p.role = 'project_manager';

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


    -- Temporary project with two stages
    -- and two nested sub-parts.

    v_project := public.create_project(
        jsonb_build_object(

            'project', jsonb_build_object(
                'project_code',
                    'DASHBOARD-TEST-' ||
                    gen_random_uuid()::text,
                'name', 'Project Dashboard Verification',
                'status', 'in_progress',
                'planned_start_date', v_today - 30,
                'planned_completion_date', v_today + 60
            ),

            'activities', jsonb_build_array(

                jsonb_build_object(
                    'name', 'Stage 1 - Planning',
                    'status', 'completed',
                    'planned_completion_date', v_today - 10,
                    'actual_completion_date', v_today - 8,
                    'progress', 100
                ),

                jsonb_build_object(
                    'name', 'Stage 2 - Implementation',
                    'status', 'in_progress',
                    'planned_completion_date', v_today + 30,

                    'children', jsonb_build_array(

                        jsonb_build_object(
                            'name', 'Sub-part 2.1',
                            'status', 'in_progress',
                            'progress', 50,
                            'planned_completion_date',
                                v_today + 10
                        ),

                        jsonb_build_object(
                            'name', 'Sub-part 2.2',
                            'status', 'not_started',
                            'progress', 0,
                            'planned_completion_date',
                                v_today + 20
                        )

                    )
                )

            )

        )
    );


    SET CONSTRAINTS ALL IMMEDIATE;


    -- Retrieve dashboard.

    v_dashboard :=
        public.get_project_dashboard(v_project);


    -- Verify counts and recursive progress.

    IF (v_dashboard #>> '{summary,total_activities}')::integer
        IS DISTINCT FROM 4

    OR (v_dashboard #>> '{summary,total_stages}')::integer
        IS DISTINCT FROM 2

    OR (v_dashboard #>> '{summary,total_subparts}')::integer
        IS DISTINCT FROM 2

    OR (v_dashboard #>> '{summary,overall_progress}')::numeric
        IS DISTINCT FROM 50

    OR jsonb_array_length(
        v_dashboard -> 'stage_schedule'
    ) IS DISTINCT FROM 2

    OR jsonb_array_length(
        v_dashboard -> 'activity_hierarchy'
    ) IS DISTINCT FROM 4

    THEN

        RAISE EXCEPTION
            'Dashboard verification failed: %',
            v_dashboard;

    END IF;


    -- Verify actual date handling.

    IF (
        v_dashboard #>>
        '{stage_schedule,0,actual_completion_date}'
    ) IS DISTINCT FROM (v_today - 8)::text

    OR (
        v_dashboard #>>
        '{stage_schedule,1,actual_completion_date}'
    ) IS NOT NULL

    THEN

        RAISE EXCEPTION
            'Stage schedule verification failed';

    END IF;


    RAISE NOTICE
        'PROJECT DASHBOARD VERIFICATION PASSED';

    RAISE NOTICE
        '%',
        jsonb_pretty(v_dashboard);

END;
$test$;

ROLLBACK;

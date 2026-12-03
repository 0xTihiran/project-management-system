
BEGIN;

DO $test$
DECLARE

    v_pm uuid;

    v_pm2 uuid;

    v_tet uuid;

    v_today date;

    v_project uuid;

    v_upload uuid;

    v_attachment uuid;

    v_path text;

    v_result jsonb;

    v_token text;

    v_blocked boolean;

BEGIN

    SELECT id INTO STRICT v_pm
    FROM auth.users
    WHERE email = 'pm.test@example.com';

    SELECT id INTO STRICT v_pm2
    FROM auth.users
    WHERE email = 'pm2.test@example.com';

    SELECT id INTO STRICT v_tet
    FROM auth.users
    WHERE email = 'tet.test@example.com';

    v_today := private.application_today();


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


    v_project := public.create_project(

        jsonb_build_object(

            'project', jsonb_build_object(

                'project_code',
                    'ATT-' || gen_random_uuid()::text,

                'name',
                    'Attachment Authorization Verification',

                'planned_start_date', v_today,

                'planned_completion_date', v_today + 30

            ),

            'team_members', jsonb_build_array(

                jsonb_build_object(
                    'user_id', v_tet
                )

            )

        )

    );


    -- TEST 01: Private bucket configuration.

    IF NOT EXISTS (

        SELECT 1

        FROM storage.buckets

        WHERE id = 'project-attachments'

          AND NOT public

          AND file_size_limit = 26214400

    ) THEN

        RAISE EXCEPTION
            'TEST 01 FAIL: Bucket configuration';

    END IF;

    RAISE NOTICE
        'TEST 01 PASS: Private bucket configuration';


    -- TEST 02: Authorized upload reservation.

    v_result := public.prepare_attachment_upload(

        v_project,
        NULL,
        'verification.pdf',
        'application/pdf',
        1024,
        'Original description'

    );

    v_upload := (v_result ->> 'upload_id')::uuid;

    v_path := v_result ->> 'storage_path';


    IF private.can_upload_attachment_object(

        'project-attachments',
        v_path

    ) IS DISTINCT FROM true

    OR private.can_download_attachment_object(

        'project-attachments',
        v_path

    ) IS DISTINCT FROM false

    THEN

        RAISE EXCEPTION
            'TEST 02 FAIL: Upload authorization';

    END IF;

    RAISE NOTICE
        'TEST 02 PASS: Authorized upload reservation';


    -- TEST 03: Invalid file restrictions.

    v_blocked := false;

    BEGIN

        PERFORM public.prepare_attachment_upload(

            v_project,
            NULL,
            'invalid.exe',
            'application/octet-stream',
            1024,
            NULL

        );

    EXCEPTION

        WHEN SQLSTATE '22023' THEN
            v_blocked := true;

    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 03 FAIL: Unsupported file accepted';

    END IF;


    v_blocked := false;

    BEGIN

        PERFORM public.prepare_attachment_upload(

            v_project,
            NULL,
            'oversized.pdf',
            'application/pdf',
            26214401,
            NULL

        );

    EXCEPTION

        WHEN SQLSTATE '22023' THEN
            v_blocked := true;

    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 03 FAIL: Oversized file accepted';

    END IF;

    RAISE NOTICE
        'TEST 03 PASS: File validation';


    -- TEST 04: Missing upload cannot be finalized.

    v_blocked := false;

    BEGIN

        PERFORM public.finalize_attachment_upload(
            v_upload
        );

    EXCEPTION

        WHEN SQLSTATE '22023' THEN
            v_blocked := true;

    END;

    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 04 FAIL: Missing object accepted';

    END IF;

    RAISE NOTICE
        'TEST 04 PASS: Missing object protection';


    -- Simulated Storage object metadata.
    -- No physical binary file is created.

    INSERT INTO storage.objects (

        bucket_id,
        name,
        owner_id,
        metadata

    )
    VALUES (

        'project-attachments',
        v_path,
        v_pm::text,
        jsonb_build_object(

            'size', 1024,

            'mimetype', 'application/pdf'

        )

    );


    -- TEST 05: Attachment finalization.

    v_result := public.finalize_attachment_upload(
        v_upload
    );

    v_attachment :=
        (v_result ->> 'attachment_id')::uuid;


    IF v_attachment IS DISTINCT FROM v_upload

    OR private.can_download_attachment_object(

        'project-attachments',
        v_path

    ) IS DISTINCT FROM true

    OR private.can_upload_attachment_object(

        'project-attachments',
        v_path

    ) IS DISTINCT FROM false

    THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Attachment finalization';

    END IF;


    v_result := public.finalize_attachment_upload(
        v_upload
    );


    IF (v_result ->> 'already_finalized')::boolean
        IS DISTINCT FROM true
    THEN

        RAISE EXCEPTION
            'TEST 05 FAIL: Finalization retry';

    END IF;

    RAISE NOTICE
        'TEST 05 PASS: Attachment registration';


    -- TEST 06: Attachment listing and description update.

    v_result := public.list_attachments(v_project);


    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 1
    THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: Attachment listing';

    END IF;


    v_result :=
        public.get_attachment_details(v_attachment);

    v_token := v_result ->> 'snapshot_token';


    v_result := public.update_attachment_description(

        v_project,
        v_attachment,
        'Updated description',
        v_token,
        'Attachment verification update'

    );


    IF v_result ->> 'description'
        IS DISTINCT FROM 'Updated description'
    THEN

        RAISE EXCEPTION
            'TEST 06 FAIL: Attachment description';

    END IF;

    RAISE NOTICE
        'TEST 06 PASS: Attachment listing and editing';


    -- TEST 07: Assigned TET read-only access.

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_tet::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_tet,
            'role', 'authenticated'
        )::text,
        true
    );


    IF private.can_download_attachment_object(

        'project-attachments',
        v_path

    ) IS DISTINCT FROM true

    THEN

        RAISE EXCEPTION
            'TEST 07 FAIL: TET download access';

    END IF;


    PERFORM public.get_attachment_details(
        v_attachment
    );


    v_blocked := false;

    BEGIN

        PERFORM public.prepare_attachment_upload(

            v_project,
            NULL,
            'tet.pdf',
            'application/pdf',
            1024,
            NULL

        );

    EXCEPTION

        WHEN SQLSTATE '42501' THEN
            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 07 FAIL: TET upload accepted';

    END IF;

    RAISE NOTICE
        'TEST 07 PASS: TET read-only authorization';


    -- TEST 08: Unrelated PM isolation.

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_pm2::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_pm2,
            'role', 'authenticated'
        )::text,
        true
    );


    IF private.can_download_attachment_object(

        'project-attachments',
        v_path

    ) IS DISTINCT FROM false

    THEN

        RAISE EXCEPTION
            'TEST 08 FAIL: Unrelated PM access';

    END IF;

    RAISE NOTICE
        'TEST 08 PASS: Cross-project isolation';


    -- Restore original PM.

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


    -- TEST 09: Stale attachment snapshot protection.

    v_blocked := false;

    BEGIN

        PERFORM public.update_attachment_description(

            v_project,
            v_attachment,
            'Stale update',
            v_token,
            NULL

        );

    EXCEPTION

        WHEN SQLSTATE '40001' THEN
            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 09 FAIL: Stale update accepted';

    END IF;

    RAISE NOTICE
        'TEST 09 PASS: Snapshot protection';


    -- TEST 10: Controlled soft deletion.

    v_result :=
        public.get_attachment_details(v_attachment);


    PERFORM public.delete_attachment(

        v_project,

        v_attachment,

        v_result ->> 'snapshot_token',

        'Attachment verification deletion'

    );


    IF private.can_download_attachment_object(

        'project-attachments',
        v_path

    ) IS DISTINCT FROM false

    OR NOT EXISTS (

        SELECT 1

        FROM public.attachments

        WHERE id = v_attachment

          AND is_deleted

    )

    OR NOT EXISTS (

        SELECT 1

        FROM storage.objects

        WHERE bucket_id = 'project-attachments'

          AND name = v_path

    )

    THEN

        RAISE EXCEPTION
            'TEST 10 FAIL: Attachment soft deletion';

    END IF;

    RAISE NOTICE
        'TEST 10 PASS: Soft deletion and file preservation';


    -- TEST 11: Cancellation and expiration.

    v_result := public.prepare_attachment_upload(

        v_project,
        NULL,
        'cancelled.pdf',
        'application/pdf',
        1024,
        NULL

    );


    v_upload := (v_result ->> 'upload_id')::uuid;

    v_path := v_result ->> 'storage_path';


    PERFORM public.cancel_attachment_upload(
        v_upload
    );


    IF private.can_upload_attachment_object(

        'project-attachments',
        v_path

    ) IS DISTINCT FROM false

    THEN

        RAISE EXCEPTION
            'TEST 11 FAIL: Cancelled upload authorized';

    END IF;


    v_result := public.prepare_attachment_upload(

        v_project,
        NULL,
        'expired.pdf',
        'application/pdf',
        1024,
        NULL

    );


    UPDATE private.attachment_upload_reservations

    SET

        created_at = clock_timestamp()
            - interval '60 minutes',

        expires_at = clock_timestamp()
            - interval '30 minutes'

    WHERE id = (v_result ->> 'upload_id')::uuid;


    IF private.can_upload_attachment_object(

        'project-attachments',

        v_result ->> 'storage_path'

    ) IS DISTINCT FROM false

    THEN

        RAISE EXCEPTION
            'TEST 11 FAIL: Expired upload authorized';

    END IF;

    RAISE NOTICE
        'TEST 11 PASS: Cancellation and expiration';


    -- TEST 12: Attachment Audit History.

    IF NOT EXISTS (

        SELECT 1

        FROM public.audit_logs

        WHERE project_id = v_project

          AND entity_id = v_attachment

          AND entity_type::text = 'attachment'

          AND action_type::text = 'attachment_added'

    )

    OR NOT EXISTS (

        SELECT 1

        FROM public.audit_logs

        WHERE project_id = v_project

          AND entity_id = v_attachment

          AND entity_type::text = 'attachment'

          AND action_type::text = 'attachment_removed'

    )

    THEN

        RAISE EXCEPTION
            'TEST 12 FAIL: Attachment Audit History';

    END IF;


    RAISE NOTICE
        'TEST 12 PASS: Attachment Audit History';


    -- Save identifiers for authenticated role checks.

    PERFORM set_config(
        'pms.test_pm', v_pm::text, true
    );

    PERFORM set_config(
        'pms.test_project', v_project::text, true
    );

END;
$test$;


-- TEST 13: Actual authenticated execution privileges.

SET LOCAL ROLE authenticated;

DO $permissions$
DECLARE

    v_result jsonb;

    v_blocked boolean := false;

BEGIN

    v_result := public.list_attachments(

        current_setting('pms.test_project')::uuid

    );


    IF (v_result ->> 'total_count')::integer
        IS DISTINCT FROM 0
    THEN

        RAISE EXCEPTION
            'TEST 13 FAIL: Authenticated attachment listing';

    END IF;


    BEGIN

        PERFORM 1 FROM public.attachments;

    EXCEPTION

        WHEN SQLSTATE '42501' THEN
            v_blocked := true;

    END;


    IF NOT v_blocked THEN

        RAISE EXCEPTION
            'TEST 13 FAIL: Direct attachment access';

    END IF;


    RAISE NOTICE
        'TEST 13 PASS: Authenticated RPC permissions';

END;
$permissions$;

RESET ROLE;

SET CONSTRAINTS ALL IMMEDIATE;


DO $final$
BEGIN

    RAISE NOTICE
        '========================================';

    RAISE NOTICE
        'ALL 13 ATTACHMENT AUTHORIZATION CHECKS PASSED';

    RAISE NOTICE
        '========================================';

END;
$final$;

ROLLBACK;

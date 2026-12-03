
DO $verification$
DECLARE

    v_count integer;

    v_signature text;

    v_function regprocedure;

BEGIN

    -- CHECK 01: Migration alignment.

    SELECT count(*)
    INTO v_count
    FROM supabase_migrations.schema_migrations;

    IF v_count <> 70 THEN
        RAISE EXCEPTION
            'Expected 70 migrations, found %', v_count;
    END IF;

    RAISE NOTICE
        'CHECK 01 PASS: 70 applied migrations';


    -- CHECK 02: Public application tables.

    SELECT count(*)
    INTO v_count
    FROM pg_class c
    JOIN pg_namespace n
        ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind IN ('r', 'p');

    IF v_count <> 15 THEN
        RAISE EXCEPTION
            'Expected 15 public tables, found %', v_count;
    END IF;

    RAISE NOTICE
        'CHECK 02 PASS: 15 public application tables';


    -- CHECK 03: All public tables protected by RLS.

    IF EXISTS (

        SELECT 1
        FROM pg_class c
        JOIN pg_namespace n
            ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relkind IN ('r', 'p')
          AND NOT c.relrowsecurity

    ) THEN

        RAISE EXCEPTION
            'Public table without RLS detected';

    END IF;

    RAISE NOTICE
        'CHECK 03 PASS: All public tables protected by RLS';


    -- CHECK 04: Authenticated RPC execution boundary.

    SELECT count(*)
    INTO v_count
    FROM pg_proc p
    JOIN pg_namespace n
        ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.prokind = 'f'
      AND p.prosecdef
      AND NOT EXISTS (

          SELECT 1
          FROM pg_depend d
          WHERE d.classid = 'pg_proc'::regclass
            AND d.objid = p.oid
            AND d.refclassid = 'pg_extension'::regclass
            AND d.deptype = 'e'

      )
      AND has_function_privilege(
          'authenticated', p.oid, 'EXECUTE'
      );

    IF v_count <> 61 THEN

        RAISE EXCEPTION
            'Expected 61 authorized RPCs, found %',
            v_count;

    END IF;

    RAISE NOTICE
        'CHECK 04 PASS: 61 authenticated public RPCs';


    -- CHECK 05: Anonymous RPC isolation.

    IF EXISTS (

        SELECT 1
        FROM pg_proc p
        JOIN pg_namespace n
            ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
          AND p.prokind = 'f'
          AND p.prosecdef
          AND NOT EXISTS (

              SELECT 1
              FROM pg_depend d
              WHERE d.classid = 'pg_proc'::regclass
                AND d.objid = p.oid
                AND d.refclassid = 'pg_extension'::regclass
                AND d.deptype = 'e'

          )
          AND has_function_privilege(
              'anon', p.oid, 'EXECUTE'
          )

    ) THEN

        RAISE EXCEPTION
            'Anonymous access to protected RPC detected';

    END IF;

    RAISE NOTICE
        'CHECK 05 PASS: Anonymous RPC isolation';


    -- CHECK 06: Secure search paths.

    IF EXISTS (

        SELECT 1
        FROM pg_proc p
        JOIN pg_namespace n
            ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
          AND p.prosecdef
          AND has_function_privilege(
              'authenticated', p.oid, 'EXECUTE'
          )
          AND NOT EXISTS (

              SELECT 1
              FROM pg_depend d
              WHERE d.classid = 'pg_proc'::regclass
                AND d.objid = p.oid
                AND d.refclassid = 'pg_extension'::regclass
                AND d.deptype = 'e'

          )
          AND NOT EXISTS (

              SELECT 1
              FROM unnest(
                  coalesce(
                      p.proconfig,
                      array[]::text[]
                  )
              ) AS config(setting)
              WHERE config.setting IN (
                  'search_path=""',
                  'search_path='
              )

          )

    ) THEN

        RAISE EXCEPTION
            'Authorized RPC with unsafe search path';

    END IF;

    RAISE NOTICE
        'CHECK 06 PASS: Secure RPC search paths';


    -- CHECK 07: Private schema isolation.

    IF has_schema_privilege(
        'authenticated', 'private', 'USAGE'
    )
    OR has_schema_privilege(
        'anon', 'private', 'USAGE'
    )
    OR has_schema_privilege(
        'authenticated', 'private', 'CREATE'
    )
    OR has_schema_privilege(
        'anon', 'private', 'CREATE'
    )
    THEN

        RAISE EXCEPTION
            'Private schema exposure detected';

    END IF;

    RAISE NOTICE
        'CHECK 07 PASS: Private schema isolation';


    -- CHECK 08: Protected tables remain RPC-only.

    FOREACH v_signature IN ARRAY ARRAY[

        'public.audit_logs',
        'public.project_reports',
        'public.attachments',
        'private.attachment_upload_reservations'

    ]
    LOOP

        IF has_table_privilege(

            'authenticated',
            v_signature,
            'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'

        )
        OR has_any_column_privilege(

            'authenticated',
            v_signature,
            'SELECT,INSERT,UPDATE,REFERENCES'

        )
        OR has_table_privilege(

            'anon',
            v_signature,
            'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'

        )
        OR has_any_column_privilege(

            'anon',
            v_signature,
            'SELECT,INSERT,UPDATE,REFERENCES'

        )
        THEN

            RAISE EXCEPTION
                'Unexpected direct access: %',
                v_signature;

        END IF;

    END LOOP;

    RAISE NOTICE
        'CHECK 08 PASS: Protected table privileges';


    -- CHECK 09: Legacy deletion overloads remain blocked.

    IF EXISTS (

        SELECT 1
        FROM pg_proc p
        JOIN pg_namespace n
            ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
          AND (

              (
                  p.proname = 'delete_project'
                  AND p.pronargs <> 4
              )

              OR

              (
                  p.proname = 'delete_activity'
                  AND p.pronargs <> 5
              )

          )
          AND (

              has_function_privilege(
                  'authenticated', p.oid, 'EXECUTE'
              )

              OR has_function_privilege(
                  'anon', p.oid, 'EXECUTE'
              )

          )

    ) THEN

        RAISE EXCEPTION
            'Legacy deletion RPC exposed';

    END IF;

    RAISE NOTICE
        'CHECK 09 PASS: Legacy deletion RPC isolation';


    -- CHECK 10: Private attachment bucket.

    IF NOT EXISTS (

        SELECT 1
        FROM storage.buckets
        WHERE id = 'project-attachments'
          AND NOT public
          AND file_size_limit = 26214400
          AND cardinality(allowed_mime_types) = 12

    ) THEN

        RAISE EXCEPTION
            'Invalid attachment bucket configuration';

    END IF;

    RAISE NOTICE
        'CHECK 10 PASS: Private attachment bucket';


    -- CHECK 11: Storage RLS and attachment policies.

    IF NOT EXISTS (

        SELECT 1
        FROM pg_class c
        JOIN pg_namespace n
            ON n.oid = c.relnamespace
        WHERE n.nspname = 'storage'
          AND c.relname = 'objects'
          AND c.relrowsecurity

    ) THEN

        RAISE EXCEPTION
            'Storage object RLS disabled';

    END IF;


    SELECT count(*)
    INTO v_count
    FROM pg_policies
    WHERE schemaname = 'storage'
      AND tablename = 'objects'
      AND policyname IN (

          'pms_attachment_insert_allow',
          'pms_attachment_insert_guard',
          'pms_attachment_select_allow',
          'pms_attachment_select_guard',
          'pms_attachment_update_guard',
          'pms_attachment_delete_guard',
          'pms_attachment_anonymous_guard'

      );

    IF v_count <> 7 THEN

        RAISE EXCEPTION
            'Expected seven attachment policies, found %',
            v_count;

    END IF;

    RAISE NOTICE
        'CHECK 11 PASS: Storage RLS and seven policies';


    -- CHECK 12: Attachment policy helper permissions.

    FOREACH v_signature IN ARRAY ARRAY[

        'private.can_upload_attachment_object(text,text)',
        'private.can_download_attachment_object(text,text)'

    ]
    LOOP

        v_function := to_regprocedure(v_signature);

        IF v_function IS NULL THEN

            RAISE EXCEPTION
                'Missing Storage authorization helper: %',
                v_signature;

        END IF;

        IF NOT has_function_privilege(
            'authenticated', v_function, 'EXECUTE'
        )
        OR has_function_privilege(
            'anon', v_function, 'EXECUTE'
        )
        THEN

            RAISE EXCEPTION
                'Invalid Storage helper privileges: %',
                v_signature;

        END IF;

    END LOOP;

    RAISE NOTICE
        'CHECK 12 PASS: Storage authorization helpers';


    RAISE NOTICE
        '============================================';

    RAISE NOTICE
        'ALL 12 CONSOLIDATED SECURITY CHECKS PASSED';

    RAISE NOTICE
        '============================================';

END;
$verification$;

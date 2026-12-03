
DO $security$
DECLARE
    v_table_count integer;
    v_unprotected_tables integer;
    v_rpc_count integer;
    v_anonymous_rpc_count integer;
    v_storage_policy_count integer;
BEGIN

    -- CHECK 01: Public application tables.

    SELECT count(*)
    INTO v_table_count
    FROM pg_class c
    JOIN pg_namespace n
        ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind IN ('r', 'p');

    IF v_table_count <> 15 THEN
        RAISE EXCEPTION
            'CHECK 01 FAIL: Expected 15 tables, found %',
            v_table_count;
    END IF;

    RAISE NOTICE
        'CHECK 01 PASS: 15 public application tables';


    -- CHECK 02: Row-Level Security coverage.

    SELECT count(*)
    INTO v_unprotected_tables
    FROM pg_class c
    JOIN pg_namespace n
        ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind IN ('r', 'p')
      AND NOT c.relrowsecurity;

    IF v_unprotected_tables <> 0 THEN
        RAISE EXCEPTION
            'CHECK 02 FAIL: Unprotected public tables';
    END IF;

    RAISE NOTICE
        'CHECK 02 PASS: Complete public table RLS coverage';


    -- CHECK 03: Authenticated RPC count.

    SELECT count(*)
    INTO v_rpc_count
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
          'authenticated',
          p.oid,
          'EXECUTE'
      );

    IF v_rpc_count <> 61 THEN
        RAISE EXCEPTION
            'CHECK 03 FAIL: Expected 61 RPCs, found %',
            v_rpc_count;
    END IF;

    RAISE NOTICE
        'CHECK 03 PASS: 61 authenticated public RPCs';


    -- CHECK 04: Anonymous RPC restrictions.

    SELECT count(*)
    INTO v_anonymous_rpc_count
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
          'anon',
          p.oid,
          'EXECUTE'
      );

    IF v_anonymous_rpc_count <> 0 THEN
        RAISE EXCEPTION
            'CHECK 04 FAIL: Anonymous security definer access';
    END IF;

    RAISE NOTICE
        'CHECK 04 PASS: Anonymous RPC restrictions';


    -- CHECK 05: Hardened RPC search paths.

    IF EXISTS (
        SELECT 1
        FROM pg_proc p
        JOIN pg_namespace n
            ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
          AND p.prokind = 'f'
          AND p.prosecdef
          AND has_function_privilege(
              'authenticated',
              p.oid,
              'EXECUTE'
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
                      ARRAY[]::text[]
                  )
              ) AS config(setting)
              WHERE config.setting IN (
                  'search_path=""',
                  'search_path='
              )
          )
    ) THEN
        RAISE EXCEPTION
            'CHECK 05 FAIL: Unsafe RPC search path';
    END IF;

    RAISE NOTICE
        'CHECK 05 PASS: Hardened RPC search paths';


    -- CHECK 06: Private schema isolation.

    IF has_schema_privilege(
        'authenticated',
        'private',
        'USAGE'
    )
    OR has_schema_privilege(
        'anon',
        'private',
        'USAGE'
    )
    OR has_schema_privilege(
        'authenticated',
        'private',
        'CREATE'
    ) THEN
        RAISE EXCEPTION
            'CHECK 06 FAIL: Private schema exposure';
    END IF;

    RAISE NOTICE
        'CHECK 06 PASS: Private schema isolation';


    -- CHECK 07: No direct application mutations.

    IF EXISTS (
        SELECT 1
        FROM pg_class c
        JOIN pg_namespace n
            ON n.oid = c.relnamespace
        CROSS JOIN (
            VALUES ('authenticated'), ('anon')
        ) AS roles(role_name)
        WHERE n.nspname = 'public'
          AND c.relkind IN ('r', 'p')
          AND (
              has_table_privilege(
                  roles.role_name,
                  c.oid,
                  'INSERT, UPDATE, DELETE, TRUNCATE'
              )
              OR has_any_column_privilege(
                  roles.role_name,
                  c.oid,
                  'INSERT, UPDATE'
              )
          )
    ) THEN
        RAISE EXCEPTION
            'CHECK 07 FAIL: Unexpected direct table mutation grants';
    END IF;

    RAISE NOTICE
        'CHECK 07 PASS: Controlled mutation boundary';


    -- CHECK 08: Sensitive table isolation.

    IF EXISTS (
        SELECT 1
        FROM pg_class c
        JOIN pg_namespace n
            ON n.oid = c.relnamespace
        CROSS JOIN (
            VALUES ('authenticated'), ('anon')
        ) AS roles(role_name)
        WHERE n.nspname = 'public'
          AND c.relname IN (
              'audit_logs',
              'project_reports',
              'attachments'
          )
          AND (
              has_table_privilege(
                  roles.role_name,
                  c.oid,
                  'SELECT, INSERT, UPDATE, DELETE, TRUNCATE'
              )
              OR has_any_column_privilege(
                  roles.role_name,
                  c.oid,
                  'SELECT, INSERT, UPDATE, REFERENCES'
              )
          )
    ) THEN
        RAISE EXCEPTION
            'CHECK 08 FAIL: Sensitive table exposure';
    END IF;

    RAISE NOTICE
        'CHECK 08 PASS: Sensitive table isolation';


    -- CHECK 09: Legacy deletion overloads.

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
              OR (
                  p.proname = 'delete_activity'
                  AND p.pronargs <> 5
              )
          )
          AND (
              has_function_privilege(
                  'authenticated',
                  p.oid,
                  'EXECUTE'
              )
              OR has_function_privilege(
                  'anon',
                  p.oid,
                  'EXECUTE'
              )
          )
    ) THEN
        RAISE EXCEPTION
            'CHECK 09 FAIL: Legacy deletion RPC exposed';
    END IF;

    RAISE NOTICE
        'CHECK 09 PASS: Legacy deletion overloads restricted';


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
            'CHECK 10 FAIL: Attachment bucket configuration';
    END IF;

    RAISE NOTICE
        'CHECK 10 PASS: Private attachment bucket';


    -- CHECK 11: Storage RLS policies.

    SELECT count(*)
    INTO v_storage_policy_count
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

    IF v_storage_policy_count <> 7 THEN
        RAISE EXCEPTION
            'CHECK 11 FAIL: Storage policies incomplete';
    END IF;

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
            'CHECK 11 FAIL: Storage RLS disabled';
    END IF;

    RAISE NOTICE
        'CHECK 11 PASS: Storage authorization policies';


    -- CHECK 12: Internal reservation protection.

    IF has_table_privilege(
        'authenticated',
        'private.attachment_upload_reservations',
        'SELECT, INSERT, UPDATE, DELETE, TRUNCATE'
    )
    OR has_table_privilege(
        'anon',
        'private.attachment_upload_reservations',
        'SELECT, INSERT, UPDATE, DELETE, TRUNCATE'
    ) THEN
        RAISE EXCEPTION
            'CHECK 12 FAIL: Upload reservation exposure';
    END IF;

    RAISE NOTICE
        'CHECK 12 PASS: Internal upload reservation protection';


    RAISE NOTICE
        '============================================';

    RAISE NOTICE
        'ALL 12 CONSOLIDATED SECURITY CHECKS PASSED';

    RAISE NOTICE
        '============================================';

END;
$security$;

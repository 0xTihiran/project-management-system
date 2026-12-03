
import { createClient } from '@supabase/supabase-js';
import { randomUUID } from 'node:crypto';
import assert from 'node:assert/strict';

const url = 'http://127.0.0.1:54321';

const key = process.env.PMS_TEST_ANON_KEY;

const bucket = 'project-attachments';

const pmEmail = 'pm.test@example.com';
const tetEmail = 'tet.test@example.com';
const pm2Email = 'pm2.test@example.com';

if (
  !key ||
  !process.env.PMS_TEST_PM_PASSWORD ||
  !process.env.PMS_TEST_TET_PASSWORD ||
  !process.env.PMS_TEST_PM2_PASSWORD
) {
  throw new Error(
    'Required local verification credentials are missing.'
  );
}

function newClient() {
  return createClient(url, key, {
    auth: {
      persistSession: false,
      autoRefreshToken: false,
      detectSessionInUrl: false,
    },
  });
}

const pm = newClient();
const tet = newClient();
const pm2 = newClient();
const anonymous = newClient();

let projectId;
let attachmentId;
let uploadId;
let storagePath;

let passed = 0;

function pass(message) {
  passed += 1;
  console.log(`CHECK ${passed} PASS: ${message}`);
}

async function rpc(client, name, args = {}) {
  const { data, error } = await client.rpc(name, args);

  if (error) {
    throw new Error(
      `${name}: ${error.code ?? ''} ${error.message}`
    );
  }

  return data;
}

async function signIn(client, email, password) {
  const { data, error } =
    await client.auth.signInWithPassword({
      email,
      password,
    });

  if (error) throw error;

  assert.ok(data.user?.id);
  assert.ok(data.session?.access_token);

  return data.user;
}

async function expectRpcDenied(
  client,
  name,
  args = {}
) {
  const { error } = await client.rpc(name, args);

  assert.ok(
    error,
    `Unexpected authorization success: ${name}`
  );

  assert.equal(
    error.code,
    '42501',
    `Unexpected denial code: ${error.message}`
  );
}

async function expectStorageDenied(operation) {
  const { error } = await operation;

  assert.ok(
    error,
    'Unauthorized Storage operation succeeded'
  );

  const status = Number(
    error.statusCode ?? error.status
  );

  assert.ok(
    [400, 401, 403, 404].includes(status),
    `Unexpected Storage error: ${error.message}`
  );
}

function localDate() {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Colombo',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).formatToParts(new Date());

  const values = Object.fromEntries(
    parts.map(({ type, value }) => [type, value])
  );

  return `${values.year}-${values.month}-${values.day}`;
}

const content = Buffer.from(
  'PMS local authorization verification.\n',
  'utf8'
);

const fileName = 'authorization-verification.txt';

try {
  // CHECK 01: Real authentication.

  await signIn(
    pm,
    pmEmail,
    process.env.PMS_TEST_PM_PASSWORD
  );

  const tetUser = await signIn(
    tet,
    tetEmail,
    process.env.PMS_TEST_TET_PASSWORD
  );

  await signIn(
    pm2,
    pm2Email,
    process.env.PMS_TEST_PM2_PASSWORD
  );

  pass('Real PM and TET authentication');


  // CHECK 02: Create a local verification project.

  const today = localDate();

  const future = new Date(
    `${today}T00:00:00Z`
  );

  future.setUTCDate(future.getUTCDate() + 30);

  projectId = await rpc(pm, 'create_project', {
    p_payload: {
      project: {
        project_code: `AUTH-${randomUUID()}`,
        name: 'Local Authorization Verification',
        description: 'Local integration test fixture',
        planned_start_date: today,
        planned_completion_date:
          future.toISOString().slice(0, 10),
      },
      team_members: [
        { user_id: tetUser.id },
      ],
    },
  });

  assert.ok(projectId);

  console.log(`Verification project: ${projectId}`);

  pass('Authenticated project creation');


  // CHECK 03: Authorized project reads.

  await rpc(pm, 'get_project_details', {
    p_project_id: projectId,
  });

  await rpc(tet, 'get_project_details', {
    p_project_id: projectId,
  });

  await expectRpcDenied(
    pm2,
    'get_project_details',
    { p_project_id: projectId }
  );

  pass('Project-level HTTP authorization');


  // CHECK 04: TET cannot reserve uploads.

  const uploadArguments = {
    p_project_id: projectId,
    p_activity_id: null,
    p_file_name: fileName,
    p_mime_type: 'text/plain',
    p_file_size_bytes: content.length,
    p_description: 'HTTP verification attachment',
  };

  await expectRpcDenied(
    tet,
    'prepare_attachment_upload',
    uploadArguments
  );

  pass('TET upload reservation denied');


  // CHECK 05: PM upload reservation.

  const reservation = await rpc(
    pm,
    'prepare_attachment_upload',
    uploadArguments
  );

  uploadId = reservation.upload_id;
  storagePath = reservation.storage_path;

  assert.equal(
    reservation.storage_bucket,
    bucket
  );

  assert.ok(storagePath);

  console.log(`Verification upload: ${uploadId}`);
  console.log(`Storage path: ${storagePath}`);

  pass('Authorized upload reservation');


  // CHECK 06: Unreserved upload denied.

  await expectStorageDenied(
    pm.storage.from(bucket).upload(
      `${projectId}/general/${randomUUID()}`,
      content,
      {
        contentType: 'text/plain',
        upsert: false,
      }
    )
  );

  pass('Unreserved Storage upload denied');


  // CHECK 07: Reservation cannot be used by TET.

  await expectStorageDenied(
    tet.storage.from(bucket).upload(
      storagePath,
      content,
      {
        contentType: 'text/plain',
        upsert: false,
      }
    )
  );

  pass('Upload reservation ownership enforced');


  // CHECK 08: Actual binary upload.

  const { error: uploadError } =
    await pm.storage.from(bucket).upload(
      storagePath,
      content,
      {
        contentType: 'text/plain',
        upsert: false,
      }
    );

  if (uploadError) throw uploadError;

  pass('Actual private Storage upload');


  // CHECK 09: Unregistered file cannot be downloaded.

  await expectStorageDenied(
    pm.storage.from(bucket).download(storagePath)
  );

  pass('Unregistered file remains inaccessible');


  // CHECK 10: Finalize attachment registration.

  const attachment = await rpc(
    pm,
    'finalize_attachment_upload',
    { p_upload_id: uploadId }
  );

  attachmentId = attachment.attachment_id;

  assert.equal(attachmentId, uploadId);
  assert.equal(
    Number(attachment.file_size_bytes),
    content.length
  );

  pass('Actual uploaded file registered');


  // CHECK 11: PM and TET download exact file bytes.

  for (const client of [pm, tet]) {
    const { data, error } =
      await client.storage
        .from(bucket)
        .download(storagePath);

    if (error) throw error;

    const downloaded = Buffer.from(
      await data.arrayBuffer()
    );

    assert.ok(
      downloaded.equals(content),
      'Downloaded file content mismatch'
    );
  }

  pass('Authorized PM and TET binary downloads');


  // CHECK 12: Unauthorized file downloads denied.

  await expectStorageDenied(
    pm2.storage.from(bucket).download(storagePath)
  );

  await expectStorageDenied(
    anonymous.storage
      .from(bucket)
      .download(storagePath)
  );

  pass('Unrelated and anonymous downloads denied');


  // CHECK 13: Registered file cannot be overwritten.

  await expectStorageDenied(
    pm.storage.from(bucket).upload(
      storagePath,
      Buffer.from('Unauthorized replacement'),
      {
        contentType: 'text/plain',
        upsert: true,
      }
    )
  );

  pass('Registered file overwrite denied');


  // CHECK 14: Controlled attachment deletion.

  const details = await rpc(
    pm,
    'get_attachment_details',
    { p_attachment_id: attachmentId }
  );

  await expectRpcDenied(
    tet,
    'delete_attachment',
    {
      p_project_id: projectId,
      p_attachment_id: attachmentId,
      p_snapshot_token: details.snapshot_token,
      p_reason: 'Unauthorized deletion attempt',
    }
  );

  await rpc(pm, 'delete_attachment', {
    p_project_id: projectId,
    p_attachment_id: attachmentId,
    p_snapshot_token: details.snapshot_token,
    p_reason: 'Local HTTP verification cleanup',
  });

  await expectStorageDenied(
    pm.storage.from(bucket).download(storagePath)
  );

  await expectStorageDenied(
    tet.storage.from(bucket).download(storagePath)
  );

  pass('Soft deletion revokes file access');


  // CHECK 15: Attachment Audit History.

  const history = await rpc(
    pm,
    'list_audit_history',
    {
      p_project_id: projectId,
      p_entity_type: 'attachment',
      p_entity_id: attachmentId,
    }
  );

  assert.ok(
    history.entries.some(
      entry =>
        entry.action_type === 'attachment_added'
    )
  );

  assert.ok(
    history.entries.some(
      entry =>
        entry.action_type === 'attachment_removed'
    )
  );

  pass('Attachment Audit History through HTTP');

} catch (error) {
  console.error('VERIFICATION FAILED:', error);
  process.exitCode = 1;

} finally {
  // Preserve the system's normal soft-deletion
  // and Audit History requirements.

  try {
    if (uploadId && !attachmentId) {
      await rpc(pm, 'cancel_attachment_upload', {
        p_upload_id: uploadId,
      });
    }
  } catch (error) {
    console.error('Upload cleanup:', error.message);
    process.exitCode = 1;
  }

  try {
    if (projectId) {
      const details = await rpc(
        pm,
        'get_project_details',
        { p_project_id: projectId }
      );

      const preview = await rpc(
        pm,
        'preview_deletion',
        {
          p_project_id: projectId,
          p_activity_id: null,
        }
      );

      await rpc(pm, 'delete_project', {
        p_project_id: projectId,
        p_expected_updated_at:
          details.project.updated_at,
        p_reason: 'Local authorization verification cleanup',
        p_snapshot_token: preview.snapshot_token,
      });

      console.log(
        'Verification project soft-deleted.'
      );
    }
  } catch (error) {
    console.error('Project cleanup:', error.message);
    process.exitCode = 1;
  }

  await Promise.allSettled(
    [pm, tet, pm2].map(
      client => client.auth.signOut({
        scope: 'local',
      })
    )
  );
}

if (passed === 15 && !process.exitCode) {
  console.log(
    '============================================'
  );

  console.log(
    'ALL 15 HTTP AND STORAGE CHECKS PASSED'
  );

  console.log(
    '============================================'
  );
}

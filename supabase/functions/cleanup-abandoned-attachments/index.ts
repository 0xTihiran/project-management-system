import { createClient } from "npm:@supabase/supabase-js@2";

function reply(body: unknown, status = 200) {
  return Response.json(body, { status, headers: { "Cache-Control": "no-store" } });
}

Deno.serve(async (request) => {
  if (request.method !== "POST") return reply({ error: "Method not allowed" }, 405);
  const secret = Deno.env.get("ATTACHMENT_CLEANUP_SECRET");
  const supplied = request.headers.get("x-cleanup-secret") ?? "";
  if (!secret || secret.length < 32) return reply({ error: "Cleanup not configured" }, 503);
  const encoder = new TextEncoder();
  const a = new Uint8Array(await crypto.subtle.digest("SHA-256", encoder.encode(secret)));
  const b = new Uint8Array(await crypto.subtle.digest("SHA-256", encoder.encode(supplied)));
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a[i] ^ b[i];
  if (diff !== 0) return reply({ error: "Unauthorized" }, 403);
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !key) return reply({ error: "Server configuration unavailable" }, 503);
  try {
    const client = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
    const { data, error } = await client.rpc("claim_abandoned_attachment_uploads", { p_limit: 50 });
    if (error) return reply({ error: "Cleanup claim failed" }, 500);
    let removed = 0;
    let failed = 0;
    for (const row of data ?? []) {
      const { error: removalError } = await client.storage.from("project-attachments").remove([row.storage_path]);
      if (removalError) failed++;
      else removed++;
    }
    return reply({ claimed: data?.length ?? 0, removed, failed }, failed ? 502 : 200);
  } catch {
    return reply({ error: "Cleanup interrupted; retry permitted" }, 500);
  }
});

import AuditTimeline from '@/features/audit/components/AuditTimeline';
import { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { z } from 'zod';
import { useAuth } from '@/features/auth/hooks/useAuth';
import { supabase } from '@/lib/supabase/client';
import { executeRpc } from '@/lib/supabase/rpc';
import { getErrorMessage } from '@/lib/supabase/errors';
const entry = z.object({audit_id:z.string(),project_id:z.string(),project_name:z.string(),entity_type:z.string(),entity_name:z.string().nullable(),hierarchy_path:z.string().nullable(),action_type:z.string(),changed_fields:z.array(z.string()),reason:z.string().nullable(),performed_by_name:z.string().nullable(),performed_by_role:z.string().nullable(),performed_at:z.string(),project_is_deleted:z.boolean(),is_immutable:z.literal(true)});
const response = z.object({entries:z.array(entry),total_count:z.number(),offset:z.number(),has_more:z.boolean()});
const limit=24;
export default function ProjectAuditHistory({id}:{id:string}) {
 const {profile}=useAuth();
 const [offset,setOffset]=useState(0);

 const q=useQuery({queryKey:['project-audit-history',profile?.id,id,offset],enabled:!!profile?.id,queryFn:()=>executeRpc(supabase.rpc('list_audit_history',{p_project_id:id,p_limit:limit,p_offset:offset,p_include_deleted_projects:false}),response)});
 const button='rounded-lg border bg-card px-3 py-1.5 text-sm hover:bg-muted disabled:opacity-50';
 const d=q.data;
 return <section className="space-y-2 rounded-lg border bg-card p-3"><header className="flex flex-wrap items-center justify-between gap-2"><div><h2 className="text-base font-semibold">Project audit history</h2><p className="text-sm text-muted-foreground">Read-only · Sri Lanka time</p></div><button className={button} disabled={q.isFetching} onClick={()=>{void q.refetch();}}>Refresh</button></header>{q.isPending?<p role="status">Loading audit history…</p>:q.isError?<p role="alert">{getErrorMessage(q.error)}</p>:d&&<><p className="text-sm text-muted-foreground">{d.total_count} records</p>{d.entries.length===0?<p>No audit records found.</p>:<AuditTimeline entries={d.entries.filter(e=>e.project_id===id)} showProject={false}/>}<footer className="flex flex-wrap gap-2"><button className={button} disabled={!offset||q.isFetching} onClick={()=>{setOffset(v=>Math.max(0,v-limit));}}>Previous</button><button className={button} disabled={!d.has_more||q.isFetching} onClick={()=>{setOffset(v=>v+limit);}}>Next</button></footer></>}</section>;
}

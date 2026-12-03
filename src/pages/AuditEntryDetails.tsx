import { useQuery } from '@tanstack/react-query';
import { z } from 'zod';
import { useAuth } from '@/features/auth/hooks/useAuth';
import { supabase } from '@/lib/supabase/client';
import { executeRpc } from '@/lib/supabase/rpc';
import { getErrorMessage } from '@/lib/supabase/errors';

const schema = z.object({audit_id:z.string(),project_name:z.string(),entity_type:z.string(),entity_id:z.string().nullable(),entity_name:z.string().nullable(),hierarchy_path:z.string().nullable(),action_type:z.string(),reason:z.string().nullable(),performed_by_name:z.string().nullable(),performed_by_role:z.string().nullable(),performed_at:z.string(),project_is_deleted:z.boolean(),is_immutable:z.literal(true),before_data:z.unknown(),after_data:z.unknown(),original_planned_dates:z.unknown(),field_changes:z.array(z.object({field:z.string(),before:z.unknown(),after:z.unknown(),before_exists:z.boolean(),after_exists:z.boolean()}))});
const label=(s:string)=>s.replaceAll('_',' ');
function Value({value,exists=true}:{value:unknown;exists?:boolean}){
 return <pre className="whitespace-pre-wrap break-all text-sm font-mono">{!exists?'Not present':value===null?'null':typeof value==='string'?JSON.stringify(value):JSON.stringify(value,null,2)??'Unavailable'}</pre>;
}
export default function AuditEntryDetails({auditId,onClose}:{auditId:string;onClose:()=>void}){
 const {profile}=useAuth();
 const query=useQuery({queryKey:['audit-entry',profile?.id,auditId],enabled:!!profile?.id,queryFn:()=>executeRpc(supabase.rpc('get_audit_entry',{p_audit_id:auditId}),schema)});
 const d=query.data;
 return <section className="rounded-xl border bg-card p-5 space-y-4" aria-label="Audit entry details">
 <div className="flex flex-wrap items-center justify-between gap-3"><h2 className="text-xl font-semibold">Audit entry details</h2><button type="button" className="rounded-lg border px-3 py-2 text-sm" onClick={onClose}>Close details</button></div>
 {query.isPending?<p role="status">Loading audit entry…</p>:query.isError?<div role="alert"><p>{getErrorMessage(query.error)}</p><button type="button" className="underline" onClick={()=>void query.refetch()}>Retry</button></div>:d&&<>
 <p className="font-semibold capitalize">{label(d.action_type)} · {d.project_name}</p>
 <p className="text-sm">{d.hierarchy_path??d.entity_name??label(d.entity_type)}{d.project_is_deleted?' · Deleted project':''}</p>
 <p className="text-sm text-muted-foreground">{d.performed_by_name??'Unknown actor'} · {label(d.performed_by_role??'Unknown role')} · {new Intl.DateTimeFormat('en-LK',{dateStyle:'medium',timeStyle:'short',timeZone:'Asia/Colombo'}).format(new Date(d.performed_at))}</p>
 <div><h3 className="font-medium">Recorded reason</h3><p className="whitespace-pre-wrap break-words text-sm">{d.reason??'No reason recorded'}</p></div>
 <h3 className="font-semibold">Changed fields ({d.field_changes.length})</h3>
 {d.field_changes.length===0?<p className="text-sm text-muted-foreground">No individual field changes recorded for this event.</p>:<div className="overflow-x-auto"><table className="w-full table-fixed text-left text-sm"><thead><tr className="bg-muted"><th className="w-1/4 p-3">Field</th><th className="p-3">Before</th><th className="p-3">After</th></tr></thead><tbody>{d.field_changes.map(c=><tr key={c.field} className="border-t align-top"><th scope="row" className="break-all p-3 font-medium">{label(c.field)}</th><td className="bg-red-500/5 p-3"><Value value={c.before} exists={c.before_exists}/></td><td className="bg-green-500/5 p-3"><Value value={c.after} exists={c.after_exists}/></td></tr>)}</tbody></table></div>}
 {([['Original planned dates',d.original_planned_dates],['Full before snapshot',d.before_data],['Full after snapshot',d.after_data]] as const).map(([name,value])=><details key={name} className="rounded-lg border p-3"><summary className="cursor-pointer font-medium">{name}</summary><div className="mt-3 max-h-96 overflow-auto"><Value value={value}/></div></details>)}
 <p className="break-all text-xs text-muted-foreground">Immutable audit record · {d.audit_id}</p>
 </>}
 </section>;
}

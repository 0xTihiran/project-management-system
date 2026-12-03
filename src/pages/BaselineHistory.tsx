import { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { Lock } from 'lucide-react';
import { z } from 'zod';
import { useAuth } from '@/features/auth/hooks/useAuth';
import { supabase } from '@/lib/supabase/client';
import { executeRpc } from '@/lib/supabase/rpc';
import { getErrorMessage } from '@/lib/supabase/errors';
import AuditEntryDetails from './AuditEntryDetails';

const schema = z.object({entries:z.array(z.object({audit_id:z.string(),project_name:z.string(),entity_name:z.string().nullable(),hierarchy_path:z.string().nullable(),performed_at:z.string(),performed_by_name:z.string().nullable(),project_is_deleted:z.boolean()})),total_count:z.number(),has_more:z.boolean()});
const detailSchema = z.object({original_planned_dates:z.record(z.string(),z.unknown()).nullable(),after_data:z.object({date_type:z.string(),planned_date:z.string(),activity_id:z.string().nullable()}).nullable()});
const button = 'rounded-lg border px-3 py-2 text-sm hover:bg-muted disabled:opacity-50';
function BaselineDate({id}:{id:string}) {
 const {profile}=useAuth();
 const query=useQuery({queryKey:['baseline-date',profile?.id,id],enabled:!!profile?.id,queryFn:()=>executeRpc(supabase.rpc('get_audit_entry',{p_audit_id:id}),detailSchema)});
 if(query.isPending)return <span>Loading date…</span>;
 if(query.isError)return <button type="button" className={button} onClick={()=>void query.refetch()}>Date unavailable — retry</button>;
 const data=query.data?.after_data;
 return data?<div><span className="font-semibold tabular-nums">{data.planned_date}</span><p className="text-xs text-muted-foreground">{data.activity_id?'Activity':'Project'} · {data.date_type.replaceAll('_',' ')}</p></div>:<span>Not recorded</span>;
}
export default function BaselineHistory({projectId,includeDeleted}:{projectId:string;includeDeleted:boolean}) {
 const {profile}=useAuth();
 const [offset,setOffset]=useState(0);
 const [selected,setSelected]=useState<string|null>(null);
 const limit=12;
 const query=useQuery({queryKey:['baseline-history',profile?.id,projectId,includeDeleted,offset],enabled:!!profile?.id,queryFn:()=>executeRpc(supabase.rpc('list_audit_history',{p_project_id:projectId||undefined,p_include_deleted_projects:includeDeleted,p_entity_type:'baseline',p_action_type:'baseline_locked',p_limit:limit,p_offset:offset}),schema)});
 return <section className="space-y-4 rounded-xl border bg-card p-4">
 <h2 className="flex items-center gap-2 text-lg font-semibold"><Lock size={20}/>Original planned date history</h2>
 <p className="text-sm text-muted-foreground">Permanent baseline lock events. {projectId?'Selected project':'All authorized projects'}. {includeDeleted?'Includes authorized deleted projects.':'Active projects only.'} Dates are original calendar dates, not current forecasts.</p>
 {query.isPending?<p role="status">Loading baseline history…</p>:query.isError?<div role="alert"><p>{getErrorMessage(query.error)}</p><button type="button" className={button} onClick={()=>void query.refetch()}>Retry</button></div>:query.data&&<>
 <p className="text-sm text-muted-foreground">{query.data.total_count} recorded baseline locks</p>
 {query.data.entries.length===0?<p>No baseline lock events found.</p>:<div className="overflow-x-auto"><table className="w-full text-left text-sm"><thead><tr className="border-b"><th className="p-2">Project / entity</th><th className="p-2">Original planned date</th><th className="p-2">Locked by / at</th><th className="p-2">Details</th></tr></thead><tbody>{query.data.entries.map(e=><tr key={e.audit_id} className="border-b align-top"><td className="p-2"><p className="font-medium">{e.project_name}{e.project_is_deleted?' (deleted)':''}</p><p>{e.entity_name??'Baseline'}</p>{e.hierarchy_path&&<p className="text-xs text-muted-foreground">{e.hierarchy_path}</p>}</td><td className="p-2"><BaselineDate id={e.audit_id}/></td><td className="p-2">{e.performed_by_name??'Unknown actor'}<p className="text-xs text-muted-foreground">{new Intl.DateTimeFormat('en-LK',{dateStyle:'medium',timeStyle:'short',timeZone:'Asia/Colombo'}).format(new Date(e.performed_at))}</p></td><td className="p-2"><button type="button" className={button} onClick={()=>setSelected(e.audit_id)}>Inspect</button></td></tr>)}</tbody></table></div>}
 <div className="flex flex-wrap gap-2"><button type="button" className={button} disabled={!offset||query.isFetching} onClick={()=>{setOffset(v=>Math.max(0,v-limit));setSelected(null);}}>Previous</button><button type="button" className={button} disabled={!query.data.has_more||query.isFetching} onClick={()=>{setOffset(v=>v+limit);setSelected(null);}}>Next</button></div></>}
 {selected&&<AuditEntryDetails auditId={selected} onClose={()=>setSelected(null)}/>}
 <p className="text-xs text-muted-foreground">Read-only audit history. Custom planned-date field locks are recorded separately under custom field events.</p>
 </section>;
}

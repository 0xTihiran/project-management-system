import BaselineHistory from './BaselineHistory';
import HistoricalProjects from './HistoricalProjects';
import AuditEntryDetails from './AuditEntryDetails';
import { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { History, RefreshCw, ShieldCheck } from 'lucide-react';
import { z } from 'zod';
import { useAuth } from '@/features/auth/hooks/useAuth';
import { supabase } from '@/lib/supabase/client';
import { executeRpc } from '@/lib/supabase/rpc';
import { getErrorMessage } from '@/lib/supabase/errors';

const entry = z.object({audit_id:z.string(),project_id:z.string(),project_name:z.string(),entity_type:z.string(),entity_name:z.string().nullable(),hierarchy_path:z.string().nullable(),action_type:z.string(),changed_fields:z.array(z.string()),reason:z.string().nullable(),performed_by_name:z.string().nullable(),performed_by_role:z.string().nullable(),performed_at:z.string(),project_is_deleted:z.boolean(),is_immutable:z.literal(true)});
const entities = ['project','activity','baseline','team_member','reminder','attachment','custom_field','closure','report','dependency'];
const actions = ['project_created','project_updated','project_deleted','activity_created','activity_updated','activity_deleted','activity_moved','activity_reordered','baseline_locked','status_changed','actual_date_changed','progress_changed','team_member_assigned','team_member_removed','reminder_updated','attachment_added','attachment_removed','custom_field_updated','project_completed','closure_details_updated','report_generated','dependency_created','dependency_updated','dependency_removed','record_created','record_updated','record_deleted'];
const initial = {search:'',project:'',entity:'',action:'',from:'',to:'',actor:'',deleted:true,limit:24};
const projectsSchema = z.object({projects:z.array(z.object({project_id:z.string(),project_code:z.string(),project_name:z.string(),is_deleted:z.boolean()})),has_more:z.boolean()});
const field = 'w-full rounded-lg border border-input bg-background px-3 py-2 text-sm';
const response = z.object({entries:z.array(entry),total_count:z.number(),offset:z.number(),has_more:z.boolean()});
const label = (value:string) => value.replaceAll('_',' ').replace(/^./, c=>c.toUpperCase());
const timestamp = (value:string) => new Intl.DateTimeFormat('en-LK',{dateStyle:'medium',timeStyle:'short',timeZone:'Asia/Colombo'}).format(new Date(value));
const button = 'rounded-lg border border-border bg-card px-3 py-2 text-sm hover:bg-muted disabled:opacity-50';

export default function AuditHistoryPage(){
 const {profile}=useAuth();
 const [showHistory,setShowHistory]=useState(false);
 const [showBaselines,setShowBaselines]=useState(false);
 const [selected,setSelected]=useState<string|null>(null);
 const [offset,setOffset]=useState(0);
 const [draft,setDraft]=useState(initial);
 const [filters,setFilters]=useState(initial);
 const [projectSearch,setProjectSearch]=useState('');
 const [projectOffset,setProjectOffset]=useState(0);
 const limit=filters.limit;
 const projects=useQuery({queryKey:['audit-project-options',profile?.id,projectSearch,projectOffset],enabled:!!profile?.id,queryFn:()=>executeRpc(supabase.rpc('list_audit_projects',{p_search:projectSearch.trim()||undefined,p_limit:50,p_offset:projectOffset}),projectsSchema)});
 const query=useQuery({queryKey:['audit-history',profile?.id,offset,filters],enabled:!!profile?.id,queryFn:()=>executeRpc(supabase.rpc('list_audit_history',{
 p_limit:limit,p_offset:offset,p_include_deleted_projects:filters.deleted,
 p_search:filters.search.trim()||undefined,p_project_id:filters.project||undefined,p_entity_type:filters.entity||undefined,p_action_type:filters.action||undefined,p_performed_by:filters.actor.trim()||undefined,
 p_from:filters.from?new Date(`${filters.from}T00:00:00+05:30`).toISOString():undefined,
 p_to:filters.to?new Date(new Date(`${filters.to}T00:00:00+05:30`).getTime()+86400000).toISOString():undefined
 }),response)});
 const invalidRange=!!draft.from&&!!draft.to&&draft.from>draft.to;
 const invalidActor=!!draft.actor.trim()&&!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(draft.actor.trim());
 const data=query.data;
 return <section className="space-y-6">
 <header className="flex flex-wrap items-center justify-between gap-3"><div><h1 className="flex items-center gap-3 text-3xl font-semibold tracking-tight"><History size={28}/>Audit History</h1><p className="mt-2 text-sm text-muted-foreground">Review recorded changes across your authorized projects.</p></div><button type="button" className={button} disabled={query.isFetching} onClick={()=>void query.refetch()}><RefreshCw size={16} className="mr-2 inline"/>Refresh</button></header>
 <div className="flex items-center gap-3 rounded-xl border bg-card p-4"><ShieldCheck className="shrink-0 text-blue-500"/><div><p className="font-medium">Read-only audit records</p><p className="text-sm text-muted-foreground">Historical records cannot be edited or restored. Times shown in Asia/Colombo.</p></div></div>
 <button type="button" className={button} onClick={()=>setShowHistory(v=>!v)} aria-expanded={showHistory}>{showHistory?'Hide historical projects':'Browse historical projects'}</button>
 {showHistory&&<HistoricalProjects onBrowse={(id,activities)=>{const next={...initial,project:id,entity:activities?'activity':'',action:activities?'activity_deleted':''};setDraft(next);setFilters(next);setOffset(0);setSelected(null);setShowHistory(false);}}/>}
 <button type="button" className={button} aria-expanded={showBaselines} onClick={()=>setShowBaselines(v=>!v)}>{showBaselines?'Hide locked baseline history':'Browse locked baseline history'}</button>
 {showBaselines&&<BaselineHistory key={`${filters.project}:${filters.deleted}`} projectId={filters.project} includeDeleted={filters.deleted}/>}
 <form className="space-y-4 rounded-xl border bg-card p-4" onSubmit={e=>{e.preventDefault();if(!invalidRange&&!invalidActor){setFilters({...draft});setOffset(0);}}}>
 <h2 className="font-semibold">Search and filters</h2>
 <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
 <label className="space-y-1 text-sm">Search records<input className={field} maxLength={250} value={draft.search} onChange={e=>setDraft(v=>({...v,search:e.target.value}))} placeholder="Project, activity, person or reason"/></label>
 <label className="space-y-1 text-sm">Find project options<input className={field} maxLength={250} value={projectSearch} onChange={e=>{setProjectSearch(e.target.value);setProjectOffset(0);}} placeholder="Project name or code"/></label>
 <div className="space-y-1 text-sm"><label className="block">Project<select className={field} value={draft.project} onChange={e=>setDraft(v=>({...v,project:e.target.value}))}><option value="">All authorized projects</option>{draft.project&&!projects.data?.projects.some(p=>p.project_id===draft.project)&&<option value={draft.project}>Selected project ({draft.project})</option>}{projects.data?.projects.map(p=><option key={p.project_id} value={p.project_id}>{p.project_code} — {p.project_name}{p.is_deleted?' (deleted)':''}</option>)}</select></label><div className="flex gap-2"><button type="button" className={button} disabled={!projectOffset||projects.isFetching} onClick={()=>setProjectOffset(v=>Math.max(0,v-50))}>Previous options</button><button type="button" className={button} disabled={!projects.data?.has_more||projects.isFetching} onClick={()=>setProjectOffset(v=>v+50)}>More options</button></div>{projects.isError&&<p role="alert">{getErrorMessage(projects.error)}</p>}</div>
 <label className="space-y-1 text-sm">Entity type<select className={field} value={draft.entity} onChange={e=>setDraft(v=>({...v,entity:e.target.value}))}><option value="">All entities</option>{entities.map(v=><option key={v} value={v}>{label(v)}</option>)}</select></label>
 <label className="space-y-1 text-sm">Event type<select className={field} value={draft.action} onChange={e=>setDraft(v=>({...v,action:e.target.value}))}><option value="">All events</option>{actions.map(v=><option key={v} value={v}>{label(v)}</option>)}</select></label>
 <label className="space-y-1 text-sm">Performed by (user UUID)<input className={field} value={draft.actor} onChange={e=>setDraft(v=>({...v,actor:e.target.value}))} placeholder="Optional exact user ID" aria-invalid={invalidActor}/></label>
 <label className="space-y-1 text-sm">From date<input type="date" className={field} value={draft.from} onChange={e=>setDraft(v=>({...v,from:e.target.value}))}/></label>
 <label className="space-y-1 text-sm">Through date<input type="date" className={field} value={draft.to} onChange={e=>setDraft(v=>({...v,to:e.target.value}))}/></label>
 <label className="space-y-1 text-sm">Records per page<select className={field} value={draft.limit} onChange={e=>setDraft(v=>({...v,limit:Number(e.target.value)}))}>{[12,24,48].map(v=><option key={v}>{v}</option>)}</select></label>
 </div><label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={draft.deleted} onChange={e=>setDraft(v=>({...v,deleted:e.target.checked}))}/>Include authorized deleted projects</label>
 {invalidRange&&<p role="alert" className="text-sm text-red-600">From date must not be after through date.</p>}{invalidActor&&<p role="alert" className="text-sm text-red-600">Enter a valid user UUID or leave it blank.</p>}
 <div className="flex flex-wrap gap-2"><button type="submit" disabled={invalidRange||invalidActor} className="rounded-lg bg-blue-600 px-4 py-2 text-sm font-medium text-white disabled:opacity-50">Apply filters</button><button type="button" className={button} onClick={()=>{setDraft(initial);setFilters(initial);setOffset(0);setProjectSearch('');setProjectOffset(0);}}>Clear filters</button></div><p className="text-xs text-muted-foreground">Dates use Sri Lanka time. Search records by a person's name, or use their exact UUID for an actor-only filter.</p></form>
 {query.isPending?<p role="status" className="rounded-xl border bg-card p-6">Loading audit history…</p>:query.isError?<div role="alert" className="rounded-xl border bg-card p-6"><p>{getErrorMessage(query.error)}</p><button className={`${button} mt-3`} onClick={()=>void query.refetch()}>Retry</button></div>:data&&<>
 <p className="text-sm text-muted-foreground">{data.total_count} authorized audit records</p>
 {data.entries.length===0?<p className="rounded-xl border bg-card p-8 text-center">No audit records found.</p>:<div className="overflow-x-auto rounded-xl border bg-card"><table className="w-full text-left text-sm"><thead className="bg-muted"><tr>{['Event','Project / entity','Performed by','Date and time','Reason'].map(v=><th key={v} scope="col" className="p-3">{v}</th>)}</tr></thead><tbody>{data.entries.map(e=><tr key={e.audit_id} className="border-t border-border align-top"><td className="p-3"><button type="button" className="font-medium text-blue-600 underline-offset-4 hover:underline dark:text-blue-400" onClick={()=>setSelected(e.audit_id)}>{label(e.action_type)}</button><p className="text-xs text-muted-foreground">{label(e.entity_type)} · {e.changed_fields.length} changed fields</p></td><td className="p-3"><p className="font-medium">{e.project_name}</p>{e.project_is_deleted&&<span className="text-xs font-medium text-red-600 dark:text-red-400">Deleted project</span>}<p className="break-words text-muted-foreground">{e.hierarchy_path??e.entity_name??'—'}</p></td><td className="p-3">{e.performed_by_name??'—'}<p className="text-xs text-muted-foreground">{e.performed_by_role?label(e.performed_by_role):'—'}</p></td><td className="whitespace-nowrap p-3">{timestamp(e.performed_at)}</td><td className="max-w-xs whitespace-pre-wrap break-words p-3">{e.reason??'—'}</td></tr>)}</tbody></table></div>}
 <footer className="flex flex-wrap items-center justify-between gap-3"><span className="text-sm text-muted-foreground">{data.entries.length?data.offset+1:0}–{data.offset+data.entries.length} of {data.total_count}</span><div className="flex gap-2"><button className={button} disabled={!offset||query.isFetching} onClick={()=>setOffset(v=>Math.max(0,v-limit))}>Previous</button><button className={button} disabled={!data.has_more||query.isFetching} onClick={()=>setOffset(v=>v+limit)}>Next</button></div></footer>
 </>}
 {selected&&<AuditEntryDetails key={selected} auditId={selected} onClose={()=>setSelected(null)}/>}
 </section>;
}

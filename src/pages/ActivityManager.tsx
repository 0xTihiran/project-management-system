import { displayStatus, statusTone, statusLabel, applicationToday } from '@/config/status.config';
import StageAttachments from './StageAttachments';
import type { ReactElement } from 'react';
import { ChevronRight, ChevronDown, Paperclip, Plus, MoreVertical } from 'lucide-react';
import { useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { z } from 'zod';
import { toast } from 'sonner';
import { useAuth } from '@/features/auth/hooks/useAuth';
import { supabase } from '@/lib/supabase/client';
import { executeRpc } from '@/lib/supabase/rpc';
import { getErrorMessage } from '@/lib/supabase/errors';
import type { Json } from '@/types/database';
const statuses=['not_started','in_progress','under_review','on_hold','blocked','completed','cancelled'] as const;
const priorities=['low','medium','high','critical'] as const;
const nullable=z.string().nullable();
const row=z.object({activity_id:z.string().uuid(),parent_id:nullable,name:z.string(),depth:z.number(),status:z.enum(statuses),priority:z.enum(priorities),progress:z.number(),stored_progress:z.number(),planned_completion_date:z.string(),actual_completion_date:nullable,description:nullable,department:nullable,remarks:nullable,responsible:nullable,owner_name:nullable,owner_id:nullable,updated_at:z.string(),child_count:z.number(),sort_order:z.number()});
type Activity=z.infer<typeof row>;
const preview=z.object({snapshot_token:z.string(),activities_affected:z.number(),attachments_affected:z.number(),dependencies_affected:z.number(),custom_field_values_retained:z.number()});
const control='w-full rounded-lg border border-input bg-background px-3 py-2 text-sm';
const btn='rounded-lg border bg-card px-3 py-2 text-sm hover:bg-muted disabled:opacity-50';
const label=(s:string)=>s.replaceAll('_',' ');
type Mode={kind:'create';parent:string|null}|{kind:'edit'|'move'|'delete';activity:Activity};
export function ActivityManager({id,canManage,completed}:{id:string;canManage:boolean;completed:boolean}){
 const {profile}=useAuth(); const cache=useQueryClient();
 const [mode,setMode]=useState<Mode|null>(null);
 const [expanded,setExpanded]=useState<string[]>([]);
 const [upload,setUpload]=useState<string|null>(null);
 const [menu,setMenu]=useState<string|null>(null);
 const q=useQuery({queryKey:['project-activities',profile?.id,id],queryFn:()=>executeRpc(supabase.rpc('get_project_activities',{p_project_id:id}),z.object({activities:z.array(row)}))});
 const rows=q.data?.activities??[];
 const children=new Map<string|null,Activity[]>();
 for(const a of rows){const group=children.get(a.parent_id)??[];group.push(a);children.set(a.parent_id,group);}
 for(const group of children.values())group.sort((a,b)=>a.sort_order-b.sort_order||a.activity_id.localeCompare(b.activity_id));
 function start(next:Mode){setMenu(null);setMode(next);if(next.kind==='create'&&next.parent){const parent=next.parent;setExpanded(old=>old.includes(parent)?old:[...old,parent]);}}
 async function saved(){setMode(null);await cache.invalidateQueries();toast.success('Stage changes saved.');}
 function renderNodes(parent:string|null,prefix='',ancestors:string[]=[]): ReactElement[]{return (children.get(parent)??[]).filter(a=>!ancestors.includes(a.activity_id)).map((a,i)=>{
 const number=prefix?`${prefix}.${i+1}`:`${i+1}`;
 const hasChildren=!!children.get(a.activity_id)?.length;
 const open=expanded.includes(a.activity_id);
 const canAdd=canManage&&![...ancestors,a.activity_id].some(id=>rows.some(r=>r.activity_id===id&&r.status==='cancelled'));
 const editingHere=mode!==null&&(mode.kind==='create'?mode.parent===a.activity_id:mode.activity.activity_id===a.activity_id);
 const shown=displayStatus(a.status,a.planned_completion_date,a.actual_completion_date);
 const tone=statusTone[shown];
 return <li key={a.activity_id} className="min-w-0 space-y-2"><div className="min-w-0 rounded-xl border bg-card p-3 shadow-sm sm:p-4"><div className="flex items-start gap-2">
 <span className="mt-0.5 shrink-0 rounded-md bg-muted px-2 py-1 text-xs font-semibold tabular-nums text-muted-foreground">{number}</span>
 <div className="min-w-0 flex-1"><p className="break-words font-semibold">{a.name}</p><p className={`pms-status-badge ${tone}`}>{statusLabel(shown)}</p>{a.description&&<p className="mt-1 break-words text-xs text-muted-foreground">{a.description}</p>}</div>
 <span className="shrink-0 text-sm font-medium tabular-nums">{a.progress}%</span>
 {canManage&&<button type="button" className="rounded p-1 hover:bg-muted disabled:opacity-50" disabled={!!mode} aria-label={`Actions for ${a.name}`} aria-expanded={menu===a.activity_id} onClick={()=>setMenu(menu===a.activity_id?null:a.activity_id)}><MoreVertical size={18}/></button>}
 </div><progress className="pms-stage-progress mt-3 h-2 w-full" max={100} value={a.progress} aria-label={`${a.name} progress`}/><div className="mt-2 flex flex-wrap gap-x-4 gap-y-1 text-xs text-muted-foreground"><span>Planned: {a.planned_completion_date}</span><span>Actual: {a.actual_completion_date??'Not recorded'}</span><span>Responsible: {a.responsible??'Not assigned'}</span></div>
 {canManage&&menu===a.activity_id&&<div className="mt-3 flex flex-wrap gap-2 border-t pt-3"><button type="button" className={btn} onClick={()=>start({kind:'edit',activity:a})}>Edit</button>{!completed&&<><button type="button" className={btn} onClick={()=>start({kind:'move',activity:a})}>Move / reorder</button><button type="button" className={btn+' text-red-600 dark:text-red-400'} onClick={()=>start({kind:'delete',activity:a})}>Delete</button></>}</div>}
 <div className="mt-3 flex flex-wrap items-center gap-2">
 {canAdd&&!mode&&<button type="button" className="inline-flex min-h-8 items-center gap-1 rounded-md border px-2 py-1 text-xs font-medium hover:bg-muted" onClick={()=>{setUpload(null);start({kind:'create',parent:a.activity_id});}}><Plus size={13}/>Add subpart</button>}
 {canManage&&!mode&&<button type="button" className="inline-flex min-h-8 items-center gap-1 rounded-md border px-2 py-1 text-xs font-medium hover:bg-muted" aria-expanded={upload===a.activity_id} onClick={()=>setUpload(old=>old===a.activity_id?null:a.activity_id)}><Paperclip size={13}/>{upload===a.activity_id?'Close upload':'Add attachment'}</button>}
 {hasChildren&&<button type="button" className="ml-auto inline-flex items-center gap-1 rounded-md px-2 py-1 text-xs text-muted-foreground hover:bg-muted" aria-expanded={open} onClick={()=>setExpanded(old=>open?old.filter(v=>v!==a.activity_id):[...old,a.activity_id])}>{children.get(a.activity_id)?.length} subparts {open?<ChevronDown size={14}/>:<ChevronRight size={14}/>}</button>}
 </div>
 <StageAttachments id={id} activity={a.activity_id} showUpload={canManage&&upload===a.activity_id}/>
 </div>{editingHere&&<div className="ml-2 border-l pl-2 sm:ml-5 sm:pl-4"><ActivityForm key={`${mode.kind}-${a.activity_id}`} id={id} mode={mode} rows={rows} completed={completed} close={()=>setMode(null)} saved={saved}/></div>}{hasChildren&&open&&<ul className="ml-1 min-w-0 space-y-2 border-l pl-2 sm:ml-4 sm:pl-3">{renderNodes(a.activity_id,number,[...ancestors,a.activity_id])}</ul>}</li>;
 });}
 return <section className="space-y-4 rounded-xl border bg-card p-3 sm:p-5" onKeyDown={e=>{if(e.key==='Escape')setMenu(null);}}><header className="flex flex-wrap items-center justify-between gap-2"><div><h2 className="text-xl font-semibold">Stages</h2><p className="text-sm text-muted-foreground">{children.get(null)?.length??0} main stages · {rows.length} total items</p></div>{canManage&&!mode&&<button type="button" className="flex items-center gap-2 rounded-lg bg-primary px-3 py-2 text-sm text-primary-foreground" onClick={()=>start({kind:'create',parent:null})}><Plus size={16}/>Add stage</button>}</header>
 {q.isPending?<p role="status">Loading stages…</p>:q.isError?<><p role="alert">{getErrorMessage(q.error)}</p><button className={btn} onClick={()=>void q.refetch()}>Retry</button></>:<>{mode&&canManage&&mode.kind==='create'&&mode.parent===null&&<ActivityForm key="create-main-stage" id={id} mode={mode} rows={rows} completed={completed} close={()=>setMode(null)} saved={saved}/>}{rows.length?<ul className="space-y-3">{renderNodes(null)}</ul>:<p className="rounded-lg border border-dashed p-6 text-center text-muted-foreground">No stages recorded.</p>}</>}
 </section>;
}
function ActivityForm({id,mode,rows,close,saved}:{id:string;mode:Mode;rows:Activity[];completed:boolean;close:()=>void;saved:()=>Promise<void>}){
 const a='activity' in mode?mode.activity:null;const [name,setName]=useState(a?.name??'');const [description,setDescription]=useState(a?.description??'');const [status,setStatus]=useState(a?.status??'not_started');const [priority,setPriority]=useState(a?.priority??'medium');const [progress,setProgress]=useState(a?.stored_progress??0);const [planned,setPlanned]=useState(a?.planned_completion_date??'');const [actual,setActual]=useState(a?.actual_completion_date??'');const [reason,setReason]=useState('');const [parent,setParent]=useState(a?.parent_id??'');const [position,setPosition]=useState(0);const [busy,setBusy]=useState(false);const [error,setError]=useState('');
 const automatic=!!a?.child_count;
 const [responsible,setResponsible]=useState(a?.responsible??'');
 const deletion=useQuery({queryKey:['deletion-preview',id,a?.activity_id],queryFn:()=>executeRpc(supabase.rpc('preview_deletion',{p_project_id:id,p_activity_id:a!.activity_id}),preview),enabled:mode.kind==='delete',staleTime:0,refetchOnWindowFocus:false});
 const siblings=(p:string|null)=>rows.filter(r=>r.parent_id===p).sort((x,y)=>x.sort_order-y.sort_order||x.activity_id.localeCompare(y.activity_id)).map(r=>r.activity_id);
 const descendants=new Set<string>(a?[a.activity_id]:[]);for(const r of rows)if(r.parent_id&&descendants.has(r.parent_id))descendants.add(r.activity_id);
 const destinations=rows.filter(r=>!descendants.has(r.activity_id)&&!['completed','cancelled'].includes(r.status));
 const count=siblings(parent||null).filter(v=>v!==a?.activity_id).length;
 async function submit(){setBusy(true);setError('');try{
 const base={p_project_id:id,...(reason.trim()?{p_reason:reason.trim()}:{})};
 if(mode.kind==='create'||mode.kind==='edit'){
 if(!name.trim()||!planned)throw new Error('Name and planned completion are required.');
 const values:Record<string,Json>={name:name.trim(),description:description||null,priority};
 values.status=status;
 values.actual_completion_date=actual||null;
 values.responsible=responsible.trim()||null;
 if(!a||!a.child_count)values.progress=status==='completed'?100:progress;
 if(mode.kind==='create'){const {error}=await supabase.rpc('create_activities',{...base,p_parent_id:mode.parent,p_activities:[{...values,planned_completion_date:planned}]});if(error)throw error;}
 else if(a){const changes:Record<string,Json>={};for(const [k,v] of Object.entries(values)){const old=k==='progress'?a.stored_progress:a[k as keyof Activity];if(v!==old)changes[k]=v;}const {error}=await supabase.rpc('update_activity',{...base,p_activity_id:a.activity_id,p_expected_updated_at:a.updated_at,p_changes:changes});if(error)throw error;}
 }else if(mode.kind==='move'&&a){const {error}=await supabase.rpc('move_activity',{...base,p_activity_id:a.activity_id,p_new_parent_id:parent||null,p_new_position:position,p_expected_updated_at:a.updated_at,p_expected_source_order:siblings(a.parent_id),p_expected_destination_order:siblings(parent||null)});if(error)throw error;}
 else if(mode.kind==='delete'&&a){if(!reason.trim()||!deletion.data)throw new Error('A deletion preview and reason are required.');const {error}=await supabase.rpc('delete_activity',{p_project_id:id,p_activity_id:a.activity_id,p_expected_updated_at:a.updated_at,p_reason:reason.trim(),p_expected_snapshot_token:deletion.data.snapshot_token});if(error)throw error;}
 await saved();}catch(e){setError(getErrorMessage(e));}finally{setBusy(false);}}
 const itemLabel=(mode.kind==='create'?mode.parent:a?.parent_id)?'subpart':'stage';
 return <form className="space-y-5 rounded-xl border bg-background p-4 sm:p-6" onSubmit={e=>{e.preventDefault();if(!busy)void submit();}}><h3 className="font-semibold">{mode.kind==='create'?`Add ${itemLabel}`:`${label(mode.kind)} ${itemLabel}: ${a?.name??''}`}</h3><fieldset disabled={busy} className="grid gap-3 md:grid-cols-2">{(mode.kind==='create'||mode.kind==='edit')&&<><label className="md:col-span-2 space-y-1"><span className="capitalize">{itemLabel} name *</span><input required maxLength={250} className={control} autoFocus value={name} onChange={e=>setName(e.target.value)}/></label><label className="space-y-1">Responsible<input className={control} maxLength={250} value={responsible} onChange={e=>setResponsible(e.target.value)} placeholder="Person, team or division"/></label><label className="md:col-span-2 space-y-1">Description<textarea rows={3} className={control} value={description} onChange={e=>setDescription(e.target.value)}/></label><label>Status<select className={control} value={status} onChange={e=>{const next=z.enum(statuses).parse(e.target.value);setStatus(next);if(next==='completed')setProgress(100);else if(next==='not_started'||status==='completed')setProgress(0);}}>{statuses.map(v=><option key={v} value={v}>{label(v)}</option>)}</select></label><label>Priority<select className={control} value={priority} onChange={e=>setPriority(z.enum(priorities).parse(e.target.value))}>{priorities.map(v=><option key={v}>{v}</option>)}</select></label><label>Planned completion {a?'(locked)':''}<input required readOnly={!!a} type="date" className={control} value={planned} onChange={e=>setPlanned(e.target.value)}/></label><label>Actual completion (optional)<input type="date" max={applicationToday()} className={control} value={actual} onChange={e=>setActual(e.target.value)}/></label>{automatic&&<p className="md:col-span-2 text-sm text-muted-foreground">Progress is calculated from eligible subparts. Status can be edited. Actual dates are not generated automatically.</p>}<label className="space-y-1">Progress (%) {a?.child_count?'(calculated)':''}<input type="number" min={0} max={100} step="0.01" disabled={!!a?.child_count||status==='completed'||status==='not_started'} className={control} value={status==='completed'?100:a?.child_count?a.progress:progress} onChange={e=>setProgress(Number(e.target.value))}/><progress className="block h-2 w-full accent-primary" max={100} value={status==='completed'?100:a?.child_count?a.progress:progress} aria-label="Stage progress"/></label></>}{mode.kind==='move'&&<><label>Destination<select className={control} value={parent} onChange={e=>{setParent(e.target.value);setPosition(0);}}><option value="">Project root</option>{destinations.map(r=><option key={r.activity_id} value={r.activity_id}>{'—'.repeat(r.depth)} {r.name}</option>)}</select></label><label>Position<select className={control} value={position} onChange={e=>setPosition(Number(e.target.value))}>{Array.from({length:count+1},(_,i)=><option key={i} value={i}>{i+1}</option>)}</select></label></>}{mode.kind==='delete'&&<div className="md:col-span-2 space-y-2">{deletion.isPending?<p>Preparing deletion preview…</p>:deletion.isError?<div role="alert"><p>{getErrorMessage(deletion.error)}</p><button type="button" className={btn} onClick={()=>void deletion.refetch()}>Retry preview</button></div>:deletion.data&&<><p>Activities: {deletion.data.activities_affected} · Attachments: {deletion.data.attachments_affected} · Dependencies: {deletion.data.dependencies_affected}</p><p>Custom field values retained: {deletion.data.custom_field_values_retained}. Deletion is audited and cannot be undone.</p></>}</div>}<label className="md:col-span-2 space-y-1">Audit reason {mode.kind==='delete'?'(required)':'(optional)'}<textarea autoFocus={mode.kind==='delete'} required={mode.kind==='delete'} maxLength={2000} className={control} value={reason} onChange={e=>setReason(e.target.value)}/></label></fieldset>{error&&<p role="alert" className="text-red-600">{error}</p>}<div className="flex gap-2"><button type="submit" disabled={busy||(mode.kind==='delete'&&!deletion.data)} className="rounded-lg bg-primary px-4 py-2 text-sm font-medium text-primary-foreground disabled:opacity-50">{busy?'Saving…':mode.kind==='delete'?'Confirm deletion':mode.kind==='create'?`Create ${itemLabel}`:mode.kind==='move'?'Save position':'Save changes'}</button><button type="button" disabled={busy} className={btn} onClick={close}>Cancel</button></div></form>;
}

import ProjectSnapshotExport from './ProjectSnapshotExport';
import { displayStatus, statusTone, statusLabel } from '@/config/status.config';
import ProjectAuditHistory from '@/features/projects/components/ProjectAuditHistory';
import type { ReactNode } from 'react';
import ProjectReminders from "./ProjectReminders";
import ProjectAttachments from "./ProjectAttachments";
import CustomFields from "./CustomFields";
import ProjectTeam from './ProjectTeam';
import { ProjectMonitoring } from './ProjectMonitoring';
import { ActivityManager } from './ActivityManager';
import { useState } from 'react';
import type { FormEvent } from 'react';
import { Link, useParams, useSearchParams } from 'react-router-dom';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { LockKeyhole, ArrowLeft, Pencil, LayoutDashboard, FolderTree, History, ChevronDown } from 'lucide-react';
import { z } from 'zod';
import { toast } from 'sonner';
import { useAuth } from '@/features/auth/hooks/useAuth';
import { supabase } from '@/lib/supabase/client';
import { executeRpc } from '@/lib/supabase/rpc';
import { getErrorMessage } from '@/lib/supabase/errors';
import { ROUTES } from '@/config/routes';
import type { Json } from '@/types/database';
const statuses = ['not_started','in_progress','under_review','on_hold','blocked','completed','cancelled'] as const;
const priorities = ['low','medium','high','critical'] as const;
const nullable = z.string().nullable();
const projectSchema = z.object({id:z.string().uuid(),project_code:z.string(),name:z.string(),description:nullable,objectives:nullable,scope:nullable,department:nullable,category:nullable,remarks:nullable,status:z.enum(statuses),priority:z.enum(priorities),planned_start_date:z.string(),planned_completion_date:z.string(),actual_start_date:nullable,actual_completion_date:nullable,updated_at:z.string()});
const detailsSchema=z.object({project:projectSchema,project_manager:z.object({full_name:z.string()}),overall_progress:z.number(),schedule_health:z.string(),days_remaining:z.number(),planned_dates_locked:z.literal(true),can_manage_project:z.boolean(),activity_count:z.number(),main_stage_count:z.number()});

type Project=z.infer<typeof projectSchema>;
const control='w-full rounded-lg border border-input bg-background px-3 py-2 text-sm';
const button='rounded-lg border bg-card px-4 py-2 text-sm hover:bg-muted disabled:opacity-50';
const panel='rounded-xl border bg-card p-5 shadow-sm';
const label=(s:string)=>s.replaceAll('_',' ').replace(/^./,c=>c.toUpperCase());
const date=(s:string|null)=>s?new Intl.DateTimeFormat('en-LK',{dateStyle:'medium',timeZone:'UTC'}).format(new Date(s+'T00:00:00Z')):'Not recorded';
const fields=['project_code','name','description','objectives'] as const;
function EditForm({project,onClose}:{project:Project;onClose:()=>void}){
 const [draft,setDraft]=useState(project);const [reason,setReason]=useState('');const [saving,setSaving]=useState(false);const [error,setError]=useState('');const cache=useQueryClient();
 async function submit(e:FormEvent<HTMLFormElement>){e.preventDefault();if(saving)return;setSaving(true);setError('');try{const changes:Record<string,Json>={};for(const k of [...fields,'status','priority','actual_start_date','actual_completion_date'] as const){if(draft[k]!==project[k])changes[k]=draft[k];}if(!draft.name.trim()||!draft.project_code.trim())throw new Error('Project name and code are required.');if(draft.actual_start_date&&draft.actual_completion_date&&draft.actual_start_date>draft.actual_completion_date)throw new Error('Actual completion cannot precede actual start.');await executeRpc(supabase.rpc('update_project',{p_project_id:project.id,p_changes:changes,p_expected_updated_at:project.updated_at,...(reason.trim()?{p_reason:reason.trim()}:{})}),projectSchema);await cache.invalidateQueries();toast.success('Project updated.');onClose();}catch(err){setError(getErrorMessage(err));}finally{setSaving(false);}}
 return <form className={panel+' space-y-4'} onSubmit={submit}><h2 className="text-xl font-semibold">Edit project</h2><fieldset disabled={saving} className="grid gap-4 md:grid-cols-2">{fields.map(k=><label key={k} className="space-y-1 text-sm"><span>{label(k)}</span>{['description','objectives'].includes(k)?<textarea className={control} rows={3} value={draft[k]??''} onChange={e=>setDraft(d=>({...d,[k]:e.target.value||null}))}/>:<input className={control} required={k==='name'||k==='project_code'} maxLength={k==='name'||k==='project_code'?250:undefined} value={draft[k]??''} onChange={e=>setDraft(d=>({...d,[k]:e.target.value}))}/>}</label>)}<label>Status<select className={control} value={draft.status} onChange={e=>setDraft(d=>({...d,status:z.enum(statuses).parse(e.target.value)}))}>{statuses.filter(s=>s!=='completed'||project.status==='completed').map(s=><option key={s} value={s}>{label(s)}</option>)}</select></label><label>Priority<select className={control} value={draft.priority} onChange={e=>setDraft(d=>({...d,priority:z.enum(priorities).parse(e.target.value)}))}>{priorities.map(s=><option key={s} value={s}>{label(s)}</option>)}</select></label>{(['planned_start_date','planned_completion_date'] as const).map(k=><label key={k}><span className="flex items-center gap-2"><LockKeyhole size={14}/>{label(k)}</span><input className={control+' opacity-70'} type="date" value={project[k]} readOnly/></label>)}{(['actual_start_date','actual_completion_date'] as const).map(k=><label key={k}>{label(k)}{k==='actual_completion_date'?' (optional)':''}<input className={control} type="date" value={draft[k]??''} max={new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Colombo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date())} onChange={e=>setDraft(d=>({...d,[k]:e.target.value||null}))}/></label>)}<label className="md:col-span-2">Reason for change (optional)<textarea className={control} maxLength={2000} value={reason} onChange={e=>setReason(e.target.value)}/></label></fieldset>{error&&<p role="alert" className="text-sm text-red-600 dark:text-red-300">{error}</p>}<div className="flex gap-3"><button type="submit" disabled={saving} className="rounded-lg bg-blue-600 px-4 py-2 text-white disabled:opacity-50">{saving?'Saving…':'Save changes'}</button><button type="button" className={button} disabled={saving} onClick={onClose}>Cancel</button></div></form>;
}
function Secondary({title,children}:{title:string;children:ReactNode}){
 const [open,setOpen]=useState(false);
 return <section className="rounded-xl border bg-card"><button type="button" aria-expanded={open} className="flex w-full items-center justify-between gap-2 p-4 text-left font-medium" onClick={()=>setOpen(v=>!v)}>{title}<ChevronDown size={18} className={open?'rotate-180':''}/></button>{open&&<div className="space-y-3 p-3 pt-0">{children}</div>}</section>;
}
function Workspace({id}:{id:string}){
 const {profile}=useAuth();const [editing,setEditing]=useState(false);
 const [params,setParams]=useSearchParams();
 const tab=params.get('tab')==='stages'?'stages':params.get('tab')==='audit'?'audit':'dashboard';
 const tabs=[{id:'dashboard',name:'Dashboard',Icon:LayoutDashboard},{id:'stages',name:'Stages',Icon:FolderTree},{id:'audit',name:'Audit History',Icon:History}] as const;
 function switchTab(next:string){setEditing(false);setParams(old=>{const p=new URLSearchParams(old);if(next==='dashboard')p.delete('tab');else p.set('tab',next);return p;});}
 const details=useQuery({queryKey:['project-details',profile?.id,id],queryFn:()=>executeRpc(supabase.rpc('get_project_details',{p_project_id:id}),detailsSchema)});

 if(details.isPending)return <div role="status" className="animate-pulse rounded-xl bg-muted p-12">Loading project…</div>;
 if(details.isError)return <div className={panel}><p role="alert">{getErrorMessage(details.error)}</p><button className={button} onClick={()=>void details.refetch()}>Retry</button></div>;
 const d=details.data,p=d.project;
 return <section className="space-y-6"><Link to={ROUTES.projects} className="inline-flex items-center gap-2 text-sm text-muted-foreground"><ArrowLeft size={16}/>Projects</Link><header className="flex flex-wrap items-start justify-between gap-3"><div><p className="text-sm text-muted-foreground">{p.project_code}</p><h1 className="break-words text-2xl font-semibold sm:text-3xl">{p.name}</h1><p className="mt-2 text-sm"><span className={`pms-status-badge ${statusTone[displayStatus(p.status,p.planned_completion_date,p.actual_completion_date)]}`}>{statusLabel(displayStatus(p.status,p.planned_completion_date,p.actual_completion_date))}</span> · {label(p.priority)} priority · {label(d.schedule_health)}</p></div>{tab==='dashboard'&&d.can_manage_project&&!editing&&<button className={button+' flex items-center gap-2'} onClick={()=>setEditing(true)}><Pencil size={16}/>Edit project</button>}{!d.can_manage_project&&<span className="rounded-full bg-muted px-3 py-1 text-sm">Read only</span>}</header><nav aria-label="Project workspace" className="flex flex-wrap gap-1 rounded-xl border bg-card p-1.5 sm:gap-2 sm:p-2">{tabs.map(({id:next,name,Icon})=><button key={next} type="button" aria-current={tab===next?'page':undefined} onClick={()=>switchTab(next)} className={`flex flex-1 items-center justify-center gap-2 rounded-lg px-2 py-2 text-xs font-medium sm:flex-none sm:px-3 sm:text-sm ${tab===next?'bg-primary text-primary-foreground':'text-muted-foreground hover:bg-muted'}`}><Icon size={18}/>{name}</button>)}</nav>{tab==='dashboard'&&<><div className="grid gap-4 sm:grid-cols-3">{[['Overall progress',`${d.overall_progress}%`],['Main stages',d.main_stage_count],['Activities',d.activity_count]].map(([k,v])=><div key={k} className={panel+' bg-gradient-to-br from-blue-50 to-card dark:from-blue-950/40'}><p className="text-sm text-muted-foreground">{k}</p><p className="mt-2 text-3xl font-semibold">{v}</p></div>)}</div>{editing&&d.can_manage_project?<EditForm project={p} onClose={()=>setEditing(false)}/>:<div className="grid gap-4 lg:grid-cols-2"><div className={panel+' space-y-4'}><h2 className="text-lg font-semibold">Project information</h2><p className="text-sm">Project manager: {d.project_manager.full_name}</p>{fields.filter(k=>k!=='name'&&k!=='project_code').map(k=><div key={k}><p className="text-sm text-muted-foreground">{label(k)}</p><p className="whitespace-pre-wrap break-words">{p[k]||'Not specified'}</p></div>)}</div><div className={panel+' space-y-4'}><h2 className="text-lg font-semibold">Schedule</h2>{(['planned_start_date','planned_completion_date','actual_start_date','actual_completion_date'] as const).map(k=><div key={k}><p className="flex items-center gap-2 text-sm text-muted-foreground">{label(k)}{k.startsWith('planned')&&<LockKeyhole size={14}/>}</p><p>{date(p[k])}</p></div>)}<p className="text-xs text-muted-foreground">Planned dates are permanently locked.</p></div></div>}<ProjectMonitoring id={id}/>{d.can_manage_project&&<ProjectSnapshotExport id={id} project={p} progress={d.overall_progress}/>}<Secondary title="Deadline reminders"><ProjectReminders id={id}/></Secondary><Secondary title="Project team"><ProjectTeam id={id}/></Secondary><Secondary title="Custom fields"><CustomFields id={id}/></Secondary><Secondary title="Attachments"><ProjectAttachments id={id} canManage={d.can_manage_project}/></Secondary></>}{tab==='stages'&&<ActivityManager id={id} canManage={d.can_manage_project} completed={p.status==='completed'}/>}{tab==='audit'&&<ProjectAuditHistory key={id} id={id}/>}</section>;
}
export default function ProjectDetailsPage(){const {projectId}=useParams();const id=z.string().uuid().safeParse(projectId);return id.success?<Workspace key={id.data} id={id.data}/>:<p role="alert">Invalid project identifier. <Link to={ROUTES.projects}>Return to projects</Link></p>;}

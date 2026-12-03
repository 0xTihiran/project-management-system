import { useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { BellRing } from 'lucide-react';
import { z } from 'zod';
import { toast } from 'sonner';
import { useAuth } from '@/features/auth/hooks/useAuth';
import { supabase } from '@/lib/supabase/client';
import { executeRpc } from '@/lib/supabase/rpc';
import { getErrorMessage } from '@/lib/supabase/errors';

const schema = z.object({project_id:z.string(),is_enabled:z.boolean(),reminder_days:z.number().int().min(1).max(365),notify_due_soon:z.boolean(),notify_due_today:z.boolean(),notify_overdue:z.boolean(),updated_at:z.string().nullable(),can_manage_settings:z.boolean()});
type Settings = z.infer<typeof schema>;
const conditions = [['notify_due_soon','Upcoming deadline'],['notify_due_today','Due today'],['notify_overdue','Overdue project']] as const;
const button = 'rounded-lg border bg-card px-4 py-2 text-sm hover:bg-muted disabled:opacity-50';
const control = 'w-full rounded-lg border border-input bg-background px-3 py-2 text-sm';
function ReminderForm({settings,onReload}:{settings:Settings;onReload:()=>void}) {
 const cache=useQueryClient();
 const [draft,setDraft]=useState(settings);
 const [days,setDays]=useState(String(settings.reminder_days));
 const [reason,setReason]=useState('');
 const [busy,setBusy]=useState(false);
 const [error,setError]=useState('');
 const valid=days.trim()!==''&&Number.isInteger(Number(days))&&Number(days)>=1&&Number(days)<=365;
 const dirty=Number(days)!==settings.reminder_days||draft.is_enabled!==settings.is_enabled||conditions.some(([k])=>draft[k]!==settings[k]);
 async function save(){
  if(busy||!valid||!dirty||!settings.can_manage_settings)return;
  setBusy(true);setError('');
  try {
   const result=await executeRpc(supabase.rpc('update_project_reminder_settings',{p_project_id:settings.project_id,p_is_enabled:draft.is_enabled,p_reminder_days:Number(days),p_notify_due_soon:draft.notify_due_soon,p_notify_due_today:draft.notify_due_today,p_notify_overdue:draft.notify_overdue,p_expected_updated_at:settings.updated_at,...(reason.trim()?{p_reason:reason.trim()}:{})}),schema);
   setDraft(result);setDays(String(result.reminder_days));setReason('');
   await cache.invalidateQueries();toast.success('Reminder settings saved.');
  } catch(e){setError(getErrorMessage(e));} finally{setBusy(false);}
 }
 return <form className="space-y-4" onSubmit={e=>{e.preventDefault();void save();}}>
  {!settings.can_manage_settings&&<p className="text-sm text-muted-foreground">Read only</p>}
  <fieldset disabled={busy||!settings.can_manage_settings} className="space-y-4">
   <label className="flex items-center gap-2"><input type="checkbox" checked={draft.is_enabled} onChange={e=>setDraft(d=>({...d,is_enabled:e.target.checked}))}/>Enable project deadline reminders</label>
   <fieldset disabled={!draft.is_enabled} className="space-y-3 disabled:opacity-60">
    <label className="block max-w-xs text-sm">Days before deadline<input className={control} type="number" min={1} max={365} step={1} required value={days} onChange={e=>setDays(e.target.value)}/></label>
    <p className="text-sm font-medium">Notification conditions</p>
    {conditions.map(([k,label])=><label key={k} className="flex items-center gap-2 text-sm"><input type="checkbox" checked={draft[k]} onChange={e=>setDraft(d=>({...d,[k]:e.target.checked}))}/>{label}</label>)}
   </fieldset>
   {settings.can_manage_settings&&<label className="block text-sm">Reason for change (optional)<textarea className={control} maxLength={2000} value={reason} onChange={e=>setReason(e.target.value)}/></label>}
  </fieldset>
  <p className="text-sm text-muted-foreground">Reminders apply to main projects only. Completed and cancelled projects do not generate deadline notifications.</p>
  {error&&<p role="alert" className="text-sm text-red-600 dark:text-red-300">{error}</p>}
  {settings.can_manage_settings&&<div className="flex flex-wrap gap-2"><button className="rounded-lg bg-blue-600 px-4 py-2 text-sm text-white disabled:opacity-50" disabled={busy||!valid||!dirty}>{busy?'Saving…':'Save settings'}</button><button type="button" className={button} disabled={busy} onClick={()=>{setDraft(settings);setDays(String(settings.reminder_days));setReason('');setError('');onReload();}}>Reload settings</button></div>}
 </form>;
}
export default function ProjectReminders({id}:{id:string}) {
 const {profile}=useAuth();
 const query=useQuery({queryKey:['project-reminders',profile?.id,id],queryFn:()=>executeRpc(supabase.rpc('get_project_reminder_settings',{p_project_id:id}),schema)});
 return <section className="space-y-4 rounded-xl border bg-card p-5 shadow-sm"><h2 className="flex items-center gap-2 text-lg font-semibold"><BellRing size={20}/>Deadline reminders</h2>{query.isPending?<p role="status">Loading settings…</p>:query.isError?<div role="alert"><p>{getErrorMessage(query.error)}</p><button className={button} onClick={()=>void query.refetch()}>Retry</button></div>:<ReminderForm key={`${id}:${query.data.updated_at}:${query.data.can_manage_settings}`} settings={query.data} onReload={()=>void query.refetch()}/>}</section>;
}

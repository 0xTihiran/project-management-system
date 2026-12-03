import { useState } from 'react';
import { Link } from 'react-router-dom';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { Bell, X } from 'lucide-react';
import { z } from 'zod';
import { toast } from 'sonner';
import { useAuth } from '@/features/auth/hooks/useAuth';
import { supabase } from '@/lib/supabase/client';
import { executeRpc } from '@/lib/supabase/rpc';
import { getErrorMessage } from '@/lib/supabase/errors';
const notification = z.object({project_id:z.string().uuid(),project_name:z.string(),project_code:z.string(),progress:z.number(),planned_completion_date:z.string(),days_remaining:z.number(),notification_type:z.enum(['project_overdue','project_due_today','project_due_soon']),notification_date:z.string()});
const response = z.object({popups_enabled:z.boolean(),total_count:z.number(),notifications:z.array(notification)});
const preference = z.object({deadline_popups_enabled:z.boolean()});
type Notice = z.infer<typeof notification>;
export default function DeadlineNotifications(){
 const {profile,isAuthenticated,refreshUserContext}=useAuth();
 const cache=useQueryClient();
 const [open,setOpen]=useState(true);
 const [busy,setBusy]=useState(false);
 const key=['deadline-notifications',profile?.id];
 const pref=useQuery({queryKey:['deadline-preference',profile?.id],enabled:!!profile&&isAuthenticated,queryFn:()=>executeRpc(supabase.rpc('get_deadline_notification_preference'),preference)});
 const notices=useQuery({queryKey:key,enabled:!!profile&&isAuthenticated&&pref.data?.deadline_popups_enabled===true,queryFn:()=>executeRpc(supabase.rpc('get_deadline_notifications',{p_limit:20}),response),refetchInterval:60000,refetchOnWindowFocus:true});
 async function toggle(){if(!pref.data||busy)return;setBusy(true);try{const next=await executeRpc(supabase.rpc('update_deadline_notification_preference',{p_enabled:!pref.data.deadline_popups_enabled}),preference);cache.setQueryData(['deadline-preference',profile?.id],next);await cache.invalidateQueries({queryKey:key});await refreshUserContext();if(next.deadline_popups_enabled)setOpen(true);}catch(e){toast.error(getErrorMessage(e));}finally{setBusy(false);}}
 async function dismiss(n:Notice){if(busy)return;setBusy(true);try{const {error}=await supabase.rpc('dismiss_deadline_notification',{p_project_id:n.project_id,p_notification_type:n.notification_type,p_notification_date:n.notification_date});if(error)throw error;}catch(e){toast.error(getErrorMessage(e));}finally{await cache.invalidateQueries({queryKey:key});setBusy(false);}}
 if(!profile||!isAuthenticated)return null;
 const enabled=pref.data?.deadline_popups_enabled===true;
 const items=enabled&&notices.data?.popups_enabled?notices.data.notifications:[];
 return <aside aria-label="Deadline notifications" className="fixed bottom-4 right-4 z-40 flex w-[min(23rem,calc(100vw-2rem))] flex-col items-end gap-2 pointer-events-none">
 {open&&<div className="pointer-events-auto w-full max-h-[65dvh] overflow-y-auto space-y-2 rounded-xl bg-background/95 p-2 shadow-lg border">
 <div className="flex items-center justify-between gap-2 px-2"><h2 className="font-semibold text-sm">Deadline reminders</h2><button type="button" aria-label="Minimize reminders" onClick={()=>setOpen(false)}><X size={18}/></button></div>
 <label className="flex items-center gap-2 px-2 text-sm"><input type="checkbox" checked={enabled} disabled={busy||!pref.data} onChange={()=>void toggle()}/> Enable deadline popups</label>
 {pref.isError?<button className="text-sm underline" onClick={()=>void pref.refetch()}>Could not load preference. Retry</button>:enabled&&notices.isError?<button className="text-sm underline" onClick={()=>void notices.refetch()}>Could not load reminders. Retry</button>:null}
 {enabled&&notices.isPending&&<p className="px-2 text-sm">Loading reminders…</p>}
 {enabled&&notices.isSuccess&&!items.length&&<p className="px-2 text-sm text-muted-foreground">No pending deadline reminders.</p>}
 {items.map(n=>{const severity=n.notification_type==='project_overdue'?'text-red-600 dark:text-red-400':n.notification_type==='project_due_today'?'text-orange-600 dark:text-orange-400':'text-blue-600 dark:text-blue-400';const days=n.days_remaining;return <article key={`${n.project_id}:${n.notification_type}:${n.notification_date}`} className="rounded-xl border bg-card p-3 shadow-sm motion-safe:transition-colors"><div className="flex items-center justify-between gap-2"><span className={`text-sm font-semibold ${severity}`}>{days<0?`Overdue by ${Math.abs(days)} day(s)`:days===0?'Due today':`Due in ${days} day(s)`}</span><button type="button" disabled={busy} aria-label={`Dismiss ${n.project_name} for today`} title="Dismiss for today" onClick={()=>void dismiss(n)}><X size={18}/></button></div><Link className="block space-y-2 rounded focus-visible:outline" to={`/projects/${encodeURIComponent(n.project_id)}`} onClick={()=>setOpen(false)}><p className="text-xs text-muted-foreground">{n.project_code} · {n.planned_completion_date}</p><p className="font-semibold break-words">{n.project_name}</p><div className="flex justify-between text-xs"><span>Overall progress</span><span>{n.progress}%</span></div><progress aria-label={`${n.project_name} progress`} className="block h-2 w-full accent-blue-600" max={100} value={Math.max(0,Math.min(100,n.progress))}/><span className="text-xs underline">View project</span></Link></article>;})}
 {enabled&&notices.data&&notices.data.total_count>items.length&&<p className="text-xs px-2">Showing {items.length} of {notices.data.total_count}. Dismiss items to see more.</p>}
 </div>}
 <button type="button" aria-expanded={open} onClick={()=>setOpen(v=>!v)} className="pointer-events-auto flex items-center gap-2 rounded-full border bg-card px-4 py-3 shadow-lg text-sm"><Bell size={18}/> Reminders {enabled&&notices.data?`(${notices.data.total_count})`:''}</button>
 </aside>;
}

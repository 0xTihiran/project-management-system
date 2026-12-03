import { useQuery } from '@tanstack/react-query';
import { ClipboardCheck, AlertCircle } from 'lucide-react';
import { z } from 'zod';
import { useAuth } from '@/features/auth/hooks/useAuth';
import { supabase } from '@/lib/supabase/client';
import { executeRpc } from '@/lib/supabase/rpc';
import { getErrorMessage } from '@/lib/supabase/errors';

const eligibility = z.object({status:z.string(),overall_progress:z.number(),planned_completion_date:z.string(),actual_start_date:z.string().nullable(),actual_completion_date:z.string().nullable(),latest_activity_completion_date:z.string().nullable(),maximum_actual_completion_date:z.string(),can_manage_project:z.boolean(),is_eligible:z.boolean(),can_complete:z.boolean(),blocker_count:z.number(),blockers:z.array(z.unknown()),snapshot_token:z.string().nullable()});
const button='rounded-lg border bg-card px-3 py-2 text-sm hover:bg-muted disabled:opacity-50';
function describeBlocker(value:unknown):string {
  if(typeof value==='string')return value;
  if(value && typeof value==='object'){
    return Object.entries(value).map(([key,val])=>`${key.replaceAll('_',' ')}: ${typeof val==='string'?val:JSON.stringify(val)}`).join(' · ');
  }
  return String(value);
}
export default function ProjectCompletionEligibility({id}:{id:string}){
  const {profile}=useAuth();
  const query=useQuery({queryKey:['project-completion-eligibility',profile?.id,id],queryFn:()=>executeRpc(supabase.rpc('get_project_completion_eligibility',{p_project_id:id}),eligibility)});
  return <section className="space-y-4 rounded-xl border bg-card p-5 shadow-sm">
    <header className="flex flex-wrap items-center justify-between gap-3"><h2 className="flex items-center gap-2 text-lg font-semibold"><ClipboardCheck size={20}/>Project completion readiness</h2><button type="button" className={button} disabled={query.isFetching} onClick={()=>void query.refetch()}>{query.isFetching?'Refreshing…':'Refresh readiness'}</button></header>
    {query.isPending?<p role="status">Checking completion requirements…</p>:query.isError?<p role="alert" className="text-red-600 dark:text-red-300">{getErrorMessage(query.error)}</p>:<>
      <div className="grid gap-3 sm:grid-cols-2"><div className="rounded-lg border p-3"><p className="text-sm text-muted-foreground">Overall project progress</p><p className="text-2xl font-semibold">{query.data.overall_progress}%</p><progress className="w-full accent-blue-600" max={100} value={query.data.overall_progress}/></div><div className="rounded-lg border p-3"><p className="text-sm text-muted-foreground">Completion readiness</p><p className="text-lg font-semibold">{query.data.status==='completed'?'Completed':query.data.status==='cancelled'?'Cancelled':query.data.is_eligible?'Eligible for completion':'Requirements outstanding'}</p></div></div>
      {query.data.status!=='completed'&&query.data.status!=='cancelled'&&<><p className="text-sm">Latest eligible activity completion: {query.data.latest_activity_completion_date??'Not recorded'}</p><p className="text-sm">Latest permissible actual completion date: {query.data.maximum_actual_completion_date}</p>{query.data.blocker_count>0&&<div className="space-y-2"><h3 className="flex items-center gap-2 font-medium"><AlertCircle size={18}/>{query.data.blocker_count} completion blocker(s)</h3><ul className="list-disc space-y-2 pl-5 text-sm">{query.data.blockers.map((b,i)=><li className="break-words" key={i}>{describeBlocker(b)}</li>)}</ul></div>}{!query.data.can_manage_project&&<p className="text-sm text-muted-foreground">Read only. Only authorized project managers can complete this project.</p>}</>}
    </>}
  </section>;
}

import { useQuery } from '@tanstack/react-query';
import { BarChart, Bar, LineChart, Line, XAxis, YAxis, CartesianGrid, Tooltip, Legend, ReferenceLine, ResponsiveContainer } from 'recharts';
import { RefreshCw } from 'lucide-react';
import { z } from 'zod';
import { useAuth } from '@/features/auth/hooks/useAuth';
import { supabase } from '@/lib/supabase/client';
import { executeRpc } from '@/lib/supabase/rpc';
import { getErrorMessage } from '@/lib/supabase/errors';
const dateSchema=z.string().regex(/^\d{4}-\d{2}-\d{2}$/);
const progress=z.number().min(0).max(100);
const stage=z.object({activity_id:z.string().uuid(),activity_name:z.string(),progress,is_eligible:z.boolean(),status:z.string()});
const schedule=z.object({activity_id:z.string().uuid(),stage_name:z.string(),planned_completion_date:dateSchema,actual_completion_date:dateSchema.nullable()});
const deadline=z.object({activity_id:z.string().uuid(),hierarchy_path:z.string(),planned_completion_date:dateSchema,days_remaining:z.number(),schedule_health:z.string(),progress});
const schema=z.object({as_of_date:dateSchema,summary:z.object({overall_progress:progress,schedule_health:z.string(),days_remaining:z.number(),total_activities:z.number(),total_stages:z.number(),completed:z.number(),overdue:z.number(),due_today:z.number(),due_soon:z.number()}),stage_progress:z.array(stage),stage_schedule:z.array(schedule),status_distribution:z.array(z.object({status:z.string(),count:z.number()})),schedule_health_distribution:z.array(z.object({schedule_health:z.string(),count:z.number()})),overdue_activities:z.array(deadline),upcoming_activities:z.array(deadline)});
const panel='min-w-0 rounded-2xl border bg-card p-5';
const label=(s:string)=>s.replaceAll('_',' ').replace(/^./,c=>c.toUpperCase());
const day=(s:string)=>Date.parse(s+'T00:00:00Z')/86400000;
const date=(n:number)=>new Intl.DateTimeFormat('en-LK',{day:'numeric',month:'short',year:'numeric',timeZone:'UTC'}).format(new Date(n*86400000));
const tick={fill:'var(--muted-foreground)',fontSize:11};
const tooltip={background:'var(--card)',color:'var(--foreground)',border:'1px solid var(--border)',borderRadius:8};
function Deadlines({title,items}:{title:string;items:z.infer<typeof deadline>[]}){return <section className={panel}><h3 className="font-semibold">{title}</h3><p className="mb-3 text-xs text-muted-foreground">Up to 10 activities, ordered by planned completion.</p>{items.length===0?<p className="text-sm text-muted-foreground">No activities to display.</p>:<div className="divide-y">{items.map(a=><article key={a.activity_id} className="space-y-2 py-3"><p className="break-words text-sm font-medium">{a.hierarchy_path}</p><div className="flex flex-wrap justify-between gap-2 text-xs text-muted-foreground"><span>{date(day(a.planned_completion_date))}</span><span>{a.days_remaining<0?`${-a.days_remaining} days overdue`:a.days_remaining===0?'Due today':`${a.days_remaining} days remaining`}</span></div><div className="flex items-center gap-2"><progress className="h-2 w-full accent-blue-600" max={100} value={a.progress} aria-label={`${a.hierarchy_path} progress`}/><span className="text-xs">{a.progress}%</span></div></article>)}</div>}</section>;}
export function ProjectMonitoring({id}:{id:string}){
 const {profile,preferences}=useAuth();
 const q=useQuery({queryKey:['project-dashboard',profile?.id,id],queryFn:()=>executeRpc(supabase.rpc('get_project_dashboard',{p_project_id:id}),schema),enabled:!!profile?.id});
 const animate=!(preferences?.reduced_motion??false)&&!window.matchMedia('(prefers-reduced-motion: reduce)').matches;
 if(q.isPending)return <section className={panel} role="status">Loading project monitoring…</section>;
 if(!q.data)return <section className={panel} role="alert"><p>{getErrorMessage(q.error)}</p><button className="mt-3 rounded-lg border px-3 py-2" onClick={()=>void q.refetch()}>Retry</button></section>;
 const d=q.data,s=d.summary;
 const stages=d.stage_progress.map((a,i)=>({...a,key:`${i+1}. ${a.activity_name}`,displayProgress:a.is_eligible?a.progress:null}));
 const eligible=new Set(d.stage_progress.filter(a=>a.is_eligible&&a.status!=='cancelled').map(a=>a.activity_id));
 const dates=d.stage_schedule.filter(a=>eligible.has(a.activity_id)).map(a=>({name:a.stage_name,planned:day(a.planned_completion_date),actual:a.actual_completion_date?day(a.actual_completion_date):null}));
 const today=day(d.as_of_date);
 const total=dates.length;
 const percent=(count:number)=>total?Math.round(count/total*1000)/10:0;
 const plannedDays=dates.map(a=>a.planned).sort((a,b)=>a-b);
 const actualDays=dates.flatMap(a=>a.actual!==null&&a.actual<=today?[a.actual]:[]).sort((a,b)=>a-b);
 const min=Math.min(today,...plannedDays,...actualDays)-1;
 const max=Math.max(today,...plannedDays,...actualDays)+1;
 const timeline=[...new Set([min,today,max,...plannedDays,...actualDays])].sort((a,b)=>a-b);
 let pi=0,ai=0;
 const curve=timeline.map(t=>{while(pi<plannedDays.length&&plannedDays[pi]<=t)pi++;while(ai<actualDays.length&&actualDays[ai]<=t)ai++;return {day:t,planned:percent(pi),actual:t<=today?percent(ai):null};});
 const plannedToday=percent(plannedDays.filter(t=>t<=today).length);
 const actualToday=percent(actualDays.length);
 const variance=Math.round((actualToday-plannedToday)*10)/10;
 return <section className="space-y-4"><header className="flex flex-wrap items-center justify-between gap-3"><div><h2 className="text-xl font-semibold">Project monitoring</h2><p className="text-xs text-muted-foreground">As of {date(day(d.as_of_date))} · {label(s.schedule_health)}</p></div><button className="flex items-center gap-2 rounded-lg border bg-card px-3 py-2 text-sm disabled:opacity-50" disabled={q.isFetching} onClick={()=>void q.refetch()}><RefreshCw size={16} className={q.isFetching?'motion-safe:animate-spin':''}/>Refresh</button></header>{q.isError&&<p role="alert" className="text-sm text-destructive">Refresh failed. Showing previously loaded data.</p>}<div className="grid gap-3 sm:grid-cols-3">{[{name:'Completed activities',value:s.completed,tone:'from-emerald-100 dark:from-emerald-950'},{name:'Due soon / today',value:s.due_soon+s.due_today,tone:'from-amber-100 dark:from-amber-950'},{name:'Overdue activities',value:s.overdue,tone:'from-rose-100 dark:from-rose-950'}].map(a=><div key={a.name} className={`${panel} bg-linear-to-br ${a.tone} to-card`}><p className="text-sm">{a.name}</p><p className="mt-2 text-3xl font-semibold tabular-nums">{a.value}</p></div>)}</div><section className={panel}><h3 className="font-semibold">Main stage progress</h3><p className="mb-4 text-xs text-muted-foreground">Calculated by the database. Ineligible stages have no progress bar.</p>{stages.length===0?<p>No stages yet.</p>:<><div className="overflow-x-auto"><div style={{minWidth:Math.max(320,stages.length*90),height:300}} role="img" aria-label={stages.map(a=>`${a.activity_name}: ${a.displayProgress===null?'Not eligible':`${a.progress}%`}`).join(', ')}><ResponsiveContainer width="100%" height="100%"><BarChart data={stages}><CartesianGrid stroke="var(--border)"/><XAxis dataKey="key" tick={tick} tickFormatter={v=>String(v).slice(0,18)} interval={0}/><YAxis domain={[0,100]} tick={tick} unit="%"/><Tooltip contentStyle={tooltip}/><Bar dataKey="displayProgress" name="Progress (%)" fill="#2563eb" radius={[5,5,0,0]} isAnimationActive={animate}/></BarChart></ResponsiveContainer></div></div><div className="mt-3 grid gap-2 sm:grid-cols-2">{stages.map(a=><div key={a.activity_id} className="flex justify-between gap-3 text-sm"><span className="break-words">{a.key}</span><span className="shrink-0">{a.is_eligible?`${a.progress}%`:label(a.status)+' / excluded'}</span></div>)}</div></>}</section><section className={panel}>
 <h3 className="text-lg font-semibold">Planned vs. actual progress</h3>
 <p className="mb-4 text-xs text-muted-foreground">Cumulative completion of eligible main stages, equally weighted. Partial stage progress is not included.</p>
 {total===0?<p className="text-sm text-muted-foreground">No eligible stages with planned dates yet.</p>:<>
 <div className="mb-5 grid gap-3 sm:grid-cols-3">
 <div className="rounded-xl border p-3"><p className="text-sm text-muted-foreground">Planned to date</p><p className="text-2xl font-semibold tabular-nums text-blue-600 dark:text-blue-400">{plannedToday}%</p></div>
 <div className="rounded-xl border p-3"><p className="text-sm text-muted-foreground">Actual completion</p><p className="text-2xl font-semibold tabular-nums text-amber-600 dark:text-amber-400">{actualToday}%</p></div>
 <div className="rounded-xl border p-3"><p className="text-sm text-muted-foreground">Progress variance</p><p className={`text-2xl font-semibold tabular-nums ${variance<0?'text-red-600 dark:text-red-400':variance>0?'text-emerald-600 dark:text-emerald-400':'text-foreground'}`}>{variance>0?'+':''}{variance} pp</p></div>
 </div>
 <div className="h-80 min-w-0 sm:h-96" role="img" aria-label={`Cumulative stage completion: planned ${plannedToday} percent, actual ${actualToday} percent as of ${d.as_of_date}`}>
 <ResponsiveContainer width="100%" height="100%"><LineChart data={curve} margin={{top:24,right:18,bottom:8,left:0}}>
 <CartesianGrid stroke="var(--border)" strokeDasharray="4 4" vertical={false}/>
 <XAxis dataKey="day" type="number" domain={[min,max]} tick={tick} tickFormatter={v=>date(Number(v))} minTickGap={32}/>
 <YAxis domain={[0,100]} ticks={[0,20,40,60,80,100]} tick={tick} unit="%" width={48}/>
 <Tooltip contentStyle={tooltip} labelFormatter={v=>date(Number(v))} formatter={v=>`${v}%`}/><Legend/>
 <ReferenceLine x={today} stroke="var(--muted-foreground)" strokeDasharray="4 4" label={{value:'Today',position:'insideTopRight',fill:'var(--muted-foreground)',fontSize:11}}/>
 <Line type="stepAfter" dataKey="planned" name="Planned" stroke="#3b82f6" strokeWidth={3} dot={false} isAnimationActive={animate}/>
 <Line type="stepAfter" dataKey="actual" name="Actual" stroke="#f59e0b" strokeWidth={3} dot={false} connectNulls={false} isAnimationActive={animate}/>
 </LineChart></ResponsiveContainer></div>
 <details className="mt-4 rounded-lg border p-3"><summary className="cursor-pointer text-sm font-medium">Stage completion dates</summary><div className="mt-3 overflow-x-auto"><table className="w-full text-left text-sm"><thead><tr><th className="p-2">Stage</th><th className="p-2">Planned</th><th className="p-2">Actual</th></tr></thead><tbody>{dates.map((a,i)=><tr key={i} className="border-t"><td className="p-2">{a.name}</td><td className="whitespace-nowrap p-2">{date(a.planned)}</td><td className="whitespace-nowrap p-2">{a.actual===null?'Not recorded':date(a.actual)}</td></tr>)}</tbody></table></div></details>
 </>}
 </section><div className="grid gap-4 xl:grid-cols-2"><Deadlines title="Upcoming activity deadlines" items={d.upcoming_activities}/><Deadlines title="Overdue activities" items={d.overdue_activities}/></div></section>;
}
import { useQuery } from '@tanstack/react-query';
import { FolderKanban, Activity, CheckCircle2, AlertTriangle, RefreshCw, Plus } from 'lucide-react';
import { Link } from 'react-router-dom';
import { ROUTES, routePaths } from '@/config/routes';
import { getPortfolioDashboard } from '@/features/dashboard/portfolio';
import { TenderProjectCard } from '@/features/dashboard/components/TenderProjectCard';
import { useAuth } from '@/features/auth/hooks/useAuth';
import { getErrorMessage } from '@/lib/supabase/errors';
const date = (value:string) => new Intl.DateTimeFormat('en-GB',{day:'2-digit',month:'short',year:'numeric',timeZone:'Asia/Colombo'}).format(new Date(value));
export default function DashboardPage(){
 const {user,profile,permissions}=useAuth();
 const query=useQuery({queryKey:['portfolio-dashboard',user?.id],queryFn:getPortfolioDashboard,enabled:!!user?.id});
 if(query.isPending)return <div role="status" className="space-y-4" aria-label="Loading dashboard"><div className="h-10 w-56 animate-pulse rounded bg-muted"/><div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">{[0,1,2,3].map(i=><div key={i} className="h-32 animate-pulse rounded-2xl bg-muted"/>)}</div></div>;
 if(query.isError && !query.data)return <section role="alert" className="rounded-2xl border bg-card p-6"><h1 className="font-semibold">Unable to load dashboard</h1><p className="my-3 text-sm text-muted-foreground">{getErrorMessage(query.error)}</p><button className="rounded-lg bg-primary px-4 py-2 text-primary-foreground" onClick={()=>void query.refetch()}>Retry</button></section>;
 const data=query.data; if(!data)return null;
 const s=data.summary;
 const cards=[{name:'Total projects',value:s.total_projects,icon:FolderKanban,style:'from-blue-100 to-cyan-50 dark:from-blue-950 dark:to-slate-900'},{name:'Active projects',value:s.in_progress+s.under_review+s.on_hold+s.blocked,icon:Activity,style:'from-violet-100 to-indigo-50 dark:from-violet-950 dark:to-slate-900'},{name:'Completed',value:s.completed,icon:CheckCircle2,style:'from-emerald-100 to-teal-50 dark:from-emerald-950 dark:to-slate-900'},{name:'Overdue',value:s.overdue,icon:AlertTriangle,style:'from-rose-100 to-orange-50 dark:from-rose-950 dark:to-slate-900'}];
 return <div className="space-y-6">
<header className="flex flex-wrap items-center justify-between gap-3"><div><h1 className="text-2xl font-semibold tracking-tight">Tender Project Dashboard</h1><p className="text-sm text-muted-foreground">{profile?.full_name} · As of {date(data.as_of_date)}</p></div><div className="flex flex-wrap gap-2">{permissions?.can_create_projects && <Link to={ROUTES.createProject} className="flex items-center gap-2 rounded-lg bg-primary px-4 py-2 text-sm font-medium text-primary-foreground"><Plus size={16}/>New Project</Link>}<button type="button" disabled={query.isFetching} onClick={()=>void query.refetch()} className="flex items-center gap-2 rounded-lg border bg-card px-3 py-2 text-sm disabled:opacity-50"><RefreshCw size={16} className={query.isFetching?'animate-spin':''}/>Refresh</button></div></header>
{query.isError&&<p role="alert" className="text-sm text-destructive">Refresh failed. Showing previously loaded data.</p>}
<div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">{cards.map(({name,value,icon:Icon,style})=><section key={name} className={`rounded-2xl border bg-linear-to-br p-5 ${style}`}><div className="flex items-center justify-between gap-2 text-sm font-medium"><span>{name}</span><Icon size={22}/></div><p className="mt-4 text-4xl font-semibold tabular-nums">{value}</p></section>)}</div>
<section className="space-y-4"><div className="flex items-center justify-between"><h2 className="text-lg font-semibold">Tender Projects</h2><span className="text-sm text-muted-foreground">{data.projects.length} projects</span></div>{data.projects.length===0?<p className="rounded-xl border bg-card p-8 text-center text-muted-foreground">No projects available.</p>:<div className="grid gap-4 xl:grid-cols-2">{data.projects.map(p=><TenderProjectCard key={p.project_id} project={p} today={data.as_of_date}/>)}</div>}</section>
<details className="rounded-xl border bg-card p-4"><summary className="cursor-pointer font-medium">Upcoming deadlines ({data.upcoming_deadlines.length})</summary><div className="mt-3 space-y-2">{data.upcoming_deadlines.length===0?<p className="text-sm text-muted-foreground">No upcoming deadlines.</p>:data.upcoming_deadlines.map(p=><Link key={p.project_id} to={routePaths.projectDetails(p.project_id)} className="flex flex-wrap justify-between gap-2 rounded-lg border p-3 text-sm hover:bg-muted"><span>{p.project_name}</span><span>{date(p.planned_completion_date)}</span></Link>)}</div></details>
</div>;
}

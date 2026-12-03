import { Link } from 'react-router-dom';
import { ChevronRight } from 'lucide-react';
import { routePaths } from '@/config/routes';
import type { TenderProject } from '@/features/dashboard/portfolio';
const colors: Record<string,string> = {not_started:'#94a3b8',in_progress:'#3b82f6',under_review:'#8b5cf6',on_hold:'#d97706',blocked:'#b91c1c',completed:'#16a34a',completed_late:'#ea580c',overdue:'#e11d48',cancelled:'#64748b'};
const label=(v:string)=>v.replaceAll('_',' ').replace(/^./,c=>c.toUpperCase());
const days=(a:string,b:string)=>Math.round((Date.parse(a)-Date.parse(b))/86400000);
const date=(v:string)=>new Intl.DateTimeFormat('en-GB',{day:'2-digit',month:'short',year:'numeric',timeZone:'UTC'}).format(new Date(v));
function displayStatus(p:{status:string; schedule_health:string; actual_completion_date:string|null;planned_completion_date:string|null}) {
 if(p.status==='completed') return p.actual_completion_date&&p.planned_completion_date&&p.actual_completion_date>p.planned_completion_date?'completed_late':'completed';
 if(p.status==='cancelled') return 'cancelled';
 return p.schedule_health==='overdue'?'overdue':p.status;
}
export function TenderProjectCard({project:p,today}:{project:TenderProject;today:string}) {
 const stages=p.stages;
 const completed=stages.filter(s=>s.status==='completed').length;
 const overdue=stages.filter(s=>displayStatus(s)==='overdue');
 const next=stages.find(s=>s.status!=='completed'&&s.status!=='cancelled');
 const delay=Math.max(0,...overdue.map(s=>s.planned_completion_date?days(today,s.planned_completion_date):0));
 const status=displayStatus(p);
 return <Link to={routePaths.projectDetails(p.project_id)} className="block min-w-0 space-y-4 rounded-2xl border bg-card p-3 sm:p-5 text-card-foreground shadow-sm transition-colors hover:border-primary/60 focus-visible:outline-2 focus-visible:outline-primary">
 <div className="flex items-center justify-between gap-3"><div className="min-w-0"><p className="text-xs text-muted-foreground">{p.project_code}</p><h3 className="break-words text-lg font-semibold">{p.project_name}</h3><span className="pms-status-badge gap-2"><span className="size-2 rounded-full" style={{backgroundColor:colors[status]}}/>{label(status)}</span></div><svg className="size-16 shrink-0 sm:size-20" viewBox="0 0 100 100" role="img" aria-label={`${p.progress}% progress`}><circle cx="50" cy="50" r="41" fill="none" stroke="var(--muted)" strokeWidth="8"/><circle cx="50" cy="50" r="41" fill="none" stroke="#2563eb" strokeWidth="8" strokeLinecap="round" pathLength="100" strokeDasharray={`${p.progress} 100`} transform="rotate(-90 50 50)"/><text x="50" y="55" textAnchor="middle" fontSize="19" fontWeight="600" fill="currentColor">{p.progress}%</text></svg></div>
 <div className="grid grid-cols-3 gap-2 border-t pt-4"><div><p className="text-xs text-muted-foreground">Completed stages</p><p className="text-lg font-semibold tabular-nums sm:text-xl">{completed}/{stages.length}</p></div><div><p className="text-xs text-muted-foreground">Overdue stages</p><p className="text-lg font-semibold tabular-nums sm:text-xl">{overdue.length}</p></div><div><p className="text-xs text-muted-foreground">Max stage delay</p><p className="text-lg font-semibold tabular-nums sm:text-xl">+{delay}<span className="text-xs"> days</span></p></div></div>
 {stages.length>0?<div className="flex flex-wrap gap-1" aria-label="Stage status indicators">{stages.map(s=><span key={s.id} className="h-2 min-w-1 flex-1 rounded-sm" style={{backgroundColor:colors[displayStatus(s)]}} title={`${s.name}: ${label(displayStatus(s))}`} />)}</div>:<p className="text-xs text-muted-foreground">No stages created yet.</p>}
 <div className="flex items-center justify-between gap-2 rounded-xl bg-muted/60 p-3"><div className="min-w-0"><p className="text-xs text-muted-foreground">Next stage</p><p className="break-words text-sm font-medium">{next?.name??'No pending stages'}</p>{next&&<p className="text-xs text-muted-foreground">{next.planned_completion_date?date(next.planned_completion_date):'No planned date yet'}{next.planned_completion_date&&displayStatus(next)==='overdue'?` · ${Math.max(0,days(today,next.planned_completion_date))} days late`:''}</p>}</div><ChevronRight size={18} className="shrink-0"/></div>
 </Link>;
}

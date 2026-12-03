import { useQuery } from '@tanstack/react-query';
import { z } from 'zod';
import { toast } from 'sonner';
import { useAuth } from '@/features/auth/hooks/useAuth';
import { supabase } from '@/lib/supabase/client';
import { executeRpc } from '@/lib/supabase/rpc';
import { getErrorMessage } from '@/lib/supabase/errors';

type Project = {name:string;project_code:string;status:string;planned_start_date:string;planned_completion_date:string;actual_start_date:string|null;actual_completion_date:string|null;description:string|null};
const schema=z.object({activities:z.array(z.object({activity_id:z.string(),parent_id:z.string().nullable(),name:z.string(),depth:z.number(),status:z.string(),progress:z.number(),planned_completion_date:z.string().nullable(),actual_completion_date:z.string().nullable()}))});
const esc=(v:unknown)=>String(v??'').replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/g,'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&apos;'}[c]??c));
const variance=(planned:string|null,actual:string|null)=>planned&&actual?Math.round((Date.parse(actual)-Date.parse(planned))/86400000):'';
export default function ProjectSnapshotExport({id,project,progress}:{id:string;project:Project;progress:number}){
 const {profile}=useAuth();
 const query=useQuery({queryKey:['project-export-activities',profile?.id,id],queryFn:()=>executeRpc(supabase.rpc('get_project_activities',{p_project_id:id}),schema)});
 function exportReport(format:'pdf'|'excel'){
  if(!query.data)return;
  const summary=[['Project',project.name],['Code',project.project_code],['Status',project.status],['Progress (%)',progress],['Description',project.description],['Planned start',project.planned_start_date],['Actual start',project.actual_start_date],['Planned completion',project.planned_completion_date],['Actual completion',project.actual_completion_date],['Variance (days)',variance(project.planned_completion_date,project.actual_completion_date)],['Exported at',new Date().toLocaleString('en-LK',{timeZone:'Asia/Colombo'})]];
  const activities=[['Stage / subpart','Level','Status','Progress (%)','Planned completion','Actual completion','Variance (days)'],...query.data.activities.map(a=>['  '.repeat(Math.min(20,Math.max(0,a.depth)))+a.name,a.depth,a.status,a.progress,a.planned_completion_date,a.actual_completion_date,variance(a.planned_completion_date,a.actual_completion_date)])];
  if(format==='pdf'){
   const win=window.open('','_blank');if(!win){toast.error('Allow pop-ups to print the report.');return;}win.opener=null;
   const table=(rows:unknown[][])=>'<table>'+rows.map(r=>'<tr>'+r.map(v=>'<td>'+esc(v)+'</td>').join('')+'</tr>').join('')+'</table>';
   win.document.write('<!doctype html><html><head><meta charset="utf-8"><title>'+esc(project.name)+' - Project report</title><style>@page{size:A4 landscape;margin:14mm}body{font:12px Arial;color:#172b43}h1{font-size:24px}table{width:100%;border-collapse:collapse;margin-bottom:20px}td{border:1px solid #cbd5e1;padding:7px;white-space:pre-wrap;overflow-wrap:anywhere}tr{break-inside:avoid}</style></head><body><h1>Project progress report</h1><p>Current project export — not a formal closure record.</p>'+table(summary)+'<h2>Stages and subparts</h2>'+table(activities)+'</body></html>');win.document.close();win.focus();win.print();return;
  }
  const sheet=(name:string,rows:unknown[][])=>`<Worksheet ss:Name="${name}"><Table>${rows.map(r=>'<Row>'+r.map(v=>`<Cell><Data ss:Type="${typeof v==='number'?'Number':'String'}">${esc(v)}</Data></Cell>`).join('')+'</Row>').join('')}</Table></Worksheet>`;
  const xml='<?xml version="1.0" encoding="UTF-8"?><?mso-application progid="Excel.Sheet"?><Workbook xmlns="urn:schemas-microsoft-com:office:spreadsheet" xmlns:ss="urn:schemas-microsoft-com:office:spreadsheet">'+sheet('Project',summary)+sheet('Activities',activities)+'</Workbook>';
  const url=URL.createObjectURL(new Blob([xml],{type:'application/xml'}));const link=document.createElement('a');link.href=url;link.download=project.project_code.replace(/[^a-zA-Z0-9_-]/g,'_')+'-report.xml';document.body.appendChild(link);link.click();link.remove();window.setTimeout(()=>URL.revokeObjectURL(url),1000);
 }
 return <section className="space-y-3 rounded-xl border bg-card p-4"><h2 className="font-semibold">Project reports</h2><p className="text-sm text-muted-foreground">Export current progress at any project status. Formal report history is separate.</p>{query.isError?<p role="alert">{getErrorMessage(query.error)} <button className="underline" onClick={()=>void query.refetch()}>Retry</button></p>:<div className="flex flex-wrap gap-2"><button type="button" disabled={!query.data||query.isFetching} className="rounded-lg border px-4 py-2 text-sm disabled:opacity-50" onClick={()=>exportReport('pdf')}>PDF / Print</button><button type="button" disabled={!query.data||query.isFetching} className="rounded-lg border px-4 py-2 text-sm disabled:opacity-50" onClick={()=>exportReport('excel')}>Excel report (.xml)</button></div>}</section>;
}

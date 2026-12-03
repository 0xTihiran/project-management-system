export const workflowStatuses = ['not_started','in_progress','under_review','on_hold','blocked','completed','cancelled'] as const;
export type WorkflowStatus = typeof workflowStatuses[number];
export const displayStatuses = [...workflowStatuses,'completed_late','overdue'] as const;
export type DisplayStatus = typeof displayStatuses[number];
export const statusLabel = (s: string) => s.replaceAll('_',' ').replace(/^./, c => c.toUpperCase());
export function applicationToday(): string {
  const parts = new Intl.DateTimeFormat('en-GB',{timeZone:'Asia/Colombo',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(new Date());
  const part = (type: string) => parts.find(p=>p.type===type)?.value ?? '';
  return `${part('year')}-${part('month')}-${part('day')}`;
}
export function displayStatus(status: WorkflowStatus, planned: string | null, actual: string | null): DisplayStatus {
  if(status==='cancelled') return status;
  if(status==='completed') return planned && actual && actual>planned ? 'completed_late' : status;
  return planned && planned<applicationToday() ? 'overdue' : status;
}
export const statusTone: Record<DisplayStatus,string> = {
  not_started:'text-slate-600 dark:text-slate-400', in_progress:'text-blue-700 dark:text-blue-400', under_review:'text-purple-700 dark:text-purple-400', on_hold:'text-amber-700 dark:text-amber-400', blocked:'text-red-700 dark:text-red-400', completed:'text-emerald-700 dark:text-emerald-400', completed_late:'text-orange-700 dark:text-orange-400', overdue:'text-rose-700 dark:text-rose-400', cancelled:'text-slate-500 dark:text-slate-400'
};

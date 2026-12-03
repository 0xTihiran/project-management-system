import { z } from 'zod';
import { supabase } from '@/lib/supabase/client';
import { executeRpc } from '@/lib/supabase/rpc';
export const status = z.enum(['not_started','in_progress','under_review','on_hold','blocked','completed','cancelled']);
export const priority = z.enum(['low','medium','high','critical']);
export const health = z.enum(['on_track','due_soon','due_today','overdue','completed','cancelled']);
export const sort = z.enum(['updated_at','created_at','name','project_code','planned_completion_date']);
const project = z.object({id:z.string().uuid(),project_code:z.string(),name:z.string(),description:z.string().nullable(),department:z.string().nullable(),category:z.string().nullable(),priority,status,project_manager_id:z.string().uuid(),project_manager_name:z.string(),planned_start_date:z.string(),planned_completion_date:z.string(),actual_start_date:z.string().nullable(),actual_completion_date:z.string().nullable(),overall_progress:z.number().min(0).max(100),schedule_health:health,days_remaining:z.number().int(),can_manage_project:z.boolean(),created_at:z.string(),updated_at:z.string()});
const response = z.object({projects:z.array(project),total_count:z.number().int().nonnegative(),limit:z.number().int().positive(),offset:z.number().int().nonnegative(),has_more:z.boolean(),sort_by:sort,sort_direction:z.enum(['asc','desc'])});
export type Project = z.infer<typeof project>;
export type Filters = {search:string;status:z.infer<typeof status>|'';priority:z.infer<typeof priority>|'';health:z.infer<typeof health>|'';sort:z.infer<typeof sort>;direction:'asc'|'desc';limit:number;offset:number};
export function listProjects(f:Filters){return executeRpc(supabase.rpc('list_projects',{p_search:f.search||undefined,p_status:f.status||undefined,p_priority:f.priority||undefined,p_schedule_health:f.health||undefined,p_sort_by:f.sort,p_sort_direction:f.direction,p_limit:f.limit,p_offset:f.offset}),response);}

import { z } from 'zod';
import { supabase } from '@/lib/supabase/client';
import { executeRpc } from '@/lib/supabase/rpc';
const count = z.number().int().nonnegative();
const progress = z.number().min(0).max(100);
const status = z.enum(['not_started','in_progress','under_review','on_hold','blocked','completed','cancelled']);
const priority = z.enum(['low','medium','high','critical']);
const health = z.enum(['on_track','due_soon','due_today','overdue','completed','cancelled']);
const project = z.object({project_id:z.string().uuid(),project_code:z.string(),project_name:z.string(),priority,status,planned_completion_date:z.string(),progress,schedule_health:health,days_remaining:z.number().int()});
const stage = z.object({id:z.string().uuid(),name:z.string(),status,planned_completion_date:z.string().nullable(),actual_completion_date:z.string().nullable(),schedule_health:health});
const tenderProject = project.extend({actual_completion_date:z.string().nullable(),stages:z.array(stage)});
export type TenderProject = z.infer<typeof tenderProject>;
export const portfolioSchema = z.object({user_id:z.string().uuid(),role:z.enum(['project_manager','technical_evaluation_team']),as_of_date:z.string(),projects:z.array(tenderProject),summary:z.object({total_projects:count,not_started:count,in_progress:count,under_review:count,on_hold:count,blocked:count,completed:count,cancelled:count,overdue:count,due_today:count,due_soon:count,on_track:count,overall_progress:progress}),status_distribution:z.array(z.object({status,count})),priority_distribution:z.array(z.object({priority,count})),schedule_health_distribution:z.array(z.object({schedule_health:health,count})),upcoming_deadlines:z.array(project),overdue_projects:z.array(project),recent_projects:z.array(project.extend({updated_at:z.string()}))});
export type PortfolioProject = z.infer<typeof project>;
export function getPortfolioDashboard(){return executeRpc(supabase.rpc('get_portfolio_dashboard'),portfolioSchema);}
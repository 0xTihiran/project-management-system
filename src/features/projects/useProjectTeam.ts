import { useQuery } from '@tanstack/react-query';
import { z } from 'zod';
import { useAuth } from '@/features/auth/hooks/useAuth';
import { supabase } from '@/lib/supabase/client';
import { executeRpc } from '@/lib/supabase/rpc';


const person = z.object({user_id:z.string().uuid(),full_name:z.string(),role:z.enum(['project_manager','technical_evaluation_team']),department:z.string().nullable(),designation:z.string().nullable(),is_active:z.boolean()});

const teamSchema=z.object({project_owner:person,members:z.array(person),member_count:z.number(),can_manage_team:z.boolean(),snapshot_token:z.string().nullable()});

export function useProjectTeam(id:string){const {profile}=useAuth();return useQuery({queryKey:['project-team',profile?.id,id],queryFn:()=>executeRpc(supabase.rpc('get_project_team',{p_project_id:id}),teamSchema),enabled:!!profile?.id});}


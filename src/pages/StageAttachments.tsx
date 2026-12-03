import { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { z } from 'zod';
import { useAuth } from '@/features/auth/hooks/useAuth';
import { supabase } from '@/lib/supabase/client';
import { executeRpc } from '@/lib/supabase/rpc';
import { getErrorMessage } from '@/lib/supabase/errors';
import AttachmentUpload from './AttachmentUpload';
import { AttachmentRow } from './ProjectAttachments';
const schema=z.object({attachment_id:z.string().uuid(),original_file_name:z.string(),storage_bucket:z.literal('project-attachments'),storage_path:z.string(),file_size_bytes:z.number(),description:z.string().nullable(),uploaded_by_name:z.string().nullable(),uploaded_at:z.string(),snapshot_token:z.string(),can_manage:z.boolean()});

export default function StageAttachments({id,activity,showUpload}:{id:string;activity:string;showUpload:boolean}){
 const {profile}=useAuth(); const [offset,setOffset]=useState(0);
 const q=useQuery({queryKey:['attachments',profile?.id,id,activity,offset],queryFn:()=>executeRpc(supabase.rpc('list_attachments',{p_project_id:id,p_activity_id:activity,p_limit:24,p_offset:offset}),z.object({attachments:z.array(schema),total_count:z.number(),has_more:z.boolean()}))});
 if(!showUpload&&q.isSuccess&&!q.data.total_count)return null;
 return <section className="mt-3 space-y-2 border-t pt-3"><h3 className="text-sm font-medium">Attachments</h3>{showUpload&&<AttachmentUpload id={id} activity={activity}/>}{q.isPending?<p className="text-sm">Loading files…</p>:q.isError?<p role="alert">{getErrorMessage(q.error)} <button type="button" onClick={()=>void q.refetch()}>Retry</button></p>:<>{q.data.attachments.map(a=><AttachmentRow key={a.attachment_id+':'+a.snapshot_token} id={id} a={a}/>)}{!q.data.attachments.length&&<p className="text-xs text-muted-foreground">No files on this page.</p>}{(offset>0||q.data.has_more)&&<div className="flex gap-3 text-sm"><button type="button" disabled={!offset} onClick={()=>setOffset(v=>Math.max(0,v-24))}>Previous</button><button type="button" disabled={!q.data.has_more} onClick={()=>setOffset(v=>v+24)}>Next</button></div>}</>}</section>;
}

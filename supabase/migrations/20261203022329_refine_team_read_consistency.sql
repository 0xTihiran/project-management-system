-- Consistent statement-level snapshots for team reads.

alter function public.get_project_team(uuid)
stable;

alter function public.get_assignable_project_users(
    uuid, text, integer, integer
)
stable;


-- Preserve restricted execution permissions.

revoke all on function
    public.get_project_team(uuid)
from public, anon, authenticated;

revoke all on function
    public.get_assignable_project_users(
        uuid, text, integer, integer
    )
from public, anon, authenticated;

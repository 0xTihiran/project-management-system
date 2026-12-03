revoke all on function
    public.prepare_custom_field_creation(
        uuid, public.custom_field_scope
    )
from public, anon, authenticated;

grant execute on function
    public.prepare_custom_field_creation(
        uuid, public.custom_field_scope
    )
to authenticated;
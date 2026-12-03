$migration = Get-ChildItem "supabase/migrations/*_fix_attachment_custom_field_assignment.sql" |
    Sort-Object Name -Descending |
    Select-Object -First 1

Copy-Item `
    "$HOME\Downloads\fix_attachment_custom_field_assignment.sql" `
    -Destination $migration.FullName `
    -Force

SELECT
    u.email,
    p.id,
    p.full_name,
    p.role,
    p.is_active
FROM public.profiles p
JOIN auth.users u
    ON u.id = p.id
WHERE u.email IN (
    'pm.test@example.com',
    'pm2.test@example.com',
    'tet.test@example.com',
    'tet.inactive@example.com'
)
ORDER BY u.email;

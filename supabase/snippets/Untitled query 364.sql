
BEGIN;

SELECT set_config(
    'request.jwt.claim.sub',
    (
        SELECT p.id::text
        FROM public.profiles p
        JOIN auth.users u ON u.id = p.id
        WHERE u.email = 'pm.test@example.com'
    ),
    true
);

SELECT jsonb_pretty(
    public.get_portfolio_dashboard()
) AS portfolio_dashboard;

ROLLBACK;

# PMS Database Development

## Environment

- Supabase PostgreSQL
- Local development using Docker
- Hosted Supabase database
- Version-controlled SQL migrations

## Local Commands

npm run db:start
npm run db:stop
npm run db:status
npm run db:migrate
npm run db:lint
npm run db:types

## Migration Rules

1. Create database changes as SQL migrations.
2. Review every migration before execution.
3. Apply migrations locally first.
4. Validate constraints, functions and triggers.
5. Verify role permissions and RLS policies.
6. Commit verified migrations to Git.
7. Deploy to the hosted database only after approval.

## Database Protection

- Never reset the hosted database during development.
- Never expose privileged API keys in frontend code.
- Never modify previously deployed migration files.
- Use new migrations for subsequent schema changes.
- Preserve immutable planned dates.
- Preserve Audit History.
- Use soft deletion for projects and activities.
- Enforce authorization at the database level.

## Reporting

Schedule variance graphs and variance values
are available in completed project reports only.

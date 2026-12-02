# Project Management System v4.1

## Architecture

The application uses a feature-based modular architecture.

## Frontend

- React
- TypeScript
- Vite
- Tailwind CSS v4
- shadcn/ui
- Motion for React
- Lucide React
- React Router
- TanStack Query
- TanStack Table
- Zustand
- React Hook Form
- Zod
- Recharts
- Sonner

## Backend

- Supabase Authentication
- PostgreSQL
- Row Level Security
- Database functions
- Database triggers
- Private file storage
- Server-side report generation

## User roles

### Project Manager

Authorized project management, activity management,
project completion, reporting and audit history.

### Technical Evaluation Team

Read-only access to authorized project information
and completed project reports.

## Core business rules

1. Projects are created manually.
2. Projects contain recursive stages and sub-parts.
3. Planned dates are immutable after saving.
4. Other authorized project and activity fields
   can be edited.
5. Deletions preserve historical information.
6. Successful mutations generate audit records.
7. Audit records are immutable for application users.
8. Only main projects generate deadline popups.
9. Live dashboards exclude schedule variance graphs
   and numeric variance values.
10. Completed project reports include variance
    analysis and detailed project information.
11. Completed reports preserve immutable snapshots.
12. Dark, light and system themes are supported.

## Data flow

Page -> Feature component -> Hook -> Service
-> Supabase -> PostgreSQL

## Security

Database authorization is mandatory.
Frontend permission checks are not sufficient.

Service-role keys must never be exposed
to the frontend application.

## Implementation status

Phase 01: Completed
Phase 02: Completed
Phase 03: Architecture foundation

Database, authentication, business features,
reporting and deployment remain pending.

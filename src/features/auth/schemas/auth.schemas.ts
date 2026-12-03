
import { z } from 'zod';

export const userRoleSchema = z.enum([
  'project_manager',
  'technical_evaluation_team',
]);

export const themeModeSchema = z.enum([
  'light',
  'dark',
  'system',
]);

export const userProfileSchema = z.object({
  id: z.string().uuid(),

  email: z.string().email().nullable(),

  full_name: z.string().min(1),

  role: userRoleSchema,

  department: z.string().nullable(),

  designation: z.string().nullable(),

  phone: z.string().nullable(),

  avatar_path: z.string().nullable(),

  is_active: z.boolean(),

  created_at: z.string(),

  updated_at: z.string(),
});

export const userPreferencesSchema = z.object({
  user_id: z.string().uuid(),

  theme: themeModeSchema,

  project_view: z.enum([
    'grid',
    'list',
  ]),

  sidebar_collapsed: z.boolean(),

  deadline_popups_enabled: z.boolean(),

  reduced_motion: z.boolean(),

  page_size: z.union([
    z.literal(12),
    z.literal(24),
    z.literal(48),
  ]),

  is_persisted: z.boolean(),

  created_at: z.string().nullable(),

  updated_at: z.string().nullable(),
});

export const userPermissionsSchema = z.object({
  can_create_projects: z.boolean(),

  can_manage_assigned_projects: z.boolean(),

  can_generate_project_reports: z.boolean(),

  can_view_assigned_projects: z.boolean(),

  can_view_authorized_reports: z.boolean(),

  can_update_own_profile: z.boolean(),

  can_update_own_preferences: z.boolean(),

  is_project_read_only: z.boolean(),
});

export const currentUserContextSchema = z
  .object({
    user_id: z.string().uuid(),

    is_authenticated: z.literal(true),

    has_application_access: z.literal(true),

    role: userRoleSchema,

    profile: userProfileSchema,

    preferences: userPreferencesSchema,

    permissions: userPermissionsSchema,
  })
  .refine(
    (context) =>
      context.user_id === context.profile.id &&
      context.user_id === context.preferences.user_id &&
      context.role === context.profile.role &&
      context.profile.is_active,
    {
      message: 'Inconsistent authenticated user context.',
    },
  );

export type UserProfile =
  z.infer<typeof userProfileSchema>;

export type UserPreferences =
  z.infer<typeof userPreferencesSchema>;

export type UserPermissions =
  z.infer<typeof userPermissionsSchema>;

export type CurrentUserContext =
  z.infer<typeof currentUserContextSchema>;


export const loginSchema = z.object({
  email: z
    .string()
    .trim()
    .min(1, "Email address is required.")
    .email("Enter a valid email address."),

  password: z
    .string()
    .min(1, "Password is required."),
});

export type LoginFormValues =
  z.infer<typeof loginSchema>;

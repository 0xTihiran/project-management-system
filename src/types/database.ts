
import type {
  Database,
  Json,
} from './database.types';

export type { Database, Json };

export type PublicSchema = Database['public'];

export type TableName =
  keyof PublicSchema['Tables'];

export type FunctionName =
  keyof PublicSchema['Functions'];

export type EnumName =
  keyof PublicSchema['Enums'];

export type TableRow<T extends TableName> =
  PublicSchema['Tables'][T]['Row'];

export type TableInsert<T extends TableName> =
  PublicSchema['Tables'][T]['Insert'];

export type TableUpdate<T extends TableName> =
  PublicSchema['Tables'][T]['Update'];

export type RpcArgs<T extends FunctionName> =
  PublicSchema['Functions'][T]['Args'];

export type RpcReturns<T extends FunctionName> =
  PublicSchema['Functions'][T]['Returns'];

export type DatabaseEnum<T extends EnumName> =
  PublicSchema['Enums'][T][keyof PublicSchema['Enums'][T] & never] extends never
    ? PublicSchema['Enums'][T]
    : never;

export type UserRole =
  PublicSchema['Enums']['user_role'];

export type ProjectStatus =
  PublicSchema['Enums']['project_status'];

export type ActivityStatus =
  PublicSchema['Enums']['activity_status'];

export type PriorityLevel =
  PublicSchema['Enums']['priority_level'];

export type ScheduleHealth =
  PublicSchema['Enums']['schedule_health'];

export type ThemeMode =
  PublicSchema['Enums']['theme_mode'];

export type ProjectRow = TableRow<'projects'>;

export type ActivityRow = TableRow<'activities'>;

export type ProfileRow = TableRow<'profiles'>;

export type AttachmentRow = TableRow<'attachments'>;

export type AuditLogRow = TableRow<'audit_logs'>;

export type ProjectReportRow = TableRow<'project_reports'>;

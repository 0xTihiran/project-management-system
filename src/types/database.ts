
export type Json = string | number | boolean | null | { [key: string]: Json | undefined } | Json[]

export type Database = {
  
  "graphql_public": {
          Tables: {
            [_ in never]: never
          }
          Views: {
            [_ in never]: never
          }
          Functions: {
            "graphql":
{ Args: { "extensions"?: Json,"operationName"?: string,"query"?: string,"variables"?: Json }; Returns: Json
                           }
          }
          Enums: {
            [_ in never]: never
          }
          CompositeTypes: {
            [_ in never]: never
          }
        },"public": {
          Tables: {
            "activities": {
                  Row: {
                    "actual_completion_date": string | null,"created_at": string,"created_by": string,"deleted_at": string | null,"deleted_by": string | null,"deletion_reason": string | null,"department": string | null,"description": string | null,"id": string,"is_deleted": boolean,"name": string,"owner_id": string | null,"parent_id": string | null,"planned_completion_date": string,"priority": Database["public"]['Enums']["priority_level"],"progress": number,"project_id": string,"remarks": string | null,"responsible": string | null,"sort_order": number,"status": Database["public"]['Enums']["activity_status"],"updated_at": string,"updated_by": string
                  }
                  ComputedFields: never
                  Insert: {
                    "actual_completion_date"?: string | null,"created_at"?: string,"created_by": string,"deleted_at"?: string | null,"deleted_by"?: string | null,"deletion_reason"?: string | null,"department"?: string | null,"description"?: string | null,"id"?: string,"is_deleted"?: boolean,"name": string,"owner_id"?: string | null,"parent_id"?: string | null,"planned_completion_date": string,"priority"?: Database["public"]['Enums']["priority_level"],"progress"?: number,"project_id": string,"remarks"?: string | null,"responsible"?: string | null,"sort_order"?: number,"status"?: Database["public"]['Enums']["activity_status"],"updated_at"?: string,"updated_by": string
                  }
                  Update: {
                    "actual_completion_date"?: string | null,"created_at"?: string,"created_by"?: string,"deleted_at"?: string | null,"deleted_by"?: string | null,"deletion_reason"?: string | null,"department"?: string | null,"description"?: string | null,"id"?: string,"is_deleted"?: boolean,"name"?: string,"owner_id"?: string | null,"parent_id"?: string | null,"planned_completion_date"?: string,"priority"?: Database["public"]['Enums']["priority_level"],"progress"?: number,"project_id"?: string,"remarks"?: string | null,"responsible"?: string | null,"sort_order"?: number,"status"?: Database["public"]['Enums']["activity_status"],"updated_at"?: string,"updated_by"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "activities_created_by_fkey"
      columns: ["created_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "activities_deleted_by_fkey"
      columns: ["deleted_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "activities_owner_id_fkey"
      columns: ["owner_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "activities_parent_project_fk"
      columns: ["parent_id","project_id"]
isOneToOne: false
      referencedRelation: "activities"
      referencedColumns: ["id","project_id"]
    },{
      foreignKeyName: "activities_project_id_fkey"
      columns: ["project_id"]
isOneToOne: false
      referencedRelation: "projects"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "activities_updated_by_fkey"
      columns: ["updated_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"activity_dependencies": {
                  Row: {
                    "created_at": string,"created_by": string,"dependency_type": Database["public"]['Enums']["dependency_type"],"id": string,"is_active": boolean,"lag_days": number,"predecessor_id": string,"project_id": string,"removed_at": string | null,"removed_by": string | null,"successor_id": string,"updated_at": string,"updated_by": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"created_by": string,"dependency_type"?: Database["public"]['Enums']["dependency_type"],"id"?: string,"is_active"?: boolean,"lag_days"?: number,"predecessor_id": string,"project_id": string,"removed_at"?: string | null,"removed_by"?: string | null,"successor_id": string,"updated_at"?: string,"updated_by": string
                  }
                  Update: {
                    "created_at"?: string,"created_by"?: string,"dependency_type"?: Database["public"]['Enums']["dependency_type"],"id"?: string,"is_active"?: boolean,"lag_days"?: number,"predecessor_id"?: string,"project_id"?: string,"removed_at"?: string | null,"removed_by"?: string | null,"successor_id"?: string,"updated_at"?: string,"updated_by"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "activity_dependencies_created_by_fkey"
      columns: ["created_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "activity_dependencies_project_id_fkey"
      columns: ["project_id"]
isOneToOne: false
      referencedRelation: "projects"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "activity_dependencies_removed_by_fkey"
      columns: ["removed_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "activity_dependencies_updated_by_fkey"
      columns: ["updated_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "dependencies_predecessor_fk"
      columns: ["predecessor_id","project_id"]
isOneToOne: false
      referencedRelation: "activities"
      referencedColumns: ["id","project_id"]
    },{
      foreignKeyName: "dependencies_successor_fk"
      columns: ["successor_id","project_id"]
isOneToOne: false
      referencedRelation: "activities"
      referencedColumns: ["id","project_id"]
    }
                  ]
                },"attachments": {
                  Row: {
                    "activity_id": string | null,"deleted_at": string | null,"deleted_by": string | null,"deletion_reason": string | null,"description": string | null,"file_size_bytes": number,"id": string,"is_deleted": boolean,"mime_type": string,"original_file_name": string,"project_id": string,"storage_bucket": string,"storage_path": string,"uploaded_at": string,"uploaded_by": string
                  }
                  ComputedFields: never
                  Insert: {
                    "activity_id"?: string | null,"deleted_at"?: string | null,"deleted_by"?: string | null,"deletion_reason"?: string | null,"description"?: string | null,"file_size_bytes": number,"id"?: string,"is_deleted"?: boolean,"mime_type": string,"original_file_name": string,"project_id": string,"storage_bucket"?: string,"storage_path": string,"uploaded_at"?: string,"uploaded_by": string
                  }
                  Update: {
                    "activity_id"?: string | null,"deleted_at"?: string | null,"deleted_by"?: string | null,"deletion_reason"?: string | null,"description"?: string | null,"file_size_bytes"?: number,"id"?: string,"is_deleted"?: boolean,"mime_type"?: string,"original_file_name"?: string,"project_id"?: string,"storage_bucket"?: string,"storage_path"?: string,"uploaded_at"?: string,"uploaded_by"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "attachments_activity_fk"
      columns: ["activity_id","project_id"]
isOneToOne: false
      referencedRelation: "activities"
      referencedColumns: ["id","project_id"]
    },{
      foreignKeyName: "attachments_deleted_by_fkey"
      columns: ["deleted_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "attachments_project_id_fkey"
      columns: ["project_id"]
isOneToOne: false
      referencedRelation: "projects"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "attachments_uploaded_by_fkey"
      columns: ["uploaded_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"audit_logs": {
                  Row: {
                    "action_type": Database["public"]['Enums']["audit_action_type"],"after_data": Json | null,"before_data": Json | null,"changed_fields": (string)[],"entity_id": string,"entity_name": string,"entity_type": Database["public"]['Enums']["audit_entity_type"],"hierarchy_path": string | null,"id": string,"original_planned_dates": Json | null,"performed_at": string,"performed_by": string,"performed_by_name": string,"performed_by_role": Database["public"]['Enums']["user_role"],"project_id": string,"project_name": string,"reason": string | null,"transaction_id": number
                  }
                  ComputedFields: never
                  Insert: {
                    "action_type": Database["public"]['Enums']["audit_action_type"],"after_data"?: Json | null,"before_data"?: Json | null,"changed_fields"?: (string)[],"entity_id": string,"entity_name": string,"entity_type": Database["public"]['Enums']["audit_entity_type"],"hierarchy_path"?: string | null,"id"?: string,"original_planned_dates"?: Json | null,"performed_at"?: string,"performed_by": string,"performed_by_name": string,"performed_by_role": Database["public"]['Enums']["user_role"],"project_id": string,"project_name": string,"reason"?: string | null,"transaction_id"?: number
                  }
                  Update: {
                    "action_type"?: Database["public"]['Enums']["audit_action_type"],"after_data"?: Json | null,"before_data"?: Json | null,"changed_fields"?: (string)[],"entity_id"?: string,"entity_name"?: string,"entity_type"?: Database["public"]['Enums']["audit_entity_type"],"hierarchy_path"?: string | null,"id"?: string,"original_planned_dates"?: Json | null,"performed_at"?: string,"performed_by"?: string,"performed_by_name"?: string,"performed_by_role"?: Database["public"]['Enums']["user_role"],"project_id"?: string,"project_name"?: string,"reason"?: string | null,"transaction_id"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "audit_logs_performed_by_fkey"
      columns: ["performed_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "audit_logs_project_id_fkey"
      columns: ["project_id"]
isOneToOne: false
      referencedRelation: "projects"
      referencedColumns: ["id"]
    }
                  ]
                },"custom_field_definitions": {
                  Row: {
                    "created_at": string,"created_by": string,"description": string | null,"field_key": string,"field_label": string,"field_scope": Database["public"]['Enums']["custom_field_scope"],"field_type": Database["public"]['Enums']["custom_field_type"],"id": string,"is_active": boolean,"is_required": boolean,"options": NonNullable<Json>,"project_id": string,"sort_order": number,"updated_at": string,"updated_by": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"created_by": string,"description"?: string | null,"field_key": string,"field_label": string,"field_scope"?: Database["public"]['Enums']["custom_field_scope"],"field_type": Database["public"]['Enums']["custom_field_type"],"id"?: string,"is_active"?: boolean,"is_required"?: boolean,"options"?: NonNullable<Json>,"project_id": string,"sort_order"?: number,"updated_at"?: string,"updated_by": string
                  }
                  Update: {
                    "created_at"?: string,"created_by"?: string,"description"?: string | null,"field_key"?: string,"field_label"?: string,"field_scope"?: Database["public"]['Enums']["custom_field_scope"],"field_type"?: Database["public"]['Enums']["custom_field_type"],"id"?: string,"is_active"?: boolean,"is_required"?: boolean,"options"?: NonNullable<Json>,"project_id"?: string,"sort_order"?: number,"updated_at"?: string,"updated_by"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "custom_field_definitions_created_by_fkey"
      columns: ["created_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "custom_field_definitions_project_id_fkey"
      columns: ["project_id"]
isOneToOne: false
      referencedRelation: "projects"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "custom_field_definitions_updated_by_fkey"
      columns: ["updated_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"custom_field_values": {
                  Row: {
                    "activity_id": string | null,"created_at": string,"created_by": string,"field_definition_id": string,"field_value": NonNullable<Json>,"id": string,"is_locked": boolean,"locked_at": string | null,"locked_by": string | null,"project_id": string,"updated_at": string,"updated_by": string
                  }
                  ComputedFields: never
                  Insert: {
                    "activity_id"?: string | null,"created_at"?: string,"created_by": string,"field_definition_id": string,"field_value": NonNullable<Json>,"id"?: string,"is_locked"?: boolean,"locked_at"?: string | null,"locked_by"?: string | null,"project_id": string,"updated_at"?: string,"updated_by": string
                  }
                  Update: {
                    "activity_id"?: string | null,"created_at"?: string,"created_by"?: string,"field_definition_id"?: string,"field_value"?: NonNullable<Json>,"id"?: string,"is_locked"?: boolean,"locked_at"?: string | null,"locked_by"?: string | null,"project_id"?: string,"updated_at"?: string,"updated_by"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "custom_field_values_created_by_fkey"
      columns: ["created_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "custom_field_values_locked_by_fkey"
      columns: ["locked_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "custom_field_values_project_id_fkey"
      columns: ["project_id"]
isOneToOne: false
      referencedRelation: "projects"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "custom_field_values_updated_by_fkey"
      columns: ["updated_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "custom_values_activity_fk"
      columns: ["activity_id","project_id"]
isOneToOne: false
      referencedRelation: "activities"
      referencedColumns: ["id","project_id"]
    },{
      foreignKeyName: "custom_values_definition_fk"
      columns: ["field_definition_id","project_id"]
isOneToOne: false
      referencedRelation: "custom_field_definitions"
      referencedColumns: ["id","project_id"]
    }
                  ]
                },"notification_dismissals": {
                  Row: {
                    "dismissed_at": string,"id": string,"notification_date": string,"notification_type": Database["public"]['Enums']["notification_type"],"project_id": string,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "dismissed_at"?: string,"id"?: string,"notification_date": string,"notification_type": Database["public"]['Enums']["notification_type"],"project_id": string,"user_id": string
                  }
                  Update: {
                    "dismissed_at"?: string,"id"?: string,"notification_date"?: string,"notification_type"?: Database["public"]['Enums']["notification_type"],"project_id"?: string,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "notification_dismissals_project_id_fkey"
      columns: ["project_id"]
isOneToOne: false
      referencedRelation: "projects"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "notification_dismissals_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"planned_baselines": {
                  Row: {
                    "activity_id": string | null,"date_type": Database["public"]['Enums']["baseline_date_type"],"id": string,"locked_at": string,"locked_by": string,"planned_date": string,"project_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "activity_id"?: string | null,"date_type": Database["public"]['Enums']["baseline_date_type"],"id"?: string,"locked_at"?: string,"locked_by": string,"planned_date": string,"project_id": string
                  }
                  Update: {
                    "activity_id"?: string | null,"date_type"?: Database["public"]['Enums']["baseline_date_type"],"id"?: string,"locked_at"?: string,"locked_by"?: string,"planned_date"?: string,"project_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "planned_baselines_activity_fk"
      columns: ["activity_id","project_id"]
isOneToOne: false
      referencedRelation: "activities"
      referencedColumns: ["id","project_id"]
    },{
      foreignKeyName: "planned_baselines_locked_by_fkey"
      columns: ["locked_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "planned_baselines_project_id_fkey"
      columns: ["project_id"]
isOneToOne: false
      referencedRelation: "projects"
      referencedColumns: ["id"]
    }
                  ]
                },"profiles": {
                  Row: {
                    "avatar_path": string | null,"created_at": string,"department": string | null,"designation": string | null,"full_name": string,"id": string,"is_active": boolean,"phone": string | null,"role": Database["public"]['Enums']["user_role"],"updated_at": string
                  }
                  ComputedFields: never
                  Insert: {
                    "avatar_path"?: string | null,"created_at"?: string,"department"?: string | null,"designation"?: string | null,"full_name": string,"id": string,"is_active"?: boolean,"phone"?: string | null,"role": Database["public"]['Enums']["user_role"],"updated_at"?: string
                  }
                  Update: {
                    "avatar_path"?: string | null,"created_at"?: string,"department"?: string | null,"designation"?: string | null,"full_name"?: string,"id"?: string,"is_active"?: boolean,"phone"?: string | null,"role"?: Database["public"]['Enums']["user_role"],"updated_at"?: string
                  }
                  Relationships: [
                    
                  ]
                },"project_closure_details": {
                  Row: {
                    "achievements": string | null,"challenges": string | null,"closed_at": string,"closed_by": string,"executive_summary": string | null,"final_remarks": string | null,"lessons_learned": string | null,"project_id": string,"recommendations": string | null,"updated_at": string,"updated_by": string
                  }
                  ComputedFields: never
                  Insert: {
                    "achievements"?: string | null,"challenges"?: string | null,"closed_at"?: string,"closed_by": string,"executive_summary"?: string | null,"final_remarks"?: string | null,"lessons_learned"?: string | null,"project_id": string,"recommendations"?: string | null,"updated_at"?: string,"updated_by": string
                  }
                  Update: {
                    "achievements"?: string | null,"challenges"?: string | null,"closed_at"?: string,"closed_by"?: string,"executive_summary"?: string | null,"final_remarks"?: string | null,"lessons_learned"?: string | null,"project_id"?: string,"recommendations"?: string | null,"updated_at"?: string,"updated_by"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "project_closure_details_closed_by_fkey"
      columns: ["closed_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "project_closure_details_project_id_fkey"
      columns: ["project_id"]
isOneToOne: true
      referencedRelation: "projects"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "project_closure_details_updated_by_fkey"
      columns: ["updated_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"project_members": {
                  Row: {
                    "assigned_at": string,"assigned_by": string,"id": string,"is_active": boolean,"project_id": string,"removed_at": string | null,"removed_by": string | null,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "assigned_at"?: string,"assigned_by": string,"id"?: string,"is_active"?: boolean,"project_id": string,"removed_at"?: string | null,"removed_by"?: string | null,"user_id": string
                  }
                  Update: {
                    "assigned_at"?: string,"assigned_by"?: string,"id"?: string,"is_active"?: boolean,"project_id"?: string,"removed_at"?: string | null,"removed_by"?: string | null,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "project_members_assigned_by_fkey"
      columns: ["assigned_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "project_members_project_id_fkey"
      columns: ["project_id"]
isOneToOne: false
      referencedRelation: "projects"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "project_members_removed_by_fkey"
      columns: ["removed_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "project_members_user_id_fkey"
      columns: ["user_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"project_reminder_settings": {
                  Row: {
                    "created_at": string,"is_enabled": boolean,"notify_due_soon": boolean,"notify_due_today": boolean,"notify_overdue": boolean,"project_id": string,"reminder_days": number,"updated_at": string,"updated_by": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"is_enabled"?: boolean,"notify_due_soon"?: boolean,"notify_due_today"?: boolean,"notify_overdue"?: boolean,"project_id": string,"reminder_days"?: number,"updated_at"?: string,"updated_by": string
                  }
                  Update: {
                    "created_at"?: string,"is_enabled"?: boolean,"notify_due_soon"?: boolean,"notify_due_today"?: boolean,"notify_overdue"?: boolean,"project_id"?: string,"reminder_days"?: number,"updated_at"?: string,"updated_by"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "project_reminder_settings_project_id_fkey"
      columns: ["project_id"]
isOneToOne: true
      referencedRelation: "projects"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "project_reminder_settings_updated_by_fkey"
      columns: ["updated_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"project_reports": {
                  Row: {
                    "content_hash": string,"content_size_bytes": number,"data_schema_version": number,"generated_at": string,"generated_by": string,"generated_by_name": string,"generated_by_role": Database["public"]['Enums']["user_role"],"generation_reason": string | null,"id": string,"project_code": string,"project_id": string,"project_name": string,"report_data": NonNullable<Json>,"report_reference": string,"report_title": string,"report_type": string
                  }
                  ComputedFields: never
                  Insert: {
                    "content_hash": string,"content_size_bytes": number,"data_schema_version"?: number,"generated_at"?: string,"generated_by": string,"generated_by_name": string,"generated_by_role": Database["public"]['Enums']["user_role"],"generation_reason"?: string | null,"id"?: string,"project_code": string,"project_id": string,"project_name": string,"report_data": NonNullable<Json>,"report_reference": string,"report_title": string,"report_type"?: string
                  }
                  Update: {
                    "content_hash"?: string,"content_size_bytes"?: number,"data_schema_version"?: number,"generated_at"?: string,"generated_by"?: string,"generated_by_name"?: string,"generated_by_role"?: Database["public"]['Enums']["user_role"],"generation_reason"?: string | null,"id"?: string,"project_code"?: string,"project_id"?: string,"project_name"?: string,"report_data"?: NonNullable<Json>,"report_reference"?: string,"report_title"?: string,"report_type"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "project_reports_generator_fk"
      columns: ["generated_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "project_reports_project_fk"
      columns: ["project_id"]
isOneToOne: false
      referencedRelation: "projects"
      referencedColumns: ["id"]
    }
                  ]
                },"projects": {
                  Row: {
                    "actual_completion_date": string | null,"actual_start_date": string | null,"category": string | null,"created_at": string,"created_by": string,"deleted_at": string | null,"deleted_by": string | null,"deletion_reason": string | null,"department": string | null,"description": string | null,"id": string,"is_deleted": boolean,"name": string,"objectives": string | null,"planned_completion_date": string,"planned_start_date": string,"priority": Database["public"]['Enums']["priority_level"],"project_code": string,"project_manager_id": string,"remarks": string | null,"scope": string | null,"status": Database["public"]['Enums']["project_status"],"updated_at": string,"updated_by": string
                  }
                  ComputedFields: never
                  Insert: {
                    "actual_completion_date"?: string | null,"actual_start_date"?: string | null,"category"?: string | null,"created_at"?: string,"created_by": string,"deleted_at"?: string | null,"deleted_by"?: string | null,"deletion_reason"?: string | null,"department"?: string | null,"description"?: string | null,"id"?: string,"is_deleted"?: boolean,"name": string,"objectives"?: string | null,"planned_completion_date": string,"planned_start_date": string,"priority"?: Database["public"]['Enums']["priority_level"],"project_code": string,"project_manager_id": string,"remarks"?: string | null,"scope"?: string | null,"status"?: Database["public"]['Enums']["project_status"],"updated_at"?: string,"updated_by": string
                  }
                  Update: {
                    "actual_completion_date"?: string | null,"actual_start_date"?: string | null,"category"?: string | null,"created_at"?: string,"created_by"?: string,"deleted_at"?: string | null,"deleted_by"?: string | null,"deletion_reason"?: string | null,"department"?: string | null,"description"?: string | null,"id"?: string,"is_deleted"?: boolean,"name"?: string,"objectives"?: string | null,"planned_completion_date"?: string,"planned_start_date"?: string,"priority"?: Database["public"]['Enums']["priority_level"],"project_code"?: string,"project_manager_id"?: string,"remarks"?: string | null,"scope"?: string | null,"status"?: Database["public"]['Enums']["project_status"],"updated_at"?: string,"updated_by"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "projects_created_by_fkey"
      columns: ["created_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "projects_deleted_by_fkey"
      columns: ["deleted_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "projects_project_manager_id_fkey"
      columns: ["project_manager_id"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "projects_updated_by_fkey"
      columns: ["updated_by"]
isOneToOne: false
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    }
                  ]
                },"user_preferences": {
                  Row: {
                    "created_at": string,"deadline_popups_enabled": boolean,"page_size": number,"project_view": Database["public"]['Enums']["project_view_mode"],"reduced_motion": boolean,"sidebar_collapsed": boolean,"theme": Database["public"]['Enums']["theme_mode"],"updated_at": string,"user_id": string
                  }
                  ComputedFields: never
                  Insert: {
                    "created_at"?: string,"deadline_popups_enabled"?: boolean,"page_size"?: number,"project_view"?: Database["public"]['Enums']["project_view_mode"],"reduced_motion"?: boolean,"sidebar_collapsed"?: boolean,"theme"?: Database["public"]['Enums']["theme_mode"],"updated_at"?: string,"user_id": string
                  }
                  Update: {
                    "created_at"?: string,"deadline_popups_enabled"?: boolean,"page_size"?: number,"project_view"?: Database["public"]['Enums']["project_view_mode"],"reduced_motion"?: boolean,"sidebar_collapsed"?: boolean,"theme"?: Database["public"]['Enums']["theme_mode"],"updated_at"?: string,"user_id"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "user_preferences_user_id_fkey"
      columns: ["user_id"]
isOneToOne: true
      referencedRelation: "profiles"
      referencedColumns: ["id"]
    }
                  ]
                }
          }
          Views: {
            [_ in never]: never
          }
          Functions: {
            "assign_project_member":
{ Args: { "p_expected_snapshot_token": string,"p_member_user_id": string,"p_project_id": string,"p_reason"?: string }; Returns: Json
                           },
"cancel_attachment_upload":
{ Args: { "p_upload_id": string }; Returns: Json
                           },
"claim_abandoned_attachment_uploads":
{ Args: { "p_limit"?: number }; Returns: {
              "storage_path": string,"upload_id": string
            }[]
                           },
"complete_project":
{ Args: { "p_actual_completion_date": string,"p_closure": Json,"p_expected_snapshot_token": string,"p_project_id": string,"p_reason"?: string }; Returns: Json
                           },
"create_activities":
{ Args: { "p_activities": Json,"p_parent_id": string,"p_project_id": string,"p_reason"?: string }; Returns: (string)[]
                           },
"create_custom_field_definition":
{ Args: { "p_definition": Json,"p_expected_snapshot_token": string,"p_initial_values": Json,"p_project_id": string,"p_reason"?: string }; Returns: Json
                           },
"create_project":
{ Args: { "p_payload": Json }; Returns: string
                           },
"deactivate_custom_field_definition":
{ Args: { "p_definition_id": string,"p_expected_snapshot_token": string,"p_project_id": string,"p_reason": string }; Returns: Json
                           },
"delete_activity":
{ Args: { "p_activity_id": string,"p_expected_updated_at": string,"p_project_id": string,"p_reason": string }; Returns: Json
                           } |
{ Args: { "p_activity_id": string,"p_expected_snapshot_token": string,"p_expected_updated_at": string,"p_project_id": string,"p_reason": string }; Returns: Json
                           },
"delete_attachment":
{ Args: { "p_attachment_id": string,"p_project_id": string,"p_reason": string,"p_snapshot_token": string }; Returns: Json
                           },
"delete_project":
{ Args: { "p_expected_updated_at": string,"p_project_id": string,"p_reason": string }; Returns: Json
                           } |
{ Args: { "p_expected_snapshot_token": string,"p_expected_updated_at": string,"p_project_id": string,"p_reason": string }; Returns: Json
                           },
"dismiss_deadline_notification":
{ Args: { "p_notification_date": string,"p_notification_type": Database["public"]['Enums']["notification_type"],"p_project_id": string }; Returns: Json
                           },
"finalize_attachment_upload":
{ Args: { "p_field_definition_id"?: string,"p_field_snapshot_token"?: string,"p_reason"?: string,"p_upload_id": string }; Returns: Json
                           },
"generate_completed_project_report":
{ Args: { "p_expected_snapshot_token": string,"p_project_id": string,"p_reason"?: string }; Returns: Json
                           },
"get_activity_details":
{ Args: { "p_activity_id": string,"p_project_id": string }; Returns: Json
                           },
"get_activity_progress":
{ Args: { "p_activity_id": string,"p_project_id": string }; Returns: number
                           },
"get_assignable_project_users":
{ Args: { "p_limit"?: number,"p_offset"?: number,"p_project_id": string,"p_search"?: string }; Returns: Json
                           },
"get_attachment_details":
{ Args: { "p_attachment_id": string }; Returns: Json
                           },
"get_audit_entry":
{ Args: { "p_audit_id": string }; Returns: Json
                           },
"get_audit_project_details":
{ Args: { "p_project_id": string }; Returns: Json
                           },
"get_current_user_context":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"get_custom_field_definition_details":
{ Args: { "p_definition_id": string,"p_project_id": string }; Returns: Json
                           },
"get_custom_field_definitions":
{ Args: { "p_include_inactive"?: boolean,"p_project_id": string }; Returns: Json
                           },
"get_custom_field_values":
{ Args: { "p_activity_id"?: string,"p_project_id": string }; Returns: Json
                           },
"get_deadline_notification_preference":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"get_deadline_notifications":
{ Args: { "p_limit"?: number }; Returns: Json
                           },
"get_my_preferences":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"get_my_profile":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"get_portfolio_dashboard":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"get_project_activities":
{ Args: { "p_project_id": string }; Returns: Json
                           },
"get_project_closure_details":
{ Args: { "p_project_id": string }; Returns: Json
                           },
"get_project_completion_eligibility":
{ Args: { "p_project_id": string }; Returns: Json
                           },
"get_project_creation_users":
{ Args: { "p_limit"?: number,"p_offset"?: number,"p_search"?: string }; Returns: Json
                           },
"get_project_dashboard":
{ Args: { "p_project_id": string }; Returns: Json
                           },
"get_project_details":
{ Args: { "p_project_id": string }; Returns: Json
                           },
"get_project_progress":
{ Args: { "p_project_id": string }; Returns: number
                           },
"get_project_reminder_settings":
{ Args: { "p_project_id": string }; Returns: Json
                           },
"get_project_report":
{ Args: { "p_report_id": string }; Returns: Json
                           },
"get_project_report_audit":
{ Args: { "p_report_id": string }; Returns: Json
                           },
"get_project_report_eligibility":
{ Args: { "p_project_id": string }; Returns: Json
                           },
"get_project_team":
{ Args: { "p_project_id": string }; Returns: Json
                           },
"list_attachments":
{ Args: { "p_activity_id"?: string,"p_include_activity_attachments"?: boolean,"p_limit"?: number,"p_offset"?: number,"p_project_id": string }; Returns: Json
                           },
"list_audit_history":
{ Args: { "p_action_type"?: string,"p_entity_id"?: string,"p_entity_type"?: string,"p_from"?: string,"p_include_deleted_projects"?: boolean,"p_limit"?: number,"p_offset"?: number,"p_performed_by"?: string,"p_project_id"?: string,"p_search"?: string,"p_to"?: string }; Returns: Json
                           },
"list_audit_projects":
{ Args: { "p_limit"?: number,"p_offset"?: number,"p_search"?: string,"p_visibility"?: string }; Returns: Json
                           },
"list_project_reports":
{ Args: { "p_limit"?: number,"p_offset"?: number,"p_project_id": string }; Returns: Json
                           },
"list_projects":
{ Args: { "p_limit"?: number,"p_offset"?: number,"p_priority"?: Database["public"]['Enums']["priority_level"],"p_schedule_health"?: Database["public"]['Enums']["schedule_health"],"p_search"?: string,"p_sort_by"?: string,"p_sort_direction"?: string,"p_status"?: Database["public"]['Enums']["project_status"] }; Returns: Json
                           },
"move_activity":
{ Args: { "p_activity_id": string,"p_expected_destination_order": (string)[],"p_expected_source_order": (string)[],"p_expected_updated_at": string,"p_new_parent_id": string,"p_new_position": number,"p_project_id": string,"p_reason"?: string }; Returns: {
              "actual_completion_date": string | null,
"created_at": string,
"created_by": string,
"deleted_at": string | null,
"deleted_by": string | null,
"deletion_reason": string | null,
"department": string | null,
"description": string | null,
"id": string,
"is_deleted": boolean,
"name": string,
"owner_id": string | null,
"parent_id": string | null,
"planned_completion_date": string,
"priority": Database["public"]['Enums']["priority_level"],
"progress": number,
"project_id": string,
"remarks": string | null,
"responsible": string | null,
"sort_order": number,
"status": Database["public"]['Enums']["activity_status"],
"updated_at": string,
"updated_by": string
            }
                          SetofOptions: {
        from: "*"
        to: "activities"
        isOneToOne: true
        isSetofReturn: false
      } },
"prepare_attachment_upload":
{ Args: { "p_activity_id": string,"p_description"?: string,"p_file_name": string,"p_file_size_bytes": number,"p_mime_type": string,"p_project_id": string }; Returns: Json
                           },
"prepare_custom_field_creation":
{ Args: { "p_field_scope": Database["public"]['Enums']["custom_field_scope"],"p_project_id": string }; Returns: Json
                           },
"prepare_pending_activity_attachment":
{ Args: { "p_description"?: string,"p_file_name": string,"p_file_size_bytes": number,"p_mime_type": string,"p_pending_activity_id": string,"p_project_id": string }; Returns: Json
                           },
"preview_completed_project_report":
{ Args: { "p_project_id": string }; Returns: Json
                           },
"preview_deletion":
{ Args: { "p_activity_id"?: string,"p_project_id": string }; Returns: Json
                           },
"remove_custom_field_value":
{ Args: { "p_activity_id": string,"p_definition_id": string,"p_expected_snapshot_token": string,"p_project_id": string,"p_reason": string }; Returns: Json
                           },
"remove_project_member":
{ Args: { "p_expected_snapshot_token": string,"p_member_user_id": string,"p_project_id": string,"p_reason": string }; Returns: Json
                           },
"update_activity":
{ Args: { "p_activity_id": string,"p_changes": Json,"p_expected_updated_at": string,"p_project_id": string,"p_reason"?: string }; Returns: {
              "actual_completion_date": string | null,
"created_at": string,
"created_by": string,
"deleted_at": string | null,
"deleted_by": string | null,
"deletion_reason": string | null,
"department": string | null,
"description": string | null,
"id": string,
"is_deleted": boolean,
"name": string,
"owner_id": string | null,
"parent_id": string | null,
"planned_completion_date": string,
"priority": Database["public"]['Enums']["priority_level"],
"progress": number,
"project_id": string,
"remarks": string | null,
"responsible": string | null,
"sort_order": number,
"status": Database["public"]['Enums']["activity_status"],
"updated_at": string,
"updated_by": string
            }
                          SetofOptions: {
        from: "*"
        to: "activities"
        isOneToOne: true
        isSetofReturn: false
      } },
"update_attachment_description":
{ Args: { "p_attachment_id": string,"p_description": string,"p_project_id": string,"p_reason"?: string,"p_snapshot_token": string }; Returns: Json
                           },
"update_custom_field_definition":
{ Args: { "p_changes": Json,"p_definition_id": string,"p_expected_snapshot_token": string,"p_project_id": string,"p_reason"?: string }; Returns: Json
                           },
"update_deadline_notification_preference":
{ Args: { "p_enabled": boolean }; Returns: Json
                           },
"update_my_preferences":
{ Args: { "p_changes": Json }; Returns: Json
                           },
"update_my_profile":
{ Args: { "p_changes": Json,"p_expected_updated_at": string }; Returns: Json
                           },
"update_project":
{ Args: { "p_changes": Json,"p_expected_updated_at": string,"p_project_id": string,"p_reason"?: string }; Returns: {
              "actual_completion_date": string | null,
"actual_start_date": string | null,
"category": string | null,
"created_at": string,
"created_by": string,
"deleted_at": string | null,
"deleted_by": string | null,
"deletion_reason": string | null,
"department": string | null,
"description": string | null,
"id": string,
"is_deleted": boolean,
"name": string,
"objectives": string | null,
"planned_completion_date": string,
"planned_start_date": string,
"priority": Database["public"]['Enums']["priority_level"],
"project_code": string,
"project_manager_id": string,
"remarks": string | null,
"scope": string | null,
"status": Database["public"]['Enums']["project_status"],
"updated_at": string,
"updated_by": string
            }
                          SetofOptions: {
        from: "*"
        to: "projects"
        isOneToOne: true
        isSetofReturn: false
      } },
"update_project_closure_details":
{ Args: { "p_changes": Json,"p_expected_updated_at": string,"p_project_id": string,"p_reason": string }; Returns: Json
                           },
"update_project_reminder_settings":
{ Args: { "p_expected_updated_at": string,"p_is_enabled": boolean,"p_notify_due_soon": boolean,"p_notify_due_today": boolean,"p_notify_overdue": boolean,"p_project_id": string,"p_reason"?: string,"p_reminder_days": number }; Returns: Json
                           },
"upsert_custom_field_value":
{ Args: { "p_activity_id": string,"p_definition_id": string,"p_expected_snapshot_token": string,"p_project_id": string,"p_reason"?: string,"p_value": Json }; Returns: Json
                           },
"verify_project_report":
{ Args: { "p_report_id": string }; Returns: Json
                           }
          }
          Enums: {
            "activity_status": "not_started"|"in_progress"|"under_review"|"on_hold"|"blocked"|"completed"|"cancelled","audit_action_type": "project_created"|"project_updated"|"project_deleted"|"activity_created"|"activity_updated"|"activity_deleted"|"activity_moved"|"activity_reordered"|"baseline_locked"|"status_changed"|"actual_date_changed"|"progress_changed"|"team_member_assigned"|"team_member_removed"|"reminder_updated"|"attachment_added"|"attachment_removed"|"custom_field_updated"|"project_completed"|"closure_details_updated"|"report_generated"|"dependency_created"|"dependency_updated"|"dependency_removed"|"record_created"|"record_updated"|"record_deleted","audit_entity_type": "project"|"activity"|"baseline"|"team_member"|"reminder"|"attachment"|"custom_field"|"closure"|"report"|"dependency","baseline_date_type": "planned_start"|"planned_completion","custom_field_scope": "project"|"activity"|"both","custom_field_type": "text"|"textarea"|"number"|"date"|"planned_date"|"select"|"multi_select"|"checkbox"|"url"|"file"|"percentage","dependency_type": "finish_to_start"|"start_to_start"|"finish_to_finish"|"start_to_finish","notification_type": "project_due_soon"|"project_due_today"|"project_overdue","priority_level": "low"|"medium"|"high"|"critical","project_status": "not_started"|"in_progress"|"under_review"|"on_hold"|"blocked"|"completed"|"cancelled","project_view_mode": "grid"|"list","schedule_health": "on_track"|"due_soon"|"due_today"|"overdue"|"completed"|"cancelled","theme_mode": "light"|"dark"|"system","user_role": "project_manager"|"technical_evaluation_team"
          }
          CompositeTypes: {
            [_ in never]: never
          }
        }
}

type DatabaseWithoutInternals = Omit<Database, '__InternalSupabase'>

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never = never
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
  ? (DefaultSchema["Tables"] & DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
      Row: infer R
    }
    ? R
    : never
  : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
  ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
      Insert: infer I
    }
    ? I
    : never
  : never

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
  ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
      Update: infer U
    }
    ? U
    : never
  : never

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never = never
> = DefaultSchemaEnumNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
  ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
  : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never = never
> = PublicCompositeTypeNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
  ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
  : never

export const Constants = {
  "graphql_public": {
          Enums: {
            
          }
        },"public": {
          Enums: {
            "activity_status": ["not_started", "in_progress", "under_review", "on_hold", "blocked", "completed", "cancelled"],"audit_action_type": ["project_created", "project_updated", "project_deleted", "activity_created", "activity_updated", "activity_deleted", "activity_moved", "activity_reordered", "baseline_locked", "status_changed", "actual_date_changed", "progress_changed", "team_member_assigned", "team_member_removed", "reminder_updated", "attachment_added", "attachment_removed", "custom_field_updated", "project_completed", "closure_details_updated", "report_generated", "dependency_created", "dependency_updated", "dependency_removed", "record_created", "record_updated", "record_deleted"],"audit_entity_type": ["project", "activity", "baseline", "team_member", "reminder", "attachment", "custom_field", "closure", "report", "dependency"],"baseline_date_type": ["planned_start", "planned_completion"],"custom_field_scope": ["project", "activity", "both"],"custom_field_type": ["text", "textarea", "number", "date", "planned_date", "select", "multi_select", "checkbox", "url", "file", "percentage"],"dependency_type": ["finish_to_start", "start_to_start", "finish_to_finish", "start_to_finish"],"notification_type": ["project_due_soon", "project_due_today", "project_overdue"],"priority_level": ["low", "medium", "high", "critical"],"project_status": ["not_started", "in_progress", "under_review", "on_hold", "blocked", "completed", "cancelled"],"project_view_mode": ["grid", "list"],"schedule_health": ["on_track", "due_soon", "due_today", "overdue", "completed", "cancelled"],"theme_mode": ["light", "dark", "system"],"user_role": ["project_manager", "technical_evaluation_team"]
          }
        }
} as const

export type UserRole = Database["public"]["Enums"]["user_role"];

export const USER_ROLES = {
  PROJECT_MANAGER: "project_manager",

  TECHNICAL_EVALUATION_TEAM: "technical_evaluation_team",
} as const;

export type UserRole = (typeof USER_ROLES)[keyof typeof USER_ROLES];

export const ROLE_LABELS: Record<UserRole, string> = {
  project_manager: "Project Manager",

  technical_evaluation_team: "Technical Evaluation Team",
};

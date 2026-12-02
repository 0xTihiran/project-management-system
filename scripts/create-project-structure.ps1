
$ErrorActionPreference = "Stop"

# Resolve the project root relative to this script.
$projectRoot = Split-Path -Parent $PSScriptRoot

if (-not (Test-Path (Join-Path $projectRoot "package.json"))) {
    throw "Project root not found. package.json is missing."
}

Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host " PMS v4.1 - Modular Architecture Setup" -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "Project root: $projectRoot"
Write-Host ""

$directories = @(

    # GitHub configuration
    ".github/workflows"
    ".github/ISSUE_TEMPLATE"

    # Public assets
    "public/branding"

    # Application foundation
    "src/app"

    # Assets
    "src/assets/branding"
    "src/assets/illustrations"
    "src/assets/fonts"
    "src/assets/images"

    # Shared components
    "src/components/ui"
    "src/components/common"
    "src/components/cards"
    "src/components/charts"
    "src/components/animations"
    "src/components/feedback"

    # Shared configuration
    "src/config"
    "src/constants"

    # Shared hooks
    "src/hooks"

    # Application layouts
    "src/layouts"
    "src/layouts/components"

    # Shared libraries
    "src/lib/supabase"
    "src/lib/query"
    "src/lib/motion"
    "src/lib/logger"

    # Application pages
    "src/pages/auth"
    "src/pages/dashboard"
    "src/pages/projects"
    "src/pages/reports"
    "src/pages/audit"
    "src/pages/settings"
    "src/pages/errors"

    # Providers
    "src/providers"

    # Routing
    "src/routes"
    "src/routes/guards"

    # Client state
    "src/stores"

    # Styles
    "src/styles/themes"
    "src/styles/components"
    "src/styles/animations"
    "src/styles/print"

    # Shared types and utilities
    "src/types"
    "src/utils"

    # Backend
    "supabase/migrations"
    "supabase/functions"
    "supabase/functions/_shared"
    "supabase/functions/_shared/report-engine"
    "supabase/functions/_shared/report-engine/calculations"
    "supabase/functions/_shared/report-engine/charts"
    "supabase/functions/_shared/report-engine/pdf"
    "supabase/functions/_shared/report-engine/excel"
    "supabase/functions/_shared/report-engine/snapshot"
    "supabase/functions/_shared/report-engine/types"

    "supabase/functions/generate-project-report"
    "supabase/functions/generate-pdf-report"
    "supabase/functions/generate-excel-report"
    "supabase/functions/get-authorized-file"

    "supabase/tests"
    "supabase/templates"

    # Automated testing
    "tests/setup"
    "tests/fixtures"
    "tests/unit"
    "tests/integration"
    "tests/e2e"

    # Development scripts
    "scripts"

    # Documentation
    "docs/requirements"
    "docs/architecture"
    "docs/design"
    "docs/security"
    "docs/api"
    "docs/user-guides"
    "docs/deployment"
    "docs/decisions"
)

# Feature modules
$features = @(
    "auth"
    "authorization"
    "portfolio"
    "projects"
    "activities"
    "baselines"
    "project-dashboard"
    "progress"
    "reminders"
    "notifications"
    "project-completion"
    "reports"
    "audit"
    "attachments"
    "custom-fields"
    "team"
    "themes"
    "settings"
)

# Standard feature structure
$featureSubdirectories = @(
    "components"
    "hooks"
    "services"
    "schemas"
    "types"
    "utils"
    "constants"
)

foreach ($feature in $features) {
    $directories += "src/features/$feature"

    foreach ($subdirectory in $featureSubdirectories) {
        $directories += "src/features/$feature/$subdirectory"
    }
}

# Feature-specific directories
$directories += @(
    "src/features/projects/components/wizard"
    "src/features/projects/components/wizard/steps"

    "src/features/activities/components/tree"
    "src/features/activities/components/table"
    "src/features/activities/components/dialogs"

    "src/features/project-dashboard/components/charts"
    "src/features/project-dashboard/components/cards"

    "src/features/reports/components/sections"
    "src/features/reports/components/charts"
    "src/features/reports/components/tables"

    "src/features/audit/components/filters"
    "src/features/audit/components/details"
    "src/features/audit/components/cards"

    "src/features/notifications/components/toasts"
)

$directories = $directories | Sort-Object -Unique

$created = 0
$existing = 0
$placeholders = 0

# Create directories without overwriting existing files.
foreach ($directory in $directories) {
    $fullPath = Join-Path $projectRoot $directory

    if (Test-Path $fullPath -PathType Container) {
        Write-Host "[EXISTS]  $directory" -ForegroundColor DarkGray
        $existing++
    }
    else {
        New-Item `
            -ItemType Directory `
            -Path $fullPath `
            -Force | Out-Null

        Write-Host "[CREATED] $directory" -ForegroundColor Green
        $created++
    }
}

# Git does not track empty directories.
# Add placeholders only to empty directories.
foreach ($directory in $directories) {
    $fullPath = Join-Path $projectRoot $directory

    $items = @(Get-ChildItem -LiteralPath $fullPath -Force)

    if ($items.Count -eq 0) {
        $placeholderPath = Join-Path $fullPath ".gitkeep"

        New-Item `
            -ItemType File `
            -Path $placeholderPath `
            -Force | Out-Null

        $placeholders++
    }
}

Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host " Folder Structure Setup Completed" -ForegroundColor Green
Write-Host "============================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "Directories created : $created"
Write-Host "Existing directories: $existing"
Write-Host "Git placeholders    : $placeholders"
Write-Host "Feature modules     : $($features.Count)"
Write-Host ""
Write-Host "Existing source files were preserved."
Write-Host ""

# main.tf - Timer-based auto-approval solution

terraform {
  required_version = ">= 1.0"
  
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 3.85.0"
    }
  }
}

provider "azurerm" {
  features {}
  skip_provider_registration = true
}

# Variables
variable "resource_group_name" {
  description = "EXISTING resource group name containing your ACRs"
  type        = string
}

variable "function_app_name" {
  description = "Name for the Function App"
  type        = string
  default     = "acr-pe-auto-approver"
}

# Data source for existing resource group
data "azurerm_resource_group" "existing" {
  name = var.resource_group_name
}

# Storage Account for Function App
resource "azurerm_storage_account" "function_storage" {
  name                     = replace(lower("${var.function_app_name}st"), "-", "")
  resource_group_name      = data.azurerm_resource_group.existing.name
  location                 = data.azurerm_resource_group.existing.location
  account_tier             = "Standard"
  account_replication_type = "LRS"
  
  tags = {
    Purpose = "ACR-PE-AutoApproval"
  }
}

# App Service Plan (Consumption)
resource "azurerm_service_plan" "main" {
  name                = "${var.function_app_name}-plan"
  location            = data.azurerm_resource_group.existing.location
  resource_group_name = data.azurerm_resource_group.existing.name
  os_type             = "Windows"
  sku_name            = "Y1"
}

# Function App
resource "azurerm_windows_function_app" "main" {
  name                = var.function_app_name
  location            = data.azurerm_resource_group.existing.location
  resource_group_name = data.azurerm_resource_group.existing.name
  service_plan_id     = azurerm_service_plan.main.id
  
  storage_account_name       = azurerm_storage_account.function_storage.name
  storage_account_access_key = azurerm_storage_account.function_storage.primary_access_key
  
  identity {
    type = "SystemAssigned"
  }
  
  app_settings = {
    "FUNCTIONS_WORKER_RUNTIME"         = "powershell"
    "FUNCTIONS_WORKER_RUNTIME_VERSION" = "7.2"
    "RESOURCE_GROUP_NAME"              = var.resource_group_name
  }
  
  site_config {
    application_stack {
      powershell_core_version = "7.2"
    }
    
    use_32_bit_worker = false
  }
  
  zip_deploy_file = data.archive_file.function_zip.output_path
  
  tags = {
    Purpose = "ACR-PE-AutoApproval"
  }
}

# Create zip file from function-app directory
data "archive_file" "function_zip" {
  type        = "zip"
  source_dir  = "${path.module}/function-app"
  output_path = "${path.module}/function-app.zip"
}

# Role Assignment - Grant Function App Contributor access
resource "azurerm_role_assignment" "function_contributor" {
  scope                = data.azurerm_resource_group.existing.id
  role_definition_name = "Contributor"
  principal_id         = azurerm_windows_function_app.main.identity[0].principal_id
}

# Outputs
output "function_app_name" {
  value = azurerm_windows_function_app.main.name
}

output "function_app_principal_id" {
  value = azurerm_windows_function_app.main.identity[0].principal_id
}

output "instructions" {
  value = <<-EOT
    
    ✅ Deployment complete!
    
    The function will run every 2 minutes to auto-approve pending PE connections.
    
    View logs:
    az webapp log tail --name ${azurerm_windows_function_app.main.name} --resource-group ${data.azurerm_resource_group.existing.name}
    
    Check function status:
    az functionapp show --name ${azurerm_windows_function_app.main.name} --resource-group ${data.azurerm_resource_group.existing.name} --query state
  EOT
}
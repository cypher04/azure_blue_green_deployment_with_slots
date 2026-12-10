

resource "azurerm_service_plan" "serveplan" {
  name                = "${var.project_name}-asp-${var.environment}"
  location            = var.location
  resource_group_name = var.resource_group
  os_type             = "Linux"
  sku_name            = "S1"
}
resource "azurerm_linux_web_app" "webapp-prod" {
  name                            = "${var.project_name}-webapp-prod-${var.environment}"
  location                        = var.location
  resource_group_name             = var.resource_group
  service_plan_id                 = azurerm_service_plan.serveplan.id
  key_vault_reference_identity_id = var.user_assigned_identity_id
  # client_certificate_enabled = true
  # client_certificate_mode = "Required"


  identity {
    type         = "UserAssigned"
    identity_ids = [var.user_assigned_identity_id]
  }
  # auth_settings {
  #   enabled = true
  #   unauthenticated_client_action = "RedirectToLoginPage"
  # }

  site_config {
    application_stack {
      node_version = "24-lts"
    }
    health_check_path = "/health"
    health_check_eviction_time_in_min = 10
    vnet_route_all_enabled = "1"
    always_on = true
  }

  app_settings = {
    "SLOT_NAME"                           = "prod"
    "WEBSITES_ENABLE_APP_SERVICE_STORAGE" = "true"
    "DATABASE_URL"                        = "Server=${var.server_name}.database.windows.net;Database=${var.database_name};User Id=${var.db_username_secret};Password=${var.db_password_secret};"
    "WEBSITES_PORT"                       = "3000"
    "SCM_DO_BUILD_DURING_DEPLOYMENT"      = "true"
  }
  sticky_settings {
    app_setting_names = ["SLOT_NAME"]
  }

}

// role assignment for app service to access mssql server
resource "azurerm_role_assignment" "appservice_mssql_access" {
  scope                = var.server_id
  role_definition_name = "Contributor"
  principal_id         = var.user_assigned_identity_principal_id
}

resource "azurerm_role_assignment" "appservice_keyvault_access" {
  scope                = var.key_vault_id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = var.user_assigned_identity_principal_id
}

resource "azurerm_linux_web_app_slot" "blue" {
  name           = "${var.project_name}-webapp-staging-${var.environment}"
  app_service_id = azurerm_linux_web_app.webapp-prod.id
  # auth_settings {
  #   enabled = true
  #   unauthenticated_client_action = "RedirectToLoginPage"
  # }
  identity {
    type         = "UserAssigned"
    identity_ids = [var.user_assigned_identity_id]
  }
  site_config {
    application_stack {
      node_version = "24-lts"
    }
    health_check_path = "/health"
    health_check_eviction_time_in_min = 10
    vnet_route_all_enabled = "1"
    auto_swap_slot_name = "webapp-prod"
    always_on = true

  }

  app_settings = {
    "SLOT_NAME"                           = "blue"
    "WEBSITES_ENABLE_APP_SERVICE_STORAGE" = "true"
    "DATABASE_URL"                        = "Server=${var.server_name}.database.windows.net;Database=${var.database_name};User Id=${var.db_username_secret};Password=${var.db_password_secret};"
    "WEBSITES_PORT"                       = "3000"
    "SCM_DO_BUILD_DURING_DEPLOYMENT"      = "true"
  }
  
}
resource "azurerm_app_service_virtual_network_swift_connection" "asvnet-conn-webapp" {
  app_service_id = azurerm_linux_web_app.webapp-prod.id
  subnet_id      = var.subnet_ids["1"]
}

resource "azurerm_app_service_slot_virtual_network_swift_connection" "asvnet-conn-blue" {

  slot_name      = azurerm_linux_web_app_slot.blue.name
  app_service_id = azurerm_linux_web_app.webapp-prod.id
  subnet_id      = var.subnet_ids["1"]

}

#######################################################
##
## Traffic Manager Configuration
#######################################################

resource "azurerm_traffic_manager_profile" "traman" {
  name                   = "${var.project_name}-traman-${var.environment}"
  resource_group_name    = var.resource_group
  profile_status         = "Enabled"
  traffic_routing_method = "Priority"

  dns_config {
    relative_name = "${var.project_name}-tm-${var.environment}"
    ttl           = 100
  }

  monitor_config {
    protocol                     = "HTTPS"
    port                         = 443
    path                         = "/"
    interval_in_seconds          = 30
    timeout_in_seconds           = 10
    tolerated_number_of_failures = 3
  }
}

resource "azurerm_traffic_manager_azure_endpoint" "tramanend" {
  name               = "${var.project_name}-traman-endpoint-${var.environment}"
  profile_id         = azurerm_traffic_manager_profile.traman.id
  target_resource_id = azurerm_linux_web_app_slot.blue.id
  priority           = 1

}


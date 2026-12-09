

resource "azurerm_service_plan" "serveplan" {
  name                = "${var.project_name}-asp-${var.environment}"
  location            = var.location
  resource_group_name = var.resource_group
  os_type             = "Linux"
  sku_name            = "P1v3"
}




resource "azurerm_linux_web_app" "webapp" {
  name                            = "${var.project_name}-webapp-${var.environment}"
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
      node_version = "20-lts"
    }
    vnet_route_all_enabled = "1"
  }

  app_settings = {
    "WEBSITES_ENABLE_APP_SERVICE_STORAGE" = "true"
    "DATABASE_URL"                        = "Server=${var.server_name}.database.windows.net;Database=${var.database_name};User Id=${var.db_username_secret};Password=${var.db_password_secret};"
    "WEBSITES_PORT"                       = "3000"
    "SCM_DO_BUILD_DURING_DEPLOYMENT"      = "true"

  }

}

// role assignment for app service to access mssql server
resource "azurerm_role_assignment" "appservice_mssql_access" {
  scope                = var.server_id
  role_definition_name = "Contributor"
  principal_id         = var.user_assigned_identity_principal_id
}

resource "azurerm_role_assignment" "appservice_keyvault_access" {
  scope                = var.server_id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = var.user_assigned_identity_principal_id
}

resource "azurerm_linux_web_app_slot" "blue" {
  name           = "${var.project_name}-webapp-staging-${var.environment}"
  app_service_id = azurerm_linux_web_app.webapp.id
  # auth_settings {
  #   enabled = true
  #   unauthenticated_client_action = "RedirectToLoginPage"
  # }

  site_config {

  }
}



resource "azurerm_linux_web_app_slot" "green" {
  name           = "${var.project_name}-webapp-staging2-${var.environment}"
  app_service_id = azurerm_linux_web_app.webapp.id
  # auth_settings {
  #   enabled = true
  #   unauthenticated_client_action = "RedirectToLoginPage"
  # }

  site_config {

  }


}


resource "azurerm_web_app_active_slot" "acive_slot" {
  slot_id = azurerm_linux_web_app_slot.blue.id
}



resource "azurerm_app_service_virtual_network_swift_connection" "asvnet-conn-webapp" {
  app_service_id = azurerm_linux_web_app.webapp.id
  subnet_id      = var.subnet_ids["1"]
}

resource "azurerm_app_service_slot_virtual_network_swift_connection" "asvnet-conn-blue" {

  slot_name      = azurerm_linux_web_app_slot.blue.name
  app_service_id = azurerm_linux_web_app.webapp.id
  subnet_id      = var.subnet_ids["1"]

}

resource "azurerm_app_service_slot_virtual_network_swift_connection" "asvnet-conn-green" {

  slot_name      = azurerm_linux_web_app_slot.green.name
  app_service_id = azurerm_linux_web_app.webapp.id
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




data "azurerm_client_config" "current" {
}
// web Network Security Group

resource "azurerm_network_security_group" "web-nsg" {
  name                = "${var.project_name}-nsg-${var.environment}"
  location            = var.location
  resource_group_name = var.resource_group
}

# // Security Rules
resource "azurerm_network_security_rule" "allow_http_inbound_web" {
  name                        = "Allow-https-Inbound-web"
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = "443"
  source_address_prefix       = "*"
  destination_address_prefix  = "*"
  resource_group_name         = var.resource_group
  network_security_group_name = azurerm_network_security_group.web-nsg.name
}

resource "azurerm_network_security_rule" "allow_appgw_management" {
  name                        = "Allow-AppGW-Management"
  priority                    = 200
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = "65200-65535"
  source_address_prefix       = "GatewayManager"
  destination_address_prefix  = "*"
  resource_group_name         = var.resource_group
  network_security_group_name = azurerm_network_security_group.web-nsg.name
}


// app Network Security Group
resource "azurerm_network_security_group" "app-nsg" {
  name                = "${var.project_name}-app-nsg-${var.environment}"
  location            = var.location
  resource_group_name = var.resource_group
}

// Security Rules

resource "azurerm_network_security_rule" "allow_http_inbound_app" {
  name                        = "Allow-https-Inbound-app"
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = "443"
  source_address_prefix       = "*"
  destination_address_prefix  = "*"
  resource_group_name         = var.resource_group
  network_security_group_name = azurerm_network_security_group.app-nsg.name
}

resource "azurerm_network_security_rule" "allow_https_outbound_app" {
  name                        = "Allow-https-Outbound-app"
  priority                    = 110
  direction                   = "Outbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = "443"
  source_address_prefix       = "*"
  destination_address_prefix  = "*"
  resource_group_name         = var.resource_group
  network_security_group_name = azurerm_network_security_group.app-nsg.name

}



// database Network Security Group
resource "azurerm_network_security_group" "data-nsg" {
  name                = "${var.project_name}-nsg-${var.environment}"
  location            = var.location
  resource_group_name = var.resource_group
}

resource "azurerm_network_security_rule" "allow_https_inbound_data" {
  name                        = "Allow-https-Inbound-data"
  priority                    = 110
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = "1433"
  source_address_prefix       = var.subnet_prefixes["app"]
  destination_address_prefix  = "*"
  resource_group_name         = var.resource_group
  network_security_group_name = azurerm_network_security_group.data-nsg.name
}

# resource "azurerm_network_security_rule" "allow_https_outbound_data" {
#     name                        = "Allow-https-Outbound-data"
#     priority                    = 110
#     direction                   = "Outbound"
#     access                      = "Allow"
#     protocol                    = "Tcp"
#     source_port_range           = "*"
#     destination_port_range      = "443"
#     source_address_prefix       = "*"
#     destination_address_prefix  = "*"
#     resource_group_name = var.resource_group
#     network_security_group_name = azurerm_network_security_group.data-nsg.name
# }










# // Associate NSG to Subnets
resource "azurerm_subnet_network_security_group_association" "web_nsg_association" {
  subnet_id                 = var.subnet_ids[0]
  network_security_group_id = azurerm_network_security_group.web-nsg.id
}

resource "azurerm_subnet_network_security_group_association" "app_nsg_association" {
  subnet_id                 = var.subnet_ids[1]
  network_security_group_id = azurerm_network_security_group.app-nsg.id
}

resource "azurerm_subnet_network_security_group_association" "data_nsg_association" {
  subnet_id                 = var.subnet_ids[2]
  network_security_group_id = azurerm_network_security_group.data-nsg.id
}



// create key vault for app service to access database credentials
resource "azurerm_key_vault" "kv" {
  name                        = "${var.project_name}-${var.environment}-kvbg"
  location                    = var.location
  resource_group_name         = var.resource_group
  tenant_id                   = var.user_assigned_identity_tenant_id
  enabled_for_disk_encryption = true
  soft_delete_retention_days  = 7
  purge_protection_enabled    = true
  sku_name                    = "standard"
  rbac_authorization_enabled  = true
  access_policy {
    tenant_id = var.user_assigned_identity_tenant_id
    object_id = var.user_assigned_identity_principal_id

    key_permissions = [
      "Get",
      "List",
      # "Set",
      # "Delete"
    ]

    secret_permissions = [
      "Get",
      "List",
      "Set",
      "Delete",
      "Purge",
      "Recover"

    ]

    storage_permissions = [
      "Get",
      "List",
      "Set",
      "Delete"
    ]
  }

  access_policy {
    tenant_id = data.azurerm_client_config.current.tenant_id
    object_id = data.azurerm_client_config.current.object_id

    secret_permissions = [
      "Get",
      "List",
      "Set",
      "Delete",
      "Purge",
      "Recover"
    ]
  }
}

resource "azurerm_key_vault_secret" "mssql_database_name" {
  name         = "mssql-database-name"
  value        = var.database_name
  key_vault_id = azurerm_key_vault.kv.id
}

resource "azurerm_key_vault_secret" "mssql_server_name" {
  name         = "mssql-server-name"
  value        = var.server_name
  key_vault_id = azurerm_key_vault.kv.id
}

// random password for database
resource "random_password" "db_password" {
  length  = 20
  special = true
  min_upper = 3
  min_lower = 1
  min_numeric = 2
  min_special = 3
  override_special = "!#$%&*()-_=+[]{}<>:?"

}

resource "azurerm_key_vault_secret" "mssql_database_password" {
  name         = "mssql-database-password"
  value        = random_password.db_password.result
  key_vault_id = azurerm_key_vault.kv.id
}

// random username for database
resource "random_password" "db_username" {
  length  = 8
  special = false
  min_upper = 1
  min_lower = 1
  min_special = 0
}

resource "azurerm_key_vault_secret" "mssql_database_username" {
  name         = "mssql-database-username"
  value        = random_password.db_username.result
  key_vault_id = azurerm_key_vault.kv.id
}





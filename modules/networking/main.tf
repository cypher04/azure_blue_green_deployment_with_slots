

resource "random_id" "server" {
  byte_length = 4

  keepers = {
    azi = 1
  }

}

resource "azurerm_virtual_network" "vnet" {
  name                = "${var.project_name}-vnet-${var.environment}"
  address_space       = var.address_space
  location            = var.location
  resource_group_name = var.resource_group
}

resource "azurerm_subnet" "web" {
  name                 = "${var.project_name}-subnet-web-${var.environment}"
  resource_group_name  = var.resource_group
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = [var.subnet_prefixes["web"]]
}

resource "azurerm_subnet" "appgw" {
  name                 = "${var.project_name}-subnet-appgw-${var.environment}"
  resource_group_name  = var.resource_group
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = [var.subnet_prefixes["appgw"]]

}

resource "azurerm_subnet" "app" {
  name                 = "${var.project_name}-subnet-app-${var.environment}"
  resource_group_name  = var.resource_group
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = [var.subnet_prefixes["app"]]
  service_endpoint  {
    service = "Microsoft.KeyVault"
  }
  service_endpoint  {
    service = "Microsoft.Sql"
  }
  delegation {
    name = "appservice-delegation"

    service_delegation {
      name = "Microsoft.Web/serverFarms"

      actions = [
        "Microsoft.Network/virtualNetworks/subnets/action",
      ]
    }
  }
}

resource "azurerm_subnet" "database" {
  name                 = "${var.project_name}-subnet-database-${var.environment}"
  resource_group_name  = var.resource_group
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = [var.subnet_prefixes["database"]]
}


resource "azurerm_public_ip" "pip" {
  name                = "${var.project_name}-pip-${var.environment}"
  location            = var.location
  resource_group_name = var.resource_group
  allocation_method   = "Static"
  domain_name_label   = "${var.project_name}-dns-${var.environment}-${random_id.server.hex}"
}






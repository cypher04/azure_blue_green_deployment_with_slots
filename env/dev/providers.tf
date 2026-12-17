terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "=5.16.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "=3.5.1"
    }

    time = {
      source  = "hashicorp/time"
      version = "=0.10.0"
    }
  }
}

# Configure the Microsoft Azure Provider
provider "azurerm" {
  features {
    key_vault {
      purge_soft_delete_on_destroy = true
    }
    resource_group {
      prevent_deletion_if_contains_resources = true
    }
  }

  subscription_id = var.subscription_id
  # use_msi = true
  #...
}

provider "random" {
}

provider "time" {
}
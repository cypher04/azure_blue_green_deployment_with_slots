

output "nsg_ids" {
  value = [azurerm_network_security_group.web-nsg.id, azurerm_network_security_group.app-nsg.id, azurerm_network_security_group.data-nsg.id]
}


# output "uai_client_id" {
#     value = data.azurerm_user_assigned_identity.uai.client_id   
# }

# output "uai_principal_id" {
#     value = data.azurerm_user_assigned_identity.uai.principal_id   
# }

# output "uai_tenant_id" {
#     value = data.azurerm_user_assigned_identity.uai.tenant_id
# }

output "keyvault_name" {
  value = azurerm_key_vault.kv.name
}

output "keyvault_id" {
  value = azurerm_key_vault.kv.id
}

output "key_vault_uri" {
  value = azurerm_key_vault.kv.vault_uri
}

output "db_username_secret" {
  value = azurerm_key_vault_secret.mssql_database_username.value
}
output "db_password_secret" {
  value = azurerm_key_vault_secret.mssql_database_password.value
}

output "database_url_secret" {
  value = azurerm_key_vault_secret.database_url.value
}
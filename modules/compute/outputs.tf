output "service_plan_id" {
  value = azurerm_service_plan.serveplan.id
}

output "app_service_id" {
  value = azurerm_linux_web_app.webapp-prod.id
}

output "webapp_tenant_id" {
  value = azurerm_linux_web_app.webapp-prod.identity[0].tenant_id
}

# output "webapp_object_id" {
#     value = azurerm_linux_web_app.webapp.identity[0].object_id
# }

output "webapp_principal_id" {
  value = azurerm_linux_web_app.webapp-prod.identity[0].principal_id
}

output "fqdn" {
  value = azurerm_linux_web_app.webapp-prod.default_hostname
}

output "webapp_id" {
  value = azurerm_linux_web_app.webapp-prod.id
}

output "blue_slot_id" {
  value = azurerm_linux_web_app_slot.blue.id
}


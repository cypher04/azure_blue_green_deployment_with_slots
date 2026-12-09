output "app_gateway_id" {
  value = azurerm_application_gateway.appgw
}

output "firewall_id" {
  value = azurerm_web_application_firewall_policy.webafw.id
}
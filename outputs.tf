output "server_public_ips" {
  value = azurerm_public_ip.server[*].ip_address
}

output "server_fqdns" {
  value = azurerm_public_ip.server[*].fqdn
}

output "server_private_ips" {
  value = azurerm_network_interface.server[*].private_ip_address
}

output "agent_public_ips" {
  value = azurerm_public_ip.agent[*].ip_address
}

output "cluster_fqdn" {
  description = "Load balancer FQDN (multi-node) - use as Automation Suite cluster FQDN"
  value       = local.multi_node ? azurerm_public_ip.lb[0].fqdn : (var.server_count > 0 ? azurerm_public_ip.server[0].fqdn : null)
}

output "ssh_command" {
  value = var.server_count > 0 ? "ssh ${var.admin_username}@${azurerm_public_ip.server[0].ip_address}" : null
}

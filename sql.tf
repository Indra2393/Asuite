# Step 5 (docs): SQL databases. Optionally provision an Azure SQL server;
# the Automation Suite installer creates the product databases itself when
# the SQL login has the dbcreator role (sql.create_db = true).

variable "create_azure_sql" {
  description = "Provision an Azure SQL server for Automation Suite (docs Step 5)"
  type        = bool
  default     = false
}

variable "sql_admin_login" {
  type    = string
  default = "asqladmin"
}

variable "sql_admin_password" {
  description = "Azure SQL admin password (required when create_azure_sql = true)"
  type        = string
  default     = ""
  sensitive   = true
}

resource "azurerm_mssql_server" "this" {
  count                        = var.create_azure_sql ? 1 : 0
  name                         = "${var.prefix}-sql"
  resource_group_name          = local.rg_name
  location                     = local.rg_location
  version                      = "12.0"
  administrator_login          = var.sql_admin_login
  administrator_login_password = var.sql_admin_password
  minimum_tls_version          = "1.2"
}

# Let the cluster nodes reach SQL. Nodes egress via their public IPs since
# they have instance-level public IPs (no NAT gateway in this setup).
resource "azurerm_mssql_firewall_rule" "nodes" {
  count            = var.create_azure_sql ? var.server_count + var.agent_count : 0
  name             = "node-${count.index}"
  server_id        = azurerm_mssql_server.this[0].id
  start_ip_address = count.index < var.server_count ? azurerm_public_ip.server[count.index].ip_address : azurerm_public_ip.agent[count.index - var.server_count].ip_address
  end_ip_address   = count.index < var.server_count ? azurerm_public_ip.server[count.index].ip_address : azurerm_public_ip.agent[count.index - var.server_count].ip_address
}

output "sql_server_fqdn" {
  value = var.create_azure_sql ? azurerm_mssql_server.this[0].fully_qualified_domain_name : null
}

output "sql_admin_login" {
  value = var.create_azure_sql ? var.sql_admin_login : null
}

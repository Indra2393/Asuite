# Load balancer - multi-node deployments only (per UiPath docs, single-node
# does not need one). Balances HTTPS traffic and the Kubernetes server ports
# across all server nodes.

resource "azurerm_public_ip" "lb" {
  count               = local.multi_node ? 1 : 0
  name                = "${var.prefix}-lb-pip"
  location            = local.rg_location
  resource_group_name = local.rg_name
  allocation_method   = "Static"
  sku                 = "Standard"
  domain_name_label   = "${var.prefix}-cluster"
}

resource "azurerm_lb" "this" {
  count               = local.multi_node ? 1 : 0
  name                = "${var.prefix}-lb"
  location            = local.rg_location
  resource_group_name = local.rg_name
  sku                 = "Standard"

  frontend_ip_configuration {
    name                 = "frontend"
    public_ip_address_id = azurerm_public_ip.lb[0].id
  }
}

resource "azurerm_lb_backend_address_pool" "servers" {
  count           = local.multi_node ? 1 : 0
  name            = "servers"
  loadbalancer_id = azurerm_lb.this[0].id
}

resource "azurerm_network_interface_backend_address_pool_association" "servers" {
  count                   = local.multi_node ? var.server_count : 0
  network_interface_id    = azurerm_network_interface.server[count.index].id
  ip_configuration_name   = "primary"
  backend_address_pool_id = azurerm_lb_backend_address_pool.servers[0].id
}

locals {
  lb_ports = local.multi_node ? merge(
    {
      https     = 443
      kube-api  = 6443
      rke2-join = 9345
    },
    # Offline installs: temporary Docker registry (docs Step 15). The docs
    # want this rule to target only the node hosting the temp registry;
    # here it targets the server pool - remove the rule after installation.
    var.offline_install ? { temp-registry = 30070 } : {}
  ) : {}
}

resource "azurerm_lb_probe" "ports" {
  for_each        = local.lb_ports
  name            = "probe-${each.key}"
  loadbalancer_id = azurerm_lb.this[0].id
  protocol        = "Tcp"
  port            = each.value
}

resource "azurerm_lb_rule" "ports" {
  for_each                       = local.lb_ports
  name                           = "rule-${each.key}"
  loadbalancer_id                = azurerm_lb.this[0].id
  protocol                       = "Tcp"
  frontend_port                  = each.value
  backend_port                   = each.value
  frontend_ip_configuration_name = "frontend"
  backend_address_pool_ids       = [azurerm_lb_backend_address_pool.servers[0].id]
  probe_id                       = azurerm_lb_probe.ports[each.key].id
}

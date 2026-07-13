locals {
  multi_node = var.server_count > 1
  use_existing_rg = var.existing_resource_group_name != ""
  rg_name         = local.use_existing_rg ? data.azurerm_resource_group.existing[0].name : azurerm_resource_group.this[0].name
  rg_location     = local.use_existing_rg ? data.azurerm_resource_group.existing[0].location : azurerm_resource_group.this[0].location
}

# Created only when no existing resource group is supplied
resource "azurerm_resource_group" "this" {
  count    = local.use_existing_rg ? 0 : 1
  name     = "${var.prefix}-rg"
  location = var.location
}

data "azurerm_resource_group" "existing" {
  count = local.use_existing_rg ? 1 : 0
  name  = var.existing_resource_group_name
}

resource "azurerm_virtual_network" "this" {
  name                = "${var.prefix}-vnet"
  location            = local.rg_location
  resource_group_name = local.rg_name
  address_space       = [var.vnet_cidr]
}

resource "azurerm_subnet" "nodes" {
  name                 = "${var.prefix}-nodes"
  resource_group_name  = local.rg_name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [var.subnet_cidr]
}

resource "azurerm_network_security_group" "nodes" {
  name                = "${var.prefix}-nsg"
  location            = local.rg_location
  resource_group_name = local.rg_name

  security_rule {
    name                       = "allow-ssh"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefix      = var.allowed_source_cidr
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "allow-https"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "443"
    source_address_prefix      = var.allowed_source_cidr
    destination_address_prefix = "*"
  }

  # Intra-cluster ports required for multi-node HA (Kubernetes/RKE2):
  # TCP 443, 2379, 2380, 6443, 9345, 10250, 30071 and UDP 8472 (per UiPath docs)
  dynamic "security_rule" {
    for_each = local.multi_node ? [1] : []
    content {
      name                       = "allow-cluster-tcp"
      priority                   = 200
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_ranges    = concat(["443", "2379", "2380", "6443", "9345", "10250", "30071"], var.offline_install ? ["30070"] : [])
      source_address_prefix      = var.subnet_cidr
      destination_address_prefix = "*"
    }
  }

  dynamic "security_rule" {
    for_each = local.multi_node ? [1] : []
    content {
      name                       = "allow-cluster-udp"
      priority                   = 210
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = "Udp"
      destination_port_range     = "8472"
      source_port_range          = "*"
      source_address_prefix      = var.subnet_cidr
      destination_address_prefix = "*"
    }
  }
}

resource "azurerm_subnet_network_security_group_association" "nodes" {
  subnet_id                 = azurerm_subnet.nodes.id
  network_security_group_id = azurerm_network_security_group.nodes.id
}

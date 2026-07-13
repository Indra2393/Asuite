# --- Server nodes ----------------------------------------------------------

resource "azurerm_public_ip" "server" {
  count               = var.server_count
  name                = "${var.prefix}-server-${count.index}-pip"
  location            = local.rg_location
  resource_group_name = local.rg_name
  allocation_method   = "Static"
  sku                 = "Standard"
  domain_name_label   = "${var.prefix}-server-${count.index}"
}

resource "azurerm_network_interface" "server" {
  count               = var.server_count
  name                = "${var.prefix}-server-${count.index}-nic"
  location            = local.rg_location
  resource_group_name = local.rg_name

  ip_configuration {
    name                          = "primary"
    subnet_id                     = azurerm_subnet.nodes.id
    private_ip_address_allocation = "Dynamic"
    public_ip_address_id          = azurerm_public_ip.server[count.index].id
  }
}

resource "azurerm_availability_set" "servers" {
  count                        = local.multi_node ? 1 : 0
  name                         = "${var.prefix}-servers-avset"
  location                     = local.rg_location
  resource_group_name          = local.rg_name
  platform_fault_domain_count  = 3
  platform_update_domain_count = 5
  managed                      = true
}

resource "azurerm_linux_virtual_machine" "server" {
  count               = var.server_count
  name                = "${var.prefix}-server-${count.index}"
  location            = local.rg_location
  resource_group_name = local.rg_name
  size                = var.server_vm_size
  admin_username      = var.admin_username
  availability_set_id = local.multi_node ? azurerm_availability_set.servers[0].id : null

  network_interface_ids = [azurerm_network_interface.server[count.index].id]

  admin_ssh_key {
    username   = var.admin_username
    public_key = var.ssh_public_key
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = var.disk_storage_account_type
    disk_size_gb         = 128
  }

  source_image_reference {
    publisher = var.rhel_image.publisher
    offer     = var.rhel_image.offer
    sku       = var.rhel_image.sku
    version   = var.rhel_image.version
  }
}

# Data disks per server node. LUNs are fixed so you can map them reliably
# on the OS side (lsblk /dev/disk/azure/scsi1/lunN) when running
# uipathctl rke2 disk ... during installation.
locals {
  server_disks = {
    cluster = { lun = 0, size = var.cluster_disk_gb } # min 1100 IOPS -> P15
    etcd    = { lun = 1, size = var.etcd_disk_gb }    # min 240 IOPS  -> P6 (64 GB)
    data    = { lun = 2, size = var.data_disk_gb }    # min 1100 IOPS -> P20
  }

  server_disk_attachments = merge([
    for i in range(var.server_count) : {
      for k, d in local.server_disks :
      "${i}-${k}" => { node = i, lun = d.lun, size = d.size, kind = k }
    }
  ]...)
}

resource "azurerm_managed_disk" "server" {
  for_each             = local.server_disk_attachments
  name                 = "${var.prefix}-server-${each.value.node}-${each.value.kind}"
  location             = local.rg_location
  resource_group_name  = local.rg_name
  storage_account_type = var.disk_storage_account_type
  create_option        = "Empty"
  disk_size_gb         = each.value.size
}

resource "azurerm_virtual_machine_data_disk_attachment" "server" {
  for_each           = local.server_disk_attachments
  managed_disk_id    = azurerm_managed_disk.server[each.key].id
  virtual_machine_id = azurerm_linux_virtual_machine.server[each.value.node].id
  lun                = each.value.lun
  caching            = "None"
}

# Bundle disk (offline installs) - first server only
resource "azurerm_managed_disk" "bundle" {
  count                = var.attach_bundle_disk ? 1 : 0
  name                 = "${var.prefix}-server-0-bundle"
  location             = local.rg_location
  resource_group_name  = local.rg_name
  storage_account_type = var.disk_storage_account_type
  create_option        = "Empty"
  disk_size_gb         = 512
}

resource "azurerm_virtual_machine_data_disk_attachment" "bundle" {
  count              = var.attach_bundle_disk ? 1 : 0
  managed_disk_id    = azurerm_managed_disk.bundle[0].id
  virtual_machine_id = azurerm_linux_virtual_machine.server[0].id
  lun                = 9
  caching            = "None"
}

# --- Agent nodes (optional) -------------------------------------------------

resource "azurerm_public_ip" "agent" {
  count               = var.agent_count
  name                = "${var.prefix}-agent-${count.index}-pip"
  location            = local.rg_location
  resource_group_name = local.rg_name
  allocation_method   = "Static"
  sku                 = "Standard"
  domain_name_label   = "${var.prefix}-agent-${count.index}"
}

resource "azurerm_network_interface" "agent" {
  count               = var.agent_count
  name                = "${var.prefix}-agent-${count.index}-nic"
  location            = local.rg_location
  resource_group_name = local.rg_name

  ip_configuration {
    name                          = "primary"
    subnet_id                     = azurerm_subnet.nodes.id
    private_ip_address_allocation = "Dynamic"
    public_ip_address_id          = azurerm_public_ip.agent[count.index].id
  }
}

resource "azurerm_linux_virtual_machine" "agent" {
  count               = var.agent_count
  name                = "${var.prefix}-agent-${count.index}"
  location            = local.rg_location
  resource_group_name = local.rg_name
  size                = var.agent_vm_size
  admin_username      = var.admin_username

  network_interface_ids = [azurerm_network_interface.agent[count.index].id]

  admin_ssh_key {
    username   = var.admin_username
    public_key = var.ssh_public_key
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = var.disk_storage_account_type
    disk_size_gb         = 128
  }

  source_image_reference {
    publisher = var.rhel_image.publisher
    offer     = var.rhel_image.offer
    sku       = var.rhel_image.sku
    version   = var.rhel_image.version
  }
}

# Agents only need the cluster disk
resource "azurerm_managed_disk" "agent_cluster" {
  count                = var.agent_count
  name                 = "${var.prefix}-agent-${count.index}-cluster"
  location             = local.rg_location
  resource_group_name  = local.rg_name
  storage_account_type = var.disk_storage_account_type
  create_option        = "Empty"
  disk_size_gb         = var.cluster_disk_gb
}

resource "azurerm_virtual_machine_data_disk_attachment" "agent_cluster" {
  count              = var.agent_count
  managed_disk_id    = azurerm_managed_disk.agent_cluster[count.index].id
  virtual_machine_id = azurerm_linux_virtual_machine.agent[count.index].id
  lun                = 0
  caching            = "None"
}

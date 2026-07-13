variable "subscription_id" {
  description = "Azure subscription ID"
  type        = string
}

variable "location" {
  description = "Azure region"
  type        = string
  default     = "westeurope"
}

variable "existing_resource_group_name" {
  description = "Name of an existing resource group to deploy into. Leave empty to create a new one named <prefix>-rg."
  type        = string
  default     = ""
}

variable "prefix" {
  description = "Name prefix for all resources"
  type        = string
  default     = "asuite"
}

# --- Deployment profile ---------------------------------------------------
# server_count = 1               -> single-node evaluation profile
# server_count = 3 (odd number)  -> multi-node HA-ready production profile
variable "server_count" {
  description = "Number of server nodes (1 = single-node, 3+ odd = multi-node HA)"
  type        = number
  default     = 1

  validation {
    condition     = var.server_count == 1 || (var.server_count >= 3 && var.server_count % 2 == 1)
    error_message = "server_count must be 1 (single-node) or an odd number >= 3 (multi-node HA)."
  }
}

variable "agent_count" {
  description = "Number of agent (worker) nodes, optional"
  type        = number
  default     = 0
}

# Docs: Standard_D32s_v5 for complete product selection, Standard_D16s_v5 for basic.
variable "server_vm_size" {
  description = "VM size for server nodes"
  type        = string
  default     = "Standard_D32s_v5"
}

variable "agent_vm_size" {
  description = "VM size for agent nodes"
  type        = string
  default     = "Standard_D16s_v5"
}

# --- OS image (RHEL) ------------------------------------------------------
# Automation Suite 2.2510.2 supports RHEL 8.8-8.10, 9.2-9.7, 10.0 (cgroup v2 required).
variable "rhel_image" {
  description = "RHEL marketplace image reference"
  type = object({
    publisher = string
    offer     = string
    sku       = string
    version   = string
  })
  default = {
    publisher = "RedHat"
    offer     = "RHEL"
    sku       = "94_gen2" # RHEL 9.4 Gen2
    version   = "latest"
  }
}

# --- Disks (sizes per Automation Suite 2.2510 hardware requirements) ------
variable "disk_storage_account_type" {
  description = "Managed disk type. Docs want Premium SSD-class IOPS (1100); use StandardSSD_LRS when subscription policy blocks Premium_LRS (test only - ~500 IOPS)"
  type        = string
  default     = "Premium_LRS"
}

variable "cluster_disk_gb" {
  description = "Cluster disk (container images, kubelet) - min 256 GB SSD, 1100 IOPS"
  type        = number
  default     = 256 # P15 = 1100 IOPS
}

variable "etcd_disk_gb" {
  description = "etcd disk - docs say 16 GB min 240 IOPS; 64 GB Premium (P6) is the smallest tier that delivers 240 IOPS"
  type        = number
  default     = 64
}

variable "data_disk_gb" {
  description = "Data disk (monitoring, insights, registry, objectstore) - min 512 GB SSD, 1100 IOPS"
  type        = number
  default     = 512 # P20 = 2300 IOPS
}

variable "offline_install" {
  description = "Offline (air-gapped) install: opens port 30070 for the temporary Docker registry (LB rule + NSG) per docs Step 15"
  type        = bool
  default     = false
}

variable "attach_bundle_disk" {
  description = "Attach a 512 GB bundle disk to the first server (offline/air-gapped installs only)"
  type        = bool
  default     = false
}

# --- Access ---------------------------------------------------------------
variable "admin_username" {
  description = "Admin username for the VMs"
  type        = string
  default     = "asadmin"
}

variable "ssh_public_key" {
  description = "SSH public key for the admin user"
  type        = string
}

variable "allowed_source_cidr" {
  description = "CIDR allowed to reach SSH (22) and HTTPS (443) from outside"
  type        = string
  default     = "0.0.0.0/0" # tighten this in production
}

variable "vnet_cidr" {
  type    = string
  default = "10.10.0.0/16"
}

variable "subnet_cidr" {
  type    = string
  default = "10.10.1.0/24"
}

# Single-node evaluation profile (Automation Suite 2.2510)
# 1 server node, no load balancer.
# Docs minimum: 32 vCPU / 64 GB RAM -> Standard_D32s_v5 (complete product selection)

subscription_id              = "e6890ad9-401e-4696-bee4-c50fe72aa287"
existing_resource_group_name = "AS_provision_indrajit" # all resources deploy here
prefix                       = "asuite-sn"
location                     = "westeurope" # ignored - RG location wins

server_count   = 1
agent_count    = 0
server_vm_size = "Standard_D32s_v5"

# POC-EA subscription policy allows only Standard SSD/HDD (Premium blocked).
# ~500 IOPS - below the docs' 1100 IOPS target; OK for test, get a CloudOps
# exemption for production.
disk_storage_account_type = "StandardSSD_LRS"

admin_username      = "asadmin"
ssh_public_key      = "ssh-rsa AAAA... you@host" # <- your key
# Subscription policy silently strips SSH rules with source 0.0.0.0/0 -
# always use a specific IP. Update when your public IP changes (curl -4 ifconfig.me).
allowed_source_cidr = "49.37.163.55/32"

# Multi-node HA-ready production profile (Automation Suite 2.2510)
# 3 server nodes behind a Standard Load Balancer.
# Docs minimum: 96 vCPU / 192 GB RAM total -> 3 x Standard_D32s_v5
# (or 6 x Standard_D16s_v5 for basic product selection)

subscription_id              = "e6890ad9-401e-4696-bee4-c50fe72aa287"
existing_resource_group_name = "AS_provision_indrajit" # all resources deploy here
prefix                       = "asuite-mn"
location                     = "westeurope" # ignored - RG location wins

server_count   = 3
agent_count    = 0 # add agent nodes here if you need extra workload capacity
server_vm_size = "Standard_D32s_v5"

# POC-EA subscription policy allows only Standard SSD/HDD (Premium blocked)
disk_storage_account_type = "StandardSSD_LRS"

admin_username      = "asadmin"
ssh_public_key      = "ssh-rsa AAAA... you@host" # <- your key
allowed_source_cidr = "0.0.0.0/0"                # <- tighten to your IP range

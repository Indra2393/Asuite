# OpenTofu Backend Steps — What Happens Behind the Scenes

This document explains every backend step OpenTofu performs when provisioning
the Automation Suite infrastructure in this folder, including what actually
happened during the first real deployment into `AS_provision_indrajit`
(subscription **POC-EA**, 2026-07-10).

---

## 1. The pipeline at a glance

```
wizard UI / tfvars          OpenTofu engine                    Azure
─────────────────           ────────────────                   ─────────────────
generated.tfvars  ──►  init ──► plan ──► apply  ──►  ARM REST API calls
                          │        │        │
                   provider    diff vs   dependency         resources created in
                   plugins     state     graph (DAG)        AS_provision_indrajit
                                  │        │
                                  └──► terraform.tfstate (local state file)
```

---

## 2. Step by step

### Step 1 — `tofu init`
What happens in the backend:
1. Reads `versions.tf` → sees `hashicorp/azurerm ~> 4.0` is required.
2. Downloads the **azurerm provider plugin** (a Go binary, ~200 MB) from the
   OpenTofu registry into `.terraform/providers/`.
3. Writes `.terraform.lock.hcl` — pins the exact provider version + checksums
   so every future run uses the identical binary.
4. Initializes the **state backend**. This project uses the default *local*
   backend → state lives in `terraform.tfstate` in this folder.

### Step 2 — Configuration load & authentication
1. All `*.tf` files are parsed and merged into one in-memory model (file
   names don't matter — `vms.tf`, `lb.tf` etc. are purely for humans).
2. The azurerm provider authenticates. In our runs it reused the **Azure CLI
   token** (`az login` session for indrajit.sengupta@uipath.com) and targeted
   subscription `e6890ad9-401e-4696-bee4-c50fe72aa287` from the tfvars.
3. Variables are resolved with precedence:
   `-var` CLI flags  >  `-var-file=single-node.tfvars`  >  variable defaults.

### Step 3 — `tofu plan` (the diff engine)
1. **Refresh**: for every resource already in state, OpenTofu calls Azure
   `GET` APIs to read its real current settings.
2. **Evaluate**: expressions are computed — e.g. `server_count = 1` makes
   `local.multi_node = false`, which switches the load balancer resources to
   `count = 0` (not created) and drops the intra-cluster NSG rules.
3. **Diff**: desired config vs. refreshed state → an execution plan where every
   resource is marked `create` / `update` / `destroy` / `no-op`.
   Our first single-node plan: **13 to add, 0 to change, 0 to destroy**.

### Step 4 — `tofu apply` (the dependency graph)
OpenTofu builds a **DAG (directed acyclic graph)** from resource references
and walks it — independent resources in parallel (default 10 concurrent),
dependent ones strictly in order:

```
data.azurerm_resource_group.existing (AS_provision_indrajit — read only!)
        │
        ├── azurerm_virtual_network.this            (VNet 10.10.0.0/16)
        │        └── azurerm_subnet.nodes           (10.10.1.0/24)
        │                 └── subnet↔NSG association
        ├── azurerm_network_security_group.nodes    (SSH/HTTPS rules)
        ├── azurerm_public_ip.server[0]             (Static IP + DNS label)
        │        └── azurerm_network_interface.server[0]
        │                 └── azurerm_linux_virtual_machine.server[0]
        ├── azurerm_managed_disk.server["0-cluster"]  (created in parallel
        ├── azurerm_managed_disk.server["0-etcd"]      with the VM — no
        └── azurerm_managed_disk.server["0-data"]      dependency between them)
                  └── azurerm_virtual_machine_data_disk_attachment.server[*]
                      (needs BOTH the VM id and the disk id → runs last)
```

Each node in the graph becomes an **Azure Resource Manager (ARM) REST call**,
e.g. for the VM:

```
PUT https://management.azure.com/subscriptions/e6890ad9-.../resourceGroups/
    AS_provision_indrajit/providers/Microsoft.Compute/virtualMachines/
    asuite-sn-server-0?api-version=2024-xx
```

Azure returns `201 Accepted` + an async operation URL; the provider **polls**
that URL until `provisioningState = Succeeded` (that's the
`Still creating... [10s elapsed]` lines in the output).

### Step 5 — State write
After every successful API call the resource's full attributes (IDs, IPs,
generated values) are written to `terraform.tfstate`. The state file is the
**single source of truth** mapping config ↔ real Azure resources — this is
why re-running apply is idempotent and why outputs like `ssh_command` can be
printed at the end.

### Step 6 — Outputs
`outputs.tf` values are computed from state and printed / consumed by
`scripts/deploy.sh` via `tofu output -json` (IPs, FQDN, SQL server name).

---

## 3. What actually happened in our deployment (real timeline)

A truthful record — three Azure **policies** in the POC-EA subscription
rejected parts of the first attempts. Policy denial happens at the ARM API
layer (`403 RequestDisallowedByPolicy`), *after* plan validation, which is
why plan succeeded but apply failed:

| Attempt | Result | Backend cause | Fix applied |
|---------|--------|---------------|-------------|
| Apply #1 | ✅ VNet, subnet, NSG, public IP created · ❌ VM + 3 disks rejected | Policy: *only StandardSSD_LRS / Standard_LRS disks allowed* (Premium blocked) | New variable `disk_storage_account_type = "StandardSSD_LRS"` |
| Apply #2 | ✅ 3 disks created · ❌ VM rejected | Policy: *"Use modern SKUs"* — v3 VM generation blocked | Switched to `Standard_D16s_v5` |
| Apply #3 | ✅ VM created · ✅ 2 disk attachments · ⚠️ 3rd attachment `409 Conflict` | Three attachments raced on the same VM entity (`ConflictingConcurrentWriteNotAllowed`) — transient | Re-apply; Azure had actually completed the attach |
| Import | `tofu import ...dataDisks/asuite-sn-server-0-data` | Resource existed in Azure but not in state → adopted into state without re-creating | Plan now shows **No changes** |
| Apply #4 | ✅ NSG updated | Policy silently **stripped** the SSH rule with source `0.0.0.0/0` | `allowed_source_cidr = 49.37.163.55/32` (specific IP sticks) |

Key lesson: **plan success ≠ apply success** when Azure Policies exist —
policies are evaluated server-side per API call.

---

## 4. Files OpenTofu maintains in this folder

| File | Purpose | Commit to git? |
|------|---------|----------------|
| `*.tf` | Desired infrastructure (source code) | ✅ |
| `*.tfvars` | Environment-specific inputs | ✅ (no secrets) |
| `.terraform/` | Downloaded provider binaries | ❌ |
| `.terraform.lock.hcl` | Provider version pins | ✅ |
| `terraform.tfstate` | **Live state — contains IPs, disk IDs, and any secrets in plaintext. Protect it.** | ❌ never |
| `terraform.tfstate.backup` | Previous state (automatic rollback copy) | ❌ |
| `generated.tfvars` / `scripts/deploy.env` | Written by the wizard UI (deploy.env holds passwords, chmod 600) | ❌ |

For team use, move state to a **remote backend** (Azure Storage Account with
blob leasing for locking) so two people can't corrupt it concurrently:

```hcl
terraform {
  backend "azurerm" {
    resource_group_name  = "AS_provision_indrajit"
    storage_account_name = "asuitetfstate"
    container_name       = "tfstate"
    key                  = "automation-suite.tfstate"
  }
}
```

---

## 5. Command reference (what each one triggers in the backend)

| Command | Backend effect |
|---------|----------------|
| `tofu init` | Download providers, init state backend |
| `tofu validate` | Static syntax/type check — no API calls |
| `tofu plan -var-file=...` | Refresh (GET calls) + diff — read-only |
| `tofu apply -auto-approve` | Plan + execute DAG (PUT/POST/DELETE calls) + write state |
| `tofu import <addr> <azure-id>` | Adopt an existing Azure resource into state |
| `tofu output -json` | Read outputs from state — no API calls |
| `tofu state list` | List every resource tracked in state |
| `tofu destroy -var-file=...` | Reverse-order DAG walk issuing DELETE calls |

---

## 6. Appendix — resources currently in state (live, 2026-07-10)

Output of `tofu state list` after the successful single-node deployment:

```
data.azurerm_resource_group.existing[0]          <- read-only reference, NOT managed
azurerm_linux_virtual_machine.server[0]          <- asuite-sn-server-0 (D16s_v5, RHEL 9.4)
azurerm_managed_disk.server["0-cluster"]         <- 256 GB StandardSSD, LUN 0
azurerm_managed_disk.server["0-data"]            <- 512 GB StandardSSD, LUN 2
azurerm_managed_disk.server["0-etcd"]            <-  64 GB StandardSSD, LUN 1
azurerm_network_interface.server[0]
azurerm_network_security_group.nodes             <- SSH/HTTPS from 49.37.163.55/32
azurerm_public_ip.server[0]                      <- 108.143.26.22 + DNS label
azurerm_subnet.nodes                             <- 10.10.1.0/24
azurerm_subnet_network_security_group_association.nodes
azurerm_virtual_machine_data_disk_attachment.server["0-cluster"]
azurerm_virtual_machine_data_disk_attachment.server["0-data"]   <- adopted via `tofu import`
azurerm_virtual_machine_data_disk_attachment.server["0-etcd"]
azurerm_virtual_network.this                     <- 10.10.0.0/16
```

Because `AS_provision_indrajit` is referenced as a *data source* (not a
resource), `tofu destroy` deletes everything above but **never deletes the
resource group itself**.

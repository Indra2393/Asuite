# Azure RHEL VMs for UiPath Automation Suite 2.2510 (OpenTofu)

Provisions the Azure infrastructure for a manual (Linux) Automation Suite
installation, per the [2.2510 installation guide](https://docs.uipath.com/automation-suite/automation-suite/2.2510/installation-guide/manual-installing-automation-suite):

- **Single-node** (`server_count = 1`): 1 RHEL VM, public IP + DNS label, no load balancer.
- **Multi-node HA** (`server_count = 3`): 3+ RHEL server VMs in an availability set,
  Standard Load Balancer (443 / 6443 / 9345), intra-cluster NSG rules
  (TCP 2379, 2380, 6443, 9345, 10250, 30071; UDP 8472), optional agent nodes.

Each server node gets the disks the docs require:

| Disk    | LUN | Size (default) | Why                                              |
|---------|-----|----------------|--------------------------------------------------|
| cluster | 0   | 256 GB (P15)   | container images / kubelet, min 1100 IOPS        |
| etcd    | 1   | 64 GB (P6)     | docs say 16 GB @ 240 IOPS; 64 GB is the smallest Premium tier delivering 240 IOPS |
| data    | 2   | 512 GB (P20)   | monitoring / insights / registry, min 1100 IOPS  |
| bundle  | 9   | 512 GB         | only if `attach_bundle_disk = true` (offline installs) |

Agent nodes get only the cluster disk.

## Usage

```bash
brew install opentofu   # if not installed
az login

cd automation-suite-azure
tofu init

# Single-node evaluation
tofu apply -var-file=single-node.tfvars

# Multi-node HA production
tofu apply -var-file=multi-node.tfvars
```

Edit the `.tfvars` file first: subscription ID, SSH public key, and
`allowed_source_cidr`.

## After provisioning (manual install steps, not automated here)

1. SSH to each node and find the disk device names by LUN:
   `ls -l /dev/disk/azure/scsi1/` (lun0 = cluster, lun1 = etcd, lun2 = data).
2. Mark data/raw disks as SSD (Azure known issue) per
   [Configuring the VM](https://docs.uipath.com/automation-suite/automation-suite/2.2510/installation-guide/azure-infrastructure-configuring-the-vm).
3. Download `as-installer.zip` and configure disks with `uipathctl rke2 disk ...`.
4. Install infrastructure: first server (`-k`), additional servers (`-j server`),
   agents (`-j agent`).
5. Provision SQL databases + object storage, validate prerequisites, then run
   the full installation.

## Wizard UI and full pipeline

`python3 ui/app.py` → http://localhost:8765. The wizard prompts for RHEL
version, single/multi node, online/offline, SQL, and passwords, then offers:

- **Provision VMs only** — `tofu apply` (infra)
- **Provision + Prepare** — apply + `scripts/deploy.sh`: runs docs Steps
  1, 8, 9, 10, 12 on every node over SSH, distributes a templated
  `cluster_config.json` (Step 13), validates prerequisites (Step 16)
- **Full install** — all of the above + `uipathctl rke2 install`
  (first server `-k`, join `-j server`/`-j agent`) and service deployment

### Docs step coverage

| Step | Automated by | Notes |
|------|--------------|-------|
| 1 Download packages | `scripts/prepare-node.sh` | online: wget from download.uipath.com |
| 2 OCI registry (offline) | ❌ manual | bring your own registry |
| 3 External objectstore | ❌ manual (optional) | in-cluster default |
| 4 HA Add-on | ❌ manual (optional) | |
| 5 SQL databases | `sql.tf` (`create_azure_sql`) | installer creates DBs (`create_db`) |
| 6 Load balancer | `lb.tf` | |
| 7 DNS | Azure DNS labels | prod: real DNS zone recommended |
| 8 Disks | tofu (attach) + `prepare-node.sh` (`uipathctl rke2 disk`) | |
| 9 Kernel/OS | `prepare-node.sh` | swap, sysctl, cgroup v2 check |
| 10 Node ports | NSG + firewalld in `prepare-node.sh` | |
| 11 Misc (FIPS/proxy) | ❌ manual (optional) | |
| 12 RPM packages | `prepare-node.sh` | `uipathctl rke2 prereq create --only rpm` |
| 13 cluster_config.json | `deploy.sh` from template | **review before install** — verify keys against `uipathctl config generate` |
| 14 Advanced config | ❌ manual (optional) | edit cluster_config.json |
| 15 Temp registry (offline) | ❌ manual | port 30070 pre-opened by tofu |
| 16 Validate prerequisites | `deploy.sh` | `uipathctl rke2 prereq run` |

Offline installs: Steps 2 and 15 (registry) remain manual — do them between
"Provision + Prepare" and "Full install".

# Automation Suite 2.2510 — Manual: Preparing the Installation
## Organized by Single-node / Multi-node × Online / Offline

Source: [Manual: Preparing the installation](https://docs.uipath.com/automation-suite/automation-suite/2.2510/installation-guide/preparing-the-installation)

## Step applicability matrix

| # | Step | SN Online | SN Offline | MN Online | MN Offline |
|---|------|-----------|------------|-----------|------------|
| 1 | Download installation packages (`as-installer.zip`) | ✅ direct | ✅ via mgmt machine | ✅ all nodes | ✅ all nodes via mgmt machine |
| 2 | OCI-compliant registry | ⏭️ skip | ✅ **required** | ⏭️ skip | ✅ **required** |
| 3 | External objectstore | Optional | Optional | Recommended | Recommended |
| 4 | High Availability Add-on | ⏭️ skip | ⏭️ skip | Optional (mandatory external for Active-Active) | Optional |
| 5 | SQL databases | ✅ | ✅ | ✅ | ✅ |
| 6 | Load balancer | ⏭️ skip | ⏭️ skip | ✅ **mandatory** (443/6443/9345) | ✅ mandatory **+ port 30070** temp-registry pool |
| 7 | DNS (FQDN + wildcard/7 subdomains) | ✅ → VM IP | ✅ → VM IP | ✅ → LB IP | ✅ → LB IP |
| 8 | Disks (LVM: cluster/etcd/data) | ✅ | ✅ + **512 GB bundle disk** | ✅ every server | ✅ + bundle disk on 1st server |
| 9 | Kernel & OS settings (swap off, sysctl, cgroup v2, fapolicyd) | ✅ | ✅ | ✅ all nodes | ✅ all nodes |
| 10 | Node ports | 443, 22 | + 30070 | ✅ full inter-node set (2379/2380, 6443, 9345, 8472/udp, 9090, 10250, 30071) | + 30070, 80, 587 |
| 11 | Misc settings (FIPS, proxy) | Optional | Optional | Optional | Optional |
| 12 | Validate/install RPM packages | ✅ | ✅ | ✅ all nodes | ✅ all nodes |
| 13 | Generate `cluster_config.json` | ✅ lite/online | ✅ lite/offline + registry creds | ✅ HA/online, **copy to all nodes** | ✅ HA/offline + registry creds, copy to all nodes |
| 14 | Advanced configuration | As needed | As needed | As needed | As needed |
| 15 | Temporary Docker registry | ⏭️ skip | ✅ if in-cluster registry (port 30070) | ⏭️ skip | ✅ on **one** server node, LB pool targets it |
| 16 | Validate prerequisites (`uipathctl rke2 prereq run`) | ✅ | ✅ | ✅ | ✅ |

Steps identical everywhere: **5, 9, 11, 12, 14, 16**. Offline-only: **2, 15** (+ bundle disk in 8, port 30070 in 6/10). Multi-node-only: **4, 6** (+ full port set in 10, config copy in 13).

---

## Path A — Single-node, Online
1. **Step 1:** Download `as-installer.zip` directly on the VM → `/opt/UiPathAutomationSuite/<version>/installer`.
2. **Steps 3–5:** SQL Server 2019+ (Azure SQL S3+); objectstore in-cluster or Azure Blob (block blobs, TLS 1.2+).
3. **Step 7:** DNS A record + wildcard → the VM's public IP.
4. **Steps 8–12:** Disks via `uipathctl rke2 disk`; swap off, sysctl, cgroup v2; open 443 (+22 from jump host); RPMs via `uipathctl rke2 prereq create --only rpm`.
5. **Step 13:** `uipathctl config generate` → Linux, **Online**, **Lite/single-node**.
6. **Step 16:** `uipathctl rke2 prereq run`.

## Path B — Single-node, Offline
Path A plus:
- **Step 1:** download on an internet-connected management machine, `scp` to the VM.
- **Step 2:** OCI registry — bring your own (recommended; mirror ~128 GB or hydrate ~200–256 GB) or in-cluster.
- **Step 8:** add the 512 GB **bundle disk**.
- **Step 10:** open **30070** if using the temporary registry.
- **Step 13:** connectivity = **Offline**, provide registry credentials.
- **Step 15:** install temporary Docker registry (in-cluster registry only); uninstall after install completes.

## Path C — Multi-node HA, Online
1. **Step 1:** `as-installer.zip` on **every** node (3+ servers, odd count).
2. **Step 4:** HA Add-on (Redis) in-cluster or external (external mandatory for Active-Active).
3. **Steps 3, 5:** external objectstore recommended; SQL as in Path A.
4. **Step 6:** LB **mandatory** — server pool (6443, 9345 + kubeapi probe), node pool (443 + https probe); TLS passthrough, no termination.
5. **Step 7:** DNS → **LB IP**.
6. **Steps 8–12 on every node:** disks on every **server** node (agents: cluster disk only); full inter-node port set: TCP 2379/2380, 6443, 9345, 10250, 30071, 9090 + UDP 8472 — private IPs only, never internet.
7. **Step 13:** wizard → **Highly Available**; generate on first server, **`scp` the same `cluster_config.json` to all nodes — never regenerate**.
8. **Step 16:** validate — includes inter-node connectivity checks.

## Path D — Multi-node HA, Offline
Path C plus offline deltas:
- **Step 1:** download on mgmt machine, distribute to all nodes.
- **Step 2:** OCI registry required (external strongly recommended).
- **Step 6:** LB gets a third backend pool: **temporary registry pool → port 30070**, targeting only the hosting node.
- **Step 8:** bundle disk on the **first server** node.
- **Step 10:** additionally 30070, 80, 587.
- **Step 13:** offline mode + registry credentials.
- **Step 15:** temp registry on **one** server node (extra 512 GB on `/uipath`); uninstall + close 30070 after install.

---

## Mapping to the OpenTofu config in this folder

| Docs step | Covered by |
|-----------|-----------|
| VM creation, RHEL image, sizes | `vms.tf` (`server_count` = 1 or 3) |
| Step 6 LB (443/6443/9345, +30070 offline) | `lb.tf` (`offline_install = true` adds 30070) |
| Step 7 DNS labels | public IP `domain_name_label`, `cluster_fqdn` output |
| Step 8 disks (attach only) | `vms.tf` LUN 0/1/2 (+ bundle LUN 9 via `attach_bundle_disk`) |
| Step 10 ports | `network.tf` NSG (+30070 when `offline_install`) |
| Steps 1–5, 9, 11–16 | Manual / in-OS — run per the docs after `tofu apply` |

#!/bin/bash
# Automation Suite 2.2510 node preparation (docs "Manual: Preparing the
# installation" Steps 1, 8, 9, 10, 12). Run as root ON EACH NODE.
#
# Usage: sudo ./prepare-node.sh --version 2.2510.2 --role server|agent [--offline]
set -euo pipefail

VERSION="2.2510.2"
ROLE="server"
OFFLINE="false"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) VERSION="$2"; shift 2 ;;
    --role)    ROLE="$2"; shift 2 ;;
    --offline) OFFLINE="true"; shift ;;
    *) echo "unknown arg: $1" >&2; exit 1 ;;
  esac
done

INSTALL_DIR="/opt/UiPathAutomationSuite/${VERSION}"
INSTALLER_DIR="${INSTALL_DIR}/installer"
# Azure attaches data disks at fixed LUNs (set by the OpenTofu config):
LUN_CLUSTER="/dev/disk/azure/scsi1/lun0"
LUN_ETCD="/dev/disk/azure/scsi1/lun1"
LUN_DATA="/dev/disk/azure/scsi1/lun2"

echo "=== [Step 1] Download and extract as-installer.zip ==="
mkdir -p "${INSTALL_DIR}"
chmod -R 755 /opt/UiPathAutomationSuite
if [[ ! -d "${INSTALLER_DIR}" ]]; then
  wget -q -O "${INSTALL_DIR}/as-installer.zip" \
    "https://download.uipath.com/automation-suite/${VERSION}/installer-${VERSION}.zip"
  ( cd "${INSTALL_DIR}" && unzip -q as-installer.zip -d installer && chmod -R 755 installer )
fi
cd "${INSTALLER_DIR}"

echo "=== [Step 9] Kernel and OS-level settings ==="
# Disable swap (required)
swapoff -a
sed -i.bak '/\sswap\s/ s/^/#/' /etc/fstab
# sysctl for pod networking
cat >/etc/sysctl.d/99-automation-suite.conf <<'EOF'
net.ipv4.ip_forward = 1
net.ipv4.conf.all.rp_filter = 0
EOF
modprobe br_netfilter && echo br_netfilter >/etc/modules-load.d/br_netfilter.conf
cat >>/etc/sysctl.d/99-automation-suite.conf <<'EOF'
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
EOF
sysctl --system >/dev/null
# cgroup v2 check (mandatory from 2.2510.2)
if [[ "$(stat -fc %T /sys/fs/cgroup/)" != "cgroup2fs" ]]; then
  echo "WARNING: cgroup v2 not active. Enable with:"
  echo "  grubby --update-kernel=ALL --args=systemd.unified_cgroup_hierarchy=1 && reboot"
fi

echo "=== [Step 10] Node ports (firewalld, if running) ==="
if systemctl is-active --quiet firewalld; then
  for p in 443/tcp 6443/tcp 9345/tcp 2379/tcp 2380/tcp 10250/tcp 30071/tcp 9090/tcp 8472/udp; do
    firewall-cmd --permanent --add-port="$p" >/dev/null
  done
  [[ "${OFFLINE}" == "true" ]] && firewall-cmd --permanent --add-port=30070/tcp >/dev/null
  firewall-cmd --reload >/dev/null
else
  echo "firewalld not active - relying on Azure NSG rules."
fi

echo "=== [Step 8] Configure the disks (uipathctl rke2 disk) ==="
# Azure known issue: disks report as rotational; mark data disk as SSD.
for lun in "${LUN_DATA}"; do
  dev="$(basename "$(readlink -f "$lun")")"
  echo 0 > "/sys/block/${dev}/queue/rotational" || true
  echo "ACTION==\"add|change\", KERNEL==\"${dev}\", ATTR{queue/rotational}=\"0\"" \
    >/etc/udev/rules.d/99-ssd-"${dev}".rules
done
./bin/uipathctl rke2 disk --cluster-disk-name "${LUN_CLUSTER}"
if [[ "${ROLE}" == "server" ]]; then
  ./bin/uipathctl rke2 disk --etcd-disk-name "${LUN_ETCD}"
  ./bin/uipathctl rke2 disk --volume "${LUN_DATA}" --monitoring --insights
fi

echo "=== [Step 12] Validate and install required RPM packages ==="
./bin/uipathctl rke2 prereq run --only rpm || true
./bin/uipathctl rke2 prereq create --only rpm

echo "=== Node preparation complete (${ROLE}) ==="

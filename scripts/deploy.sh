#!/bin/bash
# Automation Suite deployment orchestrator - runs AFTER `tofu apply`.
# Executes the docs "Manual: Preparing the installation" steps on every node
# over SSH, distributes cluster_config.json, and validates prerequisites.
#
# Usage:
#   ./scripts/deploy.sh                # prepare nodes + config + validate (Steps 1,8-13,16)
#   ./scripts/deploy.sh --install      # ...then run the actual installation
#
# Reads settings from scripts/deploy.env (written by the wizard UI) and node
# IPs from `tofu output -json`.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TF_DIR="$(dirname "${SCRIPT_DIR}")"
cd "${TF_DIR}"

# Defaults, overridable via scripts/deploy.env
AS_VERSION="2.2510.2"
ADMIN_USER="asadmin"
SSH_KEY="${HOME}/.ssh/id_rsa"
OFFLINE="false"
AS_ADMIN_USER="admin"
AS_ADMIN_PASSWORD=""
SQL_USER=""
SQL_PASSWORD=""
DO_INSTALL="false"
[[ -f "${SCRIPT_DIR}/deploy.env" ]] && source "${SCRIPT_DIR}/deploy.env"
SSH_KEY="${SSH_KEY/#\~/$HOME}"
[[ "${1:-}" == "--install" ]] && DO_INSTALL="true"

TOFU="$(command -v tofu || command -v terraform)"
OUT="$(${TOFU} output -json)"
jqr() { echo "${OUT}" | python3 -c "import sys,json;o=json.load(sys.stdin);print(json.dumps(o$1['value']))" ; }

SERVER_IPS=($(jqr "['server_public_ips']" | python3 -c "import sys,json;print(' '.join(json.load(sys.stdin)))"))
AGENT_IPS=($(jqr "['agent_public_ips']" | python3 -c "import sys,json;print(' '.join(json.load(sys.stdin)))" 2>/dev/null || true))
FQDN="$(jqr "['cluster_fqdn']" | tr -d '"')"
SQL_FQDN="$(jqr "['sql_server_fqdn']" 2>/dev/null | tr -d '"' || echo "null")"

MULTINODE="false"; PROFILE="default"
[[ ${#SERVER_IPS[@]} -gt 1 ]] && MULTINODE="true" && PROFILE="ha"
INSTALL_TYPE="online"; [[ "${OFFLINE}" == "true" ]] && INSTALL_TYPE="offline"

SSH_OPTS=(-i "${SSH_KEY}" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=15)
run() { ssh "${SSH_OPTS[@]}" "${ADMIN_USER}@$1" "sudo bash -c '$2'"; }
put() { scp "${SSH_OPTS[@]}" "$2" "${ADMIN_USER}@$1:$3"; }

echo "### Cluster: fqdn=${FQDN} servers=${#SERVER_IPS[@]} agents=${#AGENT_IPS[@]} mode=${INSTALL_TYPE}"

echo "### [Steps 1,8,9,10,12] Preparing nodes"
for ip in "${SERVER_IPS[@]}"; do
  echo "--- server ${ip}"
  put "${ip}" "${SCRIPT_DIR}/prepare-node.sh" "/tmp/prepare-node.sh"
  run "${ip}" "bash /tmp/prepare-node.sh --version ${AS_VERSION} --role server $([[ ${OFFLINE} == true ]] && echo --offline)"
done
for ip in "${AGENT_IPS[@]}"; do
  echo "--- agent ${ip}"
  put "${ip}" "${SCRIPT_DIR}/prepare-node.sh" "/tmp/prepare-node.sh"
  run "${ip}" "bash /tmp/prepare-node.sh --version ${AS_VERSION} --role agent $([[ ${OFFLINE} == true ]] && echo --offline)"
done

echo "### [Step 13] Generating cluster_config.json (from template - REVIEW IT)"
CONFIG="$(mktemp)"
sed -e "s|__FQDN__|${FQDN}|g" \
    -e "s|__MULTINODE__|${MULTINODE}|g" \
    -e "s|__INSTALL_TYPE__|${INSTALL_TYPE}|g" \
    -e "s|__PROFILE__|${PROFILE}|g" \
    -e "s|__AS_ADMIN_USER__|${AS_ADMIN_USER}|g" \
    -e "s|__AS_ADMIN_PASSWORD__|${AS_ADMIN_PASSWORD}|g" \
    -e "s|__SQL_SERVER__|${SQL_FQDN}|g" \
    -e "s|__SQL_USER__|${SQL_USER}|g" \
    -e "s|__SQL_PASSWORD__|${SQL_PASSWORD}|g" \
    "${SCRIPT_DIR}/cluster_config.template.json" > "${CONFIG}"
# Same file on every node - never regenerate per node (docs warning)
for ip in "${SERVER_IPS[@]}" "${AGENT_IPS[@]}"; do
  put "${ip}" "${CONFIG}" "/tmp/cluster_config.json"
  run "${ip}" "mv /tmp/cluster_config.json /opt/UiPathAutomationSuite/${AS_VERSION}/installer/cluster_config.json"
done

FIRST="${SERVER_IPS[0]}"
INST="/opt/UiPathAutomationSuite/${AS_VERSION}/installer"

echo "### [Step 16] Validating prerequisites on first server"
run "${FIRST}" "cd ${INST} && ./bin/uipathctl rke2 prereq run cluster_config.json --versions versions/helm-charts.json" || {
  echo "Prerequisite validation reported issues - fix them before installing."; exit 1; }

if [[ "${DO_INSTALL}" == "true" ]]; then
  echo "### [Install] Infrastructure on first server (-k)"
  run "${FIRST}" "cd ${INST} && ./bin/uipathctl rke2 install -i cluster_config.json -o output.json -k --accept-license-agreement"
  for ip in "${SERVER_IPS[@]:1}"; do
    echo "### [Install] Joining server ${ip} (-j server)"
    run "${ip}" "cd ${INST} && ./bin/uipathctl rke2 install -i cluster_config.json -o output.json -j server --accept-license-agreement"
  done
  for ip in "${AGENT_IPS[@]}"; do
    echo "### [Install] Joining agent ${ip} (-j agent)"
    run "${ip}" "cd ${INST} && ./bin/uipathctl rke2 install -i cluster_config.json -o output.json -j agent --accept-license-agreement"
  done
  echo "### [Install] Shared components and services"
  run "${FIRST}" "cd ${INST} && export KUBECONFIG=/etc/rancher/rke2/rke2.yaml PATH=\$PATH:/var/lib/rancher/rke2/bin && ./bin/uipathctl prereq create cluster_config.json --versions versions/helm-charts.json && ./bin/uipathctl prereq run cluster_config.json --versions versions/helm-charts.json && ./bin/uipathctl manifest apply cluster_config.json --versions versions/helm-charts.json"
  echo "### Installation triggered. Access: https://${FQDN}"
else
  echo "### Nodes prepared and validated. Review cluster_config.json, then run:"
  echo "    ./scripts/deploy.sh --install"
fi

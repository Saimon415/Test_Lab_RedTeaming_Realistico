#!/usr/bin/env bash
# build.sh -- costruisce le immagini VM PRE-BAKED del range con virt-customize.
#
# Le due VM libvirt (ci-runner, k8s-node) girano su reti INTERNE senza egress:
# non possono scaricare pacchetti al boot. Qui prepariamo immagini qcow2 con il
# software gia' dentro; cloud-init al boot configura solo rete/hostname/SSH.
#
# Uso:
#   sudo ./build.sh ci-runner
#   sudo ./build.sh k8s-node
#   sudo ./build.sh all
#
# Prerequisiti host di BUILD (non del range): servono rete e questi tool:
#   sudo apt-get install -y libguestfs-tools qemu-utils curl
# virt-customize abilita la rete nell'appliance di default (--network), quindi
# i 'curl'/'apt' interni funzionano: serve connettivita' sull'host di build.
#
# Output (combacia con i default Terraform, variabili vm_image_*):
#   /var/lib/libvirt/images/cr-base-ci-runner.qcow2
#   /var/lib/libvirt/images/cr-base-k8s-node.qcow2
#
# NOTA ONESTA: questo script NON e' stato eseguito nell'ambiente di sviluppo del
# repo (niente libguestfs/KVM li'). E' la "ricetta" verificata a lettura: la
# build di k8s-node (k3s air-gap + Falco modern-eBPF + wazuh-agent) e' la piu'
# delicata e puo' richiedere un paio di iterazioni sul kernel reale dell'host.
set -euo pipefail

ROLE="${1:-}"
case "$ROLE" in
  ci-runner|k8s-node) ROLES=("$ROLE") ;;
  all)                ROLES=(ci-runner k8s-node) ;;
  *) echo "uso: $0 <ci-runner|k8s-node|all>" >&2; exit 2 ;;
esac

OUT_DIR="${OUT_DIR:-/var/lib/libvirt/images}"
CACHE_DIR="${CACHE_DIR:-$OUT_DIR}"
BASE_URL="${BASE_URL:-https://cloud.debian.org/images/cloud/bookworm/latest/debian-12-genericcloud-amd64.qcow2}"
BASE_IMG="$CACHE_DIR/debian-12-genericcloud-amd64.qcow2"
DISK_SIZE="${DISK_SIZE:-20G}"

# Versioni pinnate (override via env). k3s deve essere coerente col ruolo prod_k3s.
K3S_VERSION="${K3S_VERSION:-v1.30.6+k3s1}"

command -v virt-customize >/dev/null || { echo "FAIL: manca virt-customize -> sudo apt-get install -y libguestfs-tools" >&2; exit 1; }
command -v qemu-img       >/dev/null || { echo "FAIL: manca qemu-img -> sudo apt-get install -y qemu-utils" >&2; exit 1; }
command -v curl           >/dev/null || { echo "FAIL: manca curl" >&2; exit 1; }

export LIBGUESTFS_BACKEND="${LIBGUESTFS_BACKEND:-direct}"
mkdir -p "$OUT_DIR"

# ---- base condivisa ----
if [ ! -f "$BASE_IMG" ]; then
  echo "[*] scarico la base Debian 12 genericcloud"
  curl -fL "$BASE_URL" -o "$BASE_IMG.part"
  mv "$BASE_IMG.part" "$BASE_IMG"
else
  echo "[*] base gia' presente: $BASE_IMG"
fi

customize_common() { # $1 = immagine
  virt-customize -a "$1" \
    --update \
    --install qemu-guest-agent,python3,sudo,ca-certificates,curl,gnupg,apt-transport-https \
    --run-command 'systemctl enable qemu-guest-agent' \
    --run-command 'systemctl enable serial-getty@ttyS0.service || true'
}

customize_ci_runner() { # $1 = immagine
  virt-customize -a "$1" \
    --run-command 'install -m0755 -d /etc/apt/keyrings' \
    --run-command 'curl -fsSL https://download.docker.com/linux/debian/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg && chmod a+r /etc/apt/keyrings/docker.gpg' \
    --run-command 'echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/debian bookworm stable" > /etc/apt/sources.list.d/docker.list' \
    --run-command 'curl -fsSL https://packages.gitlab.com/install/repositories/runner/gitlab-runner/script.deb.sh | bash' \
    --run-command 'apt-get update' \
    --install docker-ce,docker-ce-cli,containerd.io,docker-buildx-plugin,docker-compose-plugin,gitlab-runner \
    --run-command 'systemctl enable docker' \
    --run-command 'systemctl disable gitlab-runner 2>/dev/null || true'
}

customize_k8s_node() { # $1 = immagine
  # k3s AIR-GAP: binario + tarball immagini pre-caricato (niente egress al boot).
  virt-customize -a "$1" \
    --mkdir /var/lib/rancher/k3s/agent/images \
    --run-command "curl -fL https://github.com/k3s-io/k3s/releases/download/${K3S_VERSION}/k3s -o /usr/local/bin/k3s && chmod +x /usr/local/bin/k3s" \
    --run-command "curl -fL https://github.com/k3s-io/k3s/releases/download/${K3S_VERSION}/k3s-airgap-images-amd64.tar.zst -o /var/lib/rancher/k3s/agent/images/k3s-airgap-images-amd64.tar.zst" \
    --run-command 'curl -fsSL https://get.k3s.io -o /usr/local/bin/k3s-install.sh && chmod +x /usr/local/bin/k3s-install.sh' \
    --run-command 'INSTALL_K3S_SKIP_DOWNLOAD=true INSTALL_K3S_SKIP_START=true INSTALL_K3S_SKIP_ENABLE=true /usr/local/bin/k3s-install.sh' \
    --run-command 'curl -fsSL https://falco.org/repo/falcosecurity-packages.asc | gpg --dearmor -o /usr/share/keyrings/falco-archive-keyring.gpg' \
    --run-command 'echo "deb [signed-by=/usr/share/keyrings/falco-archive-keyring.gpg] https://download.falco.org/packages/deb stable main" > /etc/apt/sources.list.d/falcosecurity.list' \
    --run-command 'curl -fsSL https://packages.wazuh.com/key/GPG-KEY-WAZUH | gpg --dearmor -o /usr/share/keyrings/wazuh.gpg' \
    --run-command 'echo "deb [signed-by=/usr/share/keyrings/wazuh.gpg] https://packages.wazuh.com/4.x/apt/ stable main" > /etc/apt/sources.list.d/wazuh.list' \
    --run-command 'apt-get update' \
    --run-command 'DEBIAN_FRONTEND=noninteractive FALCO_FRONTEND=noninteractive FALCO_DRIVER_CHOICE=modern_ebpf apt-get install -y falco' \
    --run-command 'DEBIAN_FRONTEND=noninteractive WAZUH_MANAGER=placeholder apt-get install -y wazuh-agent' \
    --run-command 'systemctl disable falco-modern-bpf falco-bpf falco-kmod falco 2>/dev/null || true' \
    --run-command 'systemctl disable wazuh-agent 2>/dev/null || true'
  # NB modern-eBPF (CO-RE) richiede BTF nel kernel guest (/sys/kernel/btf/vmlinux),
  # presente nei kernel Debian 12. Il ruolo Ansible sec_falco CONFIGURA il driver.
}

finalize() { # $1 = immagine
  virt-customize -a "$1" \
    --run-command 'apt-get clean' \
    --run-command 'cloud-init clean --logs 2>/dev/null || true' \
    --truncate /etc/machine-id
}

for r in "${ROLES[@]}"; do
  out="$OUT_DIR/cr-base-$r.qcow2"
  echo "=============================================================="
  echo "[*] costruisco immagine ruolo '$r' -> $out"
  echo "=============================================================="
  cp --reflink=auto "$BASE_IMG" "$out"
  qemu-img resize "$out" "$DISK_SIZE"
  customize_common "$out"
  case "$r" in
    ci-runner) customize_ci_runner "$out" ;;
    k8s-node)  customize_k8s_node  "$out" ;;
  esac
  finalize "$out"
  echo "[ok] creata $out"
done

echo "[fine] immagini pronte in $OUT_DIR. Rilancia:  sudo ./setup.sh"

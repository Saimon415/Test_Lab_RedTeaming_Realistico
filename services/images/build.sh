#!/usr/bin/env bash
# build.sh -- costruisce le immagini VM PRE-BAKED del range con virt-customize.
#
# Le VM libvirt del range girano su reti INTERNE senza egress: non possono
# scaricare pacchetti al boot. Qui prepariamo immagini qcow2 con il software
# gia' dentro; cloud-init al boot configura solo rete/hostname/SSH.
#
# Uso:
#   sudo ./build.sh ci-runner
#   sudo ./build.sh k8s-node
#   sudo ./build.sh ipa
#   sudo ./build.sh all
#
# Prerequisiti host di BUILD (non del range): servono rete e questi tool:
#   sudo apt-get install -y libguestfs-tools qemu-utils curl
# virt-customize abilita la rete nell'appliance di default (--network), quindi
# i 'curl'/'apt'/'dnf' interni funzionano: serve connettivita' sull'host di build.
#
# Basi per ruolo (ogni ruolo ha SO diverso):
#   - ci-runner, k8s-node : Debian 12 genericcloud
#   - ipa                 : Rocky 9 GenericCloud (freeipa-server affidabile solo
#                           su famiglia RHEL; dnf, non apt)
#
# Output (combacia con i default Terraform, variabili vm_image_*):
#   /var/lib/libvirt/images/cr-base-ci-runner.qcow2
#   /var/lib/libvirt/images/cr-base-k8s-node.qcow2
#   /var/lib/libvirt/images/cr-base-ipa.qcow2
#
# NOTA ONESTA: questo script NON e' stato eseguito nell'ambiente di sviluppo del
# repo (niente libguestfs/KVM li'). E' la "ricetta" verificata a lettura: la
# build di k8s-node (k3s air-gap + Falco modern-eBPF + wazuh-agent) e la build
# ipa (freeipa-server) sono le piu' delicate e possono richiedere un paio di
# iterazioni sul kernel reale dell'host.
set -euo pipefail

ROLE="${1:-}"
case "$ROLE" in
  ci-runner|k8s-node|ipa) ROLES=("$ROLE") ;;
  all)                    ROLES=(ci-runner k8s-node ipa) ;;
  *) echo "uso: $0 <ci-runner|k8s-node|ipa|all>" >&2; exit 2 ;;
esac

OUT_DIR="${OUT_DIR:-/var/lib/libvirt/images}"
CACHE_DIR="${CACHE_DIR:-$OUT_DIR}"
DISK_SIZE="${DISK_SIZE:-20G}"

# Basi per distro (override via env).
DEBIAN_URL="${BASE_URL:-https://cloud.debian.org/images/cloud/bookworm/latest/debian-12-genericcloud-amd64.qcow2}"
DEBIAN_IMG="$CACHE_DIR/debian-12-genericcloud-amd64.qcow2"
ROCKY_URL="${ROCKY_URL:-https://dl.rockylinux.org/pub/rocky/9/images/x86_64/Rocky-9-GenericCloud-Base.latest.x86_64.qcow2}"
ROCKY_IMG="$CACHE_DIR/Rocky-9-GenericCloud-Base.latest.x86_64.qcow2"

# Versioni pinnate (override via env). k3s deve essere coerente col ruolo prod_k3s.
K3S_VERSION="${K3S_VERSION:-v1.30.6+k3s1}"

command -v virt-customize >/dev/null || { echo "FAIL: manca virt-customize -> sudo apt-get install -y libguestfs-tools" >&2; exit 1; }
command -v qemu-img       >/dev/null || { echo "FAIL: manca qemu-img -> sudo apt-get install -y qemu-utils" >&2; exit 1; }
command -v curl           >/dev/null || { echo "FAIL: manca curl" >&2; exit 1; }

export LIBGUESTFS_BACKEND="${LIBGUESTFS_BACKEND:-direct}"
mkdir -p "$OUT_DIR"

distro_of_role() { # $1 = ruolo -> stampa 'debian' | 'rocky'
  case "$1" in
    ipa) echo rocky ;;
    *)   echo debian ;;
  esac
}

ensure_base() { # $1 = distro -> scarica la base se assente, stampa il path
  local distro="$1" url img
  case "$distro" in
    rocky)  url="$ROCKY_URL";  img="$ROCKY_IMG" ;;
    *)      url="$DEBIAN_URL"; img="$DEBIAN_IMG" ;;
  esac
  if [ ! -f "$img" ]; then
    echo "[*] scarico la base $distro" >&2
    curl -fL "$url" -o "$img.part"
    mv "$img.part" "$img"
  else
    echo "[*] base $distro gia' presente: $img" >&2
  fi
  echo "$img"
}

# ---- common per distro (qemu-guest-agent + python3 + console seriale) ----
customize_common_debian() { # $1 = immagine
  virt-customize -a "$1" \
    --update \
    --install qemu-guest-agent,python3,sudo,ca-certificates,curl,gnupg,apt-transport-https \
    --run-command 'systemctl enable qemu-guest-agent' \
    --run-command 'systemctl enable serial-getty@ttyS0.service || true'
}

customize_common_rocky() { # $1 = immagine
  virt-customize -a "$1" \
    --install qemu-guest-agent,python3,sudo,ca-certificates,curl \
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

customize_ipa() { # $1 = immagine
  # FreeIPA server + DNS integrato + tool client (ipa/kinit). L'install vero e
  # proprio (ipa-server-install) lo lancia il ruolo Ansible identity_freeipa al
  # primo 'range up', OFFLINE: qui mettiamo solo i pacchetti. freeipa-server-dns
  # abilita il --setup-dns (bind-dyndb-ldap). SELinux resta ENFORCING: FreeIPA
  # porta la propria policy e in VM (systemd nativo) funziona senza attriti.
  virt-customize -a "$1" \
    --install freeipa-server,freeipa-server-dns,ipa-client,python3-libselinux \
    --run-command 'systemctl disable firewalld 2>/dev/null || true' \
    --run-command 'rm -f /etc/cloud/cloud.cfg.d/99-disable-network-config.cfg' \
    --run-command 'grep -rlsZ "config: *disabled" /etc/cloud/cloud.cfg.d/ 2>/dev/null | xargs -0 -r rm -f || true'
  # IMPORTANTE: le cloud-image RHEL-family spediscono spesso
  # /etc/cloud/cloud.cfg.d/99-disable-network-config.cfg con "network: {config:
  # disabled}" -> cloud-init IGNORA il network-config del datasource, la NIC resta
  # su DHCP (nessun server sulla rete identity interna) e non prende IP statico
  # (sintomo: eth0 con solo IPv6 link-local, boot bloccato su NetworkManager-wait-
  # online). Qui RIMUOVIAMO quel disable cosi' cloud-init applica il nostro
  # network-config (IP statico). Vale solo per la base Rocky; innocuo altrove.
  #
  # firewalld disabilitato: la segmentazione L3 e' imposta dal ruolo fw_router
  # sull'host (nftables), non dal firewall del guest. Il ruolo identity_freeipa
  # lo ri-assicura comunque spento prima dell'install (idempotenza).
}

finalize() { # $1 = immagine, $2 = distro
  local clean
  case "$2" in
    rocky) clean='dnf clean all' ;;
    *)     clean='apt-get clean' ;;
  esac
  # Sigilla l'immagine: niente stato cloud-init residuo (instance-id/sem/dati),
  # altrimenti alla prima accensione della VM cloud-init potrebbe considerare
  # l'istanza "non nuova" e saltare l'applicazione del network-config. Il
  # `cloud-init clean` offline è inaffidabile (|| true), quindi rimuoviamo lo
  # stato a mano via filesystem (operazione sempre valida in virt-customize).
  virt-customize -a "$1" \
    --run-command "$clean" \
    --run-command 'cloud-init clean --logs --seed 2>/dev/null || true' \
    --run-command 'rm -rf /var/lib/cloud/instances /var/lib/cloud/instance /var/lib/cloud/data /var/lib/cloud/sem 2>/dev/null || true' \
    --truncate /etc/machine-id
}

for r in "${ROLES[@]}"; do
  distro="$(distro_of_role "$r")"
  base="$(ensure_base "$distro")"
  out="$OUT_DIR/cr-base-$r.qcow2"
  echo "=============================================================="
  echo "[*] costruisco immagine ruolo '$r' (base $distro) -> $out"
  echo "=============================================================="
  cp --reflink=auto "$base" "$out"
  qemu-img resize "$out" "$DISK_SIZE"
  case "$distro" in
    rocky) customize_common_rocky  "$out" ;;
    *)     customize_common_debian "$out" ;;
  esac
  case "$r" in
    ci-runner) customize_ci_runner "$out" ;;
    k8s-node)  customize_k8s_node  "$out" ;;
    ipa)       customize_ipa       "$out" ;;
  esac
  finalize "$out" "$distro"
  echo "[ok] creata $out"
done

echo "[fine] immagini pronte in $OUT_DIR. Rilancia:  sudo ./setup.sh"

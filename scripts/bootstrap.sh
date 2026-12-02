#!/usr/bin/env bash
# bootstrap.sh -- setup one-shot del cyber range da host pulito.
# Flusso: prerequisiti+versioni -> collection -> SSH key -> tfvars -> range up
#         (terraform+ansible+verify) -> healthcheck end-to-end.
# Rispetta i 4 principi: idempotente, restart-safe, niente errori ingoiati,
# auto-verificante (termina con un check che dimostra lo stato).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
# shellcheck source=lib.sh
. "$HERE/lib.sh"

# ---- prerequisiti host ----
log "Controllo prerequisiti host"
require docker terraform ansible ansible-playbook ansible-galaxy nft virsh python3 git ssh-keygen

ver_ge() { [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" = "$2" ]; }
check_ver() { # nome corrente minimo
  if ver_ge "$2" "$3"; then log "OK   - $1 $2 (>= $3)"; else die "FAIL - $1 $2 < $3 richiesto"; fi
}

# ---- motore container: Docker reale vs Podman mascherato da 'docker' ----
# Su distro come ParrotOS, 'docker' può essere Podman (podman-docker). Podman,
# soprattutto rootless, cambia rete (netavark), porte privilegiate e superficie
# di escape: NON è supportato di default. Rileviamo ESPLICITAMENTE e ci fermiamo
# con un messaggio utile (principio 3: niente fallimenti a metà), salvo override.
is_podman() {
  docker --version 2>/dev/null | grep -qiE 'podman' && return 0
  docker info 2>/dev/null | grep -qiE 'podman|netavark|buildah' && return 0
  local real; real="$(command -v docker 2>/dev/null)"
  [ -n "$real" ] && readlink -f "$real" 2>/dev/null | grep -qi podman && return 0
  return 1
}

PODMAN_MODE=0
if is_podman; then
  if [ "${RANGE_ALLOW_PODMAN:-0}" = "1" ]; then
    PODMAN_MODE=1
    warn "Rilevato Podman al posto di Docker. Procedo perché RANGE_ALLOW_PODMAN=1."
    warn "Percorso NON supportato ufficialmente (vedi README > Motore container)."
    if [ "$(id -u)" -ne 0 ]; then
      warn "Podman sembra rootless: i servizi su porte <1024 (LDAP/DNS/syslog) e"
      warn "gli scenari privilegiati falliranno. Usa Podman ROOTFUL (sudo)."
    fi
    _sock="/run/podman/podman.sock"
    [ -S "$_sock" ] || _sock="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/podman/podman.sock"
    [ -S "$_sock" ] || die "Socket API Podman assente. Abilitalo (rootful): 'sudo systemctl enable --now podman.socket'. Senza, Ansible community.docker non può parlare col motore."
    export DOCKER_HOST="unix://${_sock}"
    log "OK   - Podman rootful con socket API: $_sock"
  else
    die "$(printf '%s\n' \
      "Rilevato Podman mascherato da 'docker' (es. ParrotOS / podman-docker)." \
      "Questo lab è costruito e verificato su Docker Engine REALE (rootful)." \
      "Con Podman cambiano/si rompono aspetti rilevanti per la fedeltà:" \
      "  - rete netavark/CNI: i bridge non seguono lo schema br-<id> usato da" \
      "    Suricata e l'anti-scan nftables (table inet fw) può confliggere;" \
      "  - rootless: i servizi su porte <1024 (LDAP 389, DNS 53, syslog 514) non partono;" \
      "  - modello privilegi e superficie di container-escape differenti." \
      "Opzioni:" \
      "  1) (consigliata) installa Docker Engine reale." \
      "  2) a tuo rischio, Podman ROOTFUL: 'sudo systemctl enable --now podman.socket'" \
      "     ed esporta RANGE_ALLOW_PODMAN=1. Dettagli e limiti nel README.")"
  fi
fi

_tf_ver="$(terraform version -json 2>/dev/null | python3 -c 'import sys,json;print(json.load(sys.stdin)["terraform_version"])' 2>/dev/null || echo 0)"
_ans_ver="$(ansible --version | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"
_py_ver="$(python3 -c 'import platform;print(platform.python_version())')"
if [ "$PODMAN_MODE" = "1" ]; then
  _pm_ver="$(podman --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || echo 0)"
  check_ver podman "$_pm_ver" "4.0.0"
else
  _docker_ver="$(docker version -f '{{.Server.Version}}' 2>/dev/null || docker --version | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"
  check_ver docker "$_docker_ver" "20.10.0"
fi
check_ver terraform "$_tf_ver" "1.6.0"
check_ver ansible "$_ans_ver" "2.15.0"
check_ver python3 "$_py_ver" "3.9.0"

# ---- RAM (il range mira a ~32GB; profilo ridotto ~18-20GB) ----
mem_gb="$(awk '/MemTotal/{printf "%d", $2/1024/1024}' /proc/meminfo)"
if [ "$mem_gb" -lt 16 ]; then
  die "RAM insufficiente: ${mem_gb}GB (<16GB). Il range richiede ~32GB."
elif [ "$mem_gb" -lt 30 ]; then
  warn "RAM ${mem_gb}GB: sotto i 32GB consigliati. Usa il profilo ridotto."
else
  log "OK   - RAM ${mem_gb}GB"
fi

# ---- collection Ansible ----
log "Installo le collection Ansible richieste"
ansible-galaxy collection install -r "$ROOT/ansible/requirements.yml"

# ---- chiave SSH per le VM (idempotente) ----
key="${CR_SSH_KEY:-$HOME/.ssh/cr_range_ed25519}"
if [ ! -f "$key" ]; then
  log "Genero la chiave SSH per le VM: $key"
  ssh-keygen -t ed25519 -N '' -C 'ansible@range' -f "$key"
else
  log "Chiave SSH già presente: $key"
fi

# ---- terraform.tfvars (creato solo se assente: non sovrascrive edit utente) ----
tfvars="$ROOT/terraform/terraform.tfvars"
if [ ! -f "$tfvars" ]; then
  log "Creo terraform.tfvars da esempio e inietto la chiave pubblica"
  cp "$ROOT/terraform/terraform.tfvars.example" "$tfvars"
  python3 - "$tfvars" "$(cat "$key.pub")" <<'PY'
import sys, re, json
path, pub = sys.argv[1], sys.argv[2]
s = open(path).read()
s = re.sub(r'ssh_public_key\s*=.*', 'ssh_public_key = ' + json.dumps(pub), s)
open(path, 'w').write(s)
PY
else
  log "terraform.tfvars già presente: lo lascio invariato"
fi

# ---- prerequisiti VM libvirt (fail-fast: niente errori a meta' 'terraform apply') ----
# Mancavano al preflight e rompevano l'apply su host "puliti":
#   1) mkisofs  : il provider dmacvicar/libvirt 0.8.x lo invoca per NOME (nessun fallback)
#   2) pool     : lo storage pool dei volumi deve esistere ed essere attivo
#   3) immagine : la qcow2 base PRE-BAKED deve esistere (reti interne senza egress)
# I valori reali vengono letti da terraform.tfvars (con fallback ai default).
log "Controllo prerequisiti VM libvirt"
_uri="$(sed -n 's/^[[:space:]]*libvirt_uri[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$tfvars")";  _uri="${_uri:-qemu:///system}"
_pool="$(sed -n 's/^[[:space:]]*libvirt_pool[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$tfvars")"; _pool="${_pool:-default}"
_img_ci="$(sed -n 's/^[[:space:]]*vm_image_ci_runner[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$tfvars")";  _img_ci="${_img_ci:-/var/lib/libvirt/images/cr-base-ci-runner.qcow2}"
_img_k8s="$(sed -n 's/^[[:space:]]*vm_image_k8s_node[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$tfvars")"; _img_k8s="${_img_k8s:-/var/lib/libvirt/images/cr-base-k8s-node.qcow2}"
_img_ipa="$(sed -n 's/^[[:space:]]*vm_image_ipa[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$tfvars")"; _img_ipa="${_img_ipa:-/var/lib/libvirt/images/cr-base-ipa.qcow2}"

command -v mkisofs >/dev/null 2>&1 || die "$(printf '%s\n' \
  "'mkisofs' assente: il provider libvirt lo invoca per creare l'ISO cloud-init." \
  'Fix (Debian/Parrot):' \
  '  sudo apt-get update && sudo apt-get install -y genisoimage' \
  '  command -v mkisofs >/dev/null || sudo ln -sf "$(command -v genisoimage)" /usr/local/bin/mkisofs')"

if ! virsh -c "$_uri" pool-info "$_pool" >/dev/null 2>&1; then
  die "$(printf '%s\n' \
    "Storage pool libvirt '$_pool' assente su $_uri. Crealo (come root):" \
    "  sudo virsh pool-define-as $_pool dir --target /var/lib/libvirt/images" \
    "  sudo virsh pool-build $_pool && sudo virsh pool-start $_pool && sudo virsh pool-autostart $_pool")"
fi
# Attivo? 'pool-list --name' elenca SOLO i pool attivi, per NOME: output non
# localizzato. Evitiamo il parsing dello stato testuale di pool-info, che e'
# tradotto per locale (su host in italiano stampa "attivo", non "running").
if ! virsh -c "$_uri" pool-list --name 2>/dev/null | grep -qx "$_pool"; then
  die "$(printf '%s\n' \
    "Storage pool libvirt '$_pool' presente ma non attivo. Avvialo:" \
    "  sudo virsh pool-start $_pool && sudo virsh pool-autostart $_pool")"
fi

for _pair in "ci-runner:$_img_ci" "k8s-node:$_img_k8s" "ipa:$_img_ipa"; do
  _r="${_pair%%:*}"; _f="${_pair#*:}"
  [ -f "$_f" ] || die "$(printf '%s\n' \
    "Immagine base VM '$_r' assente: $_f" \
    "Costruiscila (su un host con rete): sudo ./services/images/build.sh $_r" \
    "Dettagli: services/images/README.md e docs/IMAGES.md.")"
done
log "OK   - prerequisiti VM libvirt (mkisofs, pool '$_pool', immagini pre-baked)"

# ---- provisioning + verify ----
log "Provisioning del range (terraform + ansible + verify)"
"$ROOT/scripts/range" up

# ---- healthcheck end-to-end (Fase F) ----
if [ -x "$ROOT/scripts/healthcheck.sh" ]; then
  log "Health check end-to-end dell'infrastruttura"
  "$ROOT/scripts/range" healthcheck
else
  warn "healthcheck end-to-end non ancora disponibile (Fase F): salto. 'range verify' è già passato."
fi

log "Bootstrap completato con successo."

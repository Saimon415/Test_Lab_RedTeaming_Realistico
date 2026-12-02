#!/usr/bin/env bash
# range_reset.sh -- ripristino del range a uno stato noto-buono.
#
# Reverte le VM libvirt a uno snapshot baseline, azzera lo stato Docker
# (container + volumi dati del range) e ri-provisiona in modo idempotente.
# Il chiamante (`range reset`) esegue `verify` subito dopo.
#
# Uso:
#   range reset              # torna allo snapshot 'baseline'
#   range reset --to TAG     # torna allo snapshot TAG
#   range reset --init       # crea gli snapshot baseline delle VM (prima volta)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
# shellcheck source=lib.sh
. "$HERE/lib.sh"

RESET_VMS="${RESET_VMS:-cr-ci-runner cr-k8s-node}"
TAG="baseline"
MODE="revert"
while [ $# -gt 0 ]; do
  case "$1" in
    --to) TAG="${2:?--to richiede un TAG}"; shift 2 ;;
    --init) MODE="init"; shift ;;
    *) die "opzione sconosciuta: $1" ;;
  esac
done

require docker ansible-playbook virsh terraform

# --- Modalità init: stabilisce la baseline e termina ----------------------
if [ "$MODE" = "init" ]; then
  for d in $RESET_VMS; do
    log "snapshot baseline: ${d}@${TAG}"
    virsh snapshot-create-as --domain "$d" --name "$TAG" \
      --description "range baseline" --atomic >/dev/null
  done
  log "baseline creata. Da ora 'range reset' riporta a questo stato."
  exit 0
fi

# --- 1) Revert delle VM allo snapshot baseline ----------------------------
for d in $RESET_VMS; do
  if virsh snapshot-list --domain "$d" --name 2>/dev/null | grep -qx "$TAG"; then
    log "revert VM ${d} -> ${TAG}"
    virsh snapshot-revert --domain "$d" --snapshot "$TAG" --running
  else
    die "snapshot '${TAG}' assente per ${d}. Crea prima la baseline: range reset --init"
  fi
done

# --- 2) Azzeramento stato Docker (container + volumi dati del range) -------
log "rimuovo i container del range"
cids="$(docker ps -aq --filter name=cr- 2>/dev/null || true)"
# shellcheck disable=SC2086
[ -z "$cids" ] || docker rm -f $cids >/dev/null
log "rimuovo i volumi dati del range"
vols="$(docker volume ls -q --filter name=cr- 2>/dev/null || true)"
# shellcheck disable=SC2086
[ -z "$vols" ] || docker volume rm $vols >/dev/null

# --- 3) Ri-provisioning idempotente (rebuild pulito) ----------------------
log "terraform apply (reti + VM)"
( cd "$ROOT/terraform" && terraform init -input=false >/dev/null && terraform apply -auto-approve )
log "ansible site.yml (rebuild pulito)"
ansible-playbook -i "$ROOT/ansible/inventory/hosts.yml" "$ROOT/ansible/site.yml"
log "reset completato — 'verify' viene eseguito dal chiamante"

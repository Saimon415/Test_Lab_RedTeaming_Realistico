#!/usr/bin/env bash
# range_teardown.sh -- rimozione COMPLETA (cold) delle risorse del range.
#
# E' l'opposto di 'up': azzera reti, VM, volumi e container CREATI dal range,
# lasciando INTATTI il pool libvirt e le immagini base (cr-base-*.qcow2).
#
# A differenza di 'reset' (warm: revert a snapshot baseline), questo e' pensato
# anche per i RESIDUI di un apply abortito: rimuove le risorse che esistono
# sull'host ma NON sono (piu') tracciate nello stato terraform, quindi risolve
# gli errori "exists already" / "network ... already exists" al re-apply.
#
# Idempotente e tollerante: ogni rimozione e' best-effort (nessun errore se la
# risorsa non c'e'). NON tocca pool/immagini base.
#
# Uso:  sudo ./scripts/range_teardown.sh      (oppure: make teardown / range teardown)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
# shellcheck source=lib.sh
. "$HERE/lib.sh"

require docker virsh
LIBVIRT_URI="${LIBVIRT_URI:-qemu:///system}"
POOL="${LIBVIRT_POOL:-default}"
VMS="${RESET_VMS:-cr-ci-runner cr-k8s-node cr-ipa}"
NETS="${RANGE_NETS:-cr-dmz cr-corp cr-prod cr-identity cr-security}"
VOLS="${RANGE_VOLS:-cr-ci-runner-cloudinit.iso cr-k8s-node-cloudinit.iso cr-ipa-cloudinit.iso cr-ci-runner.qcow2 cr-k8s-node.qcow2 cr-ipa.qcow2}"
# IP statici (cloud-init) delle VM: servono per dimenticarne le host key SSH al
# teardown (vedi sezione 5). Ogni rebuild ricrea le VM con host key NUOVE: se le
# vecchie restano in known_hosts, ansible (host_key_checking=True) rifiuta la
# connessione con "REMOTE HOST IDENTIFICATION HAS CHANGED" e il deploy muore sul
# wait_for_connection della fase Identity. ipa=.40.10 ci-runner=.20.11 k8s=.30.10
VM_IPS="${RANGE_VM_IPS:-10.10.40.10 10.10.20.11 10.10.30.10}"
# Volumi dati Docker dei servizi. ATTENZIONE: i nomi NON sono prefissati 'cr-',
# quindi il filtro "name=cr-" sotto NON li prende: vanno rimossi per nome. Se
# restano, un servizio fallito riusa lo stato sporco al re-apply e l'install non
# riparte mai pulita. NB 'ipa-data' è il volume della VECCHIA variante FreeIPA in
# container: resta in lista per ripulire chi migra dal container alla VM.
DVOLS="${RANGE_DVOLS:-ipa-data gitlab-data gitlab-config gitlab-logs registry-data keycloak-data pg-prod-data vault-data webapp-data cr-wazuh-data}"

# --- 1) terraform destroy best-effort (rimuove cio' che e' nello stato) -------
if command -v terraform >/dev/null 2>&1; then
  log "terraform destroy (best-effort)"
  ( cd "$ROOT/terraform" && terraform init -input=false >/dev/null 2>&1 && terraform destroy -auto-approve ) \
    || warn "terraform destroy non completo: proseguo con la pulizia forzata dei residui"
fi

# --- 2) container + volumi dati del range -------------------------------------
log "rimuovo i container del range"
cids="$(docker ps -aq --filter name=cr- 2>/dev/null || true)"
# shellcheck disable=SC2086
[ -z "$cids" ] || docker rm -f $cids >/dev/null 2>&1 || true
log "rimuovo i volumi dati del range"
# a) volumi con prefisso 'cr-' (filtro)
dvols="$(docker volume ls -q --filter name=cr- 2>/dev/null || true)"
# shellcheck disable=SC2086
[ -z "$dvols" ] || docker volume rm $dvols >/dev/null 2>&1 || true
# b) volumi dati dei servizi con nome esplicito (non prefissati 'cr-')
for v in $DVOLS; do
  docker volume rm "$v" >/dev/null 2>&1 && log "volume dati rimosso: $v" || true
done

# --- 3) reti docker segmentate (residui non in stato) -------------------------
for n in $NETS; do
  docker network rm "$n" >/dev/null 2>&1 && log "rete rimossa: $n" || true
done

# --- 4) VM libvirt: domini + volumi disco + cloudinit ISO (residui) -----------
for d in $VMS; do
  virsh -c "$LIBVIRT_URI" destroy "$d"  >/dev/null 2>&1 || true
  virsh -c "$LIBVIRT_URI" undefine "$d" --nvram >/dev/null 2>&1 \
    || virsh -c "$LIBVIRT_URI" undefine "$d" >/dev/null 2>&1 || true
done
for v in $VOLS; do
  virsh -c "$LIBVIRT_URI" vol-delete "$v" --pool "$POOL" >/dev/null 2>&1 && log "volume rimosso: $v" || true
done

# --- 5) host key SSH stantie delle VM ricreate --------------------------------
# Le VM appena distrutte verranno ricreate al prossimo 'up' con host key diverse.
# Dimentichiamole ORA da known_hosts, altrimenti il re-apply fallisce la verifica
# host key (strict checking) sulla fase Identity. ansible gira come root: pulisco
# il known_hosts di root; se il teardown è lanciato via sudo da un utente, pulisco
# anche il suo. Best-effort: ssh-keygen non è fatale se il file o l'entry mancano.
log "dimentico le host key SSH delle VM ricreate"
kh_files="/root/.ssh/known_hosts"
[ -n "${SUDO_USER:-}" ] && kh_files="$kh_files $(eval echo "~${SUDO_USER}")/.ssh/known_hosts"
for kh in $kh_files; do
  [ -f "$kh" ] || continue
  for ip in $VM_IPS; do
    ssh-keygen -f "$kh" -R "$ip" >/dev/null 2>&1 || true
  done
done

log "teardown completato. Pool '$POOL' e immagini base NON toccati."
log "Per ricreare da pulito:  sudo ./setup.sh   (oppure: make up)"

#!/usr/bin/env bash
# Libreria comune per gli script del cyber range.
# Impone i principi: strict mode (nessun errore ingoiato), logging esplicito,
# helper idempotenti e primitive assert/retry usate da ogni verify.
#
# Uso:  . "$(dirname "$0")/lib.sh"
set -euo pipefail

# ---- ambiente Ansible (robusto rispetto alla cwd) ------------------------
# setup.sh/range lanciano ansible-playbook dalla ROOT del repo: senza questo
# ansible non caricherebbe ansible/ansible.cfg (cercato come ./ansible.cfg) ne'
# troverebbe i ruoli (cercherebbe in <playbook_dir>/roles, cioe' playbooks/roles,
# non in ansible/roles). Usiamo path ASSOLUTI calcolati da qui, override-abili.
_cr_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export ANSIBLE_CONFIG="${ANSIBLE_CONFIG:-$_cr_root/ansible/ansible.cfg}"
export ANSIBLE_ROLES_PATH="${ANSIBLE_ROLES_PATH:-$_cr_root/ansible/roles}"

# ---- logging -------------------------------------------------------------
_cr_ts() { date -u +%Y-%m-%dT%H:%M:%SZ; }
log()  { printf '%s [INFO ] %s\n' "$(_cr_ts)" "$*" >&2; }
warn() { printf '%s [WARN ] %s\n' "$(_cr_ts)" "$*" >&2; }
err()  { printf '%s [ERROR] %s\n' "$(_cr_ts)" "$*" >&2; }
die()  { err "$*"; exit 1; }

# ---- guardie sulle dipendenze -------------------------------------------
# require CMD...  -> fallisce (loud) se manca una dipendenza. Mai skip silenzioso.
require() {
  local missing=0 c
  for c in "$@"; do
    if ! command -v "$c" >/dev/null 2>&1; then
      err "dipendenza mancante: $c"
      missing=1
    fi
  done
  [ "$missing" -eq 0 ] || die "installa le dipendenze mancanti e riprova"
}

# ---- attese limitate (principio 2: readiness, non sleep) -----------------
# retry ATTEMPTS DELAY -- CMD...  -> ritenta fino a successo o esaurimento.
retry() {
  local attempts="$1" delay="$2"; shift 2
  local n=1
  until "$@"; do
    if [ "$n" -ge "$attempts" ]; then
      die "comando fallito dopo ${attempts} tentativi: $*"
    fi
    warn "tentativo ${n}/${attempts} fallito, riprovo tra ${delay}s: $*"
    n=$((n + 1))
    sleep "$delay"
  done
}

# wait_tcp HOST PORT [TIMEOUT]  -> attende una porta TCP (readiness).
wait_tcp() {
  local host="$1" port="$2" timeout="${3:-60}" waited=0
  while ! (exec 3<>"/dev/tcp/${host}/${port}") 2>/dev/null; do
    [ "$waited" -lt "$timeout" ] || die "timeout: ${host}:${port} non raggiungibile in ${timeout}s"
    sleep 2; waited=$((waited + 2))
  done
  exec 3>&- 2>/dev/null || true
  log "porta pronta: ${host}:${port}"
}

# ---- assert (principio 4: dimostrare) ------------------------------------
# assert DESC -- CMD...  -> unità del "dimostralo". Fallisce il gate se CMD fallisce.
assert() {
  local desc="$1"; shift
  if "$@"; then
    log "OK   - ${desc}"
  else
    die "FAIL - ${desc}"
  fi
}

# assert_contains DESC NEEDLE -- CMD...  -> CMD deve stampare NEEDLE.
assert_contains() {
  local desc="$1" needle="$2"; shift 2
  local out
  out="$("$@" 2>&1)" || die "FAIL - ${desc} (comando uscito con errore)"
  if printf '%s' "$out" | grep -qF -- "$needle"; then
    log "OK   - ${desc}"
  else
    die "FAIL - ${desc} (atteso: '${needle}')"
  fi
}

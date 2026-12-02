#!/usr/bin/env bash
# lint.sh -- check statici del repository.
# Esegue tutti i linter DISPONIBILI e fallisce se uno di essi trova problemi.
# Un linter assente viene segnalato (WARN) ma NON finge di aver passato il check
# (principio 3: nessun errore ingoiato).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
. "$HERE/lib.sh"

rc=0
ran_any=0

# ---- shell: sintassi (bash -n) + shellcheck se presente -------------------
log "== shell =="
while IFS= read -r -d '' f; do
  if bash -n "$f"; then log "OK   - bash -n ${f#"$ROOT"/}"; else err "FAIL - bash -n ${f#"$ROOT"/}"; rc=1; fi
  ran_any=1
done < <(find "$ROOT/scripts" -type f \( -name '*.sh' -o -name 'range' \) -print0 2>/dev/null)

if command -v shellcheck >/dev/null 2>&1; then
  while IFS= read -r -d '' f; do
    if shellcheck -x "$f"; then log "OK   - shellcheck ${f#"$ROOT"/}"; else err "FAIL - shellcheck ${f#"$ROOT"/}"; rc=1; fi
  done < <(find "$ROOT/scripts" -type f \( -name '*.sh' -o -name 'range' \) -print0 2>/dev/null)
else
  warn "shellcheck non installato: controllo sintattico limitato a 'bash -n'"
fi

# ---- yaml: parsing con PyYAML ---------------------------------------------
log "== yaml =="
if python3 -c 'import yaml' 2>/dev/null; then
  while IFS= read -r -d '' f; do
    if python3 -c 'import sys,yaml; list(yaml.safe_load_all(open(sys.argv[1])))' "$f"; then
      log "OK   - yaml ${f#"$ROOT"/}"
    else
      err "FAIL - yaml ${f#"$ROOT"/}"; rc=1
    fi
    ran_any=1
  done < <(find "$ROOT/ansible" -type f \( -name '*.yml' -o -name '*.yaml' \) -print0 2>/dev/null)
else
  warn "PyYAML non disponibile: salto il parsing YAML (installa con 'pip install pyyaml')"
fi

# ---- ansible-lint se presente ---------------------------------------------
if command -v ansible-lint >/dev/null 2>&1; then
  log "== ansible-lint =="
  if ( cd "$ROOT" && ansible-lint ); then log "OK   - ansible-lint"; else err "FAIL - ansible-lint"; rc=1; fi
  ran_any=1
else
  warn "ansible-lint non installato: salto il lint semantico Ansible"
fi

# ---- terraform fmt se presente --------------------------------------------
if command -v terraform >/dev/null 2>&1; then
  log "== terraform fmt =="
  if terraform -chdir="$ROOT/terraform" fmt -check -recursive; then log "OK   - terraform fmt"; else err "FAIL - terraform fmt (esegui 'terraform fmt')"; rc=1; fi
  ran_any=1
else
  warn "terraform non installato: salto 'terraform fmt'/'validate'"
fi

if [ "$ran_any" -eq 0 ]; then
  die "nessun linter ha potuto eseguire: ambiente privo di strumenti"
fi
[ "$rc" -eq 0 ] && log "lint: tutti i check disponibili sono PASS" || err "lint: almeno un check è FALLITO"
exit "$rc"

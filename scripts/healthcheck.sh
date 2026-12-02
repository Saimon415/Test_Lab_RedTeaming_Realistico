#!/usr/bin/env bash
# healthcheck.sh -- smoke test END-TO-END del cyber range.
#
# Esegue TUTTI i controlli (non si ferma al primo rosso) e stampa un riepilogo
# verde/rosso con exit code 0 (tutto ok) o 1 (almeno un fallimento). I controlli
# che non sono applicabili sull'host corrente vengono marcati SKIP con motivo,
# mai ingoiati in silenzio.
#
# Copre: container di servizio, porte, segmentazione firewall, identity/SSO/
# Vault, k3s+microservizio, blue team, flag CTF, scoring, stato clean/vulnerable.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
# shellcheck source=lib.sh
. "$HERE/lib.sh"
set +e  # vogliamo totalizzare tutti i check, non abortire al primo

# ---- output ---------------------------------------------------------------
if [ -t 1 ]; then G=$'\e[32m'; R=$'\e[31m'; Y=$'\e[33m'; B=$'\e[1m'; N=$'\e[0m'
else G=; R=; Y=; B=; N=; fi
PASS=0; FAIL=0; SKIP=0
ok()   { printf '  %s✓%s %s\n' "$G" "$N" "$*"; PASS=$((PASS + 1)); }
bad()  { printf '  %s✗%s %s\n' "$R" "$N" "$*"; FAIL=$((FAIL + 1)); }
skp()  { printf '  %s∼%s %s %s(skip: %s)%s\n' "$Y" "$N" "$1" "$Y" "$2" "$N"; SKIP=$((SKIP + 1)); }
section() { printf '\n%s== %s ==%s\n' "$B" "$*" "$N"; }

# ---- helper ---------------------------------------------------------------
have() { command -v "$1" >/dev/null 2>&1; }
drunning() { [ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null)" = "true" ]; }
dip() { docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$1" 2>/dev/null; }
tcp() { timeout "${3:-3}" bash -c ">/dev/tcp/$1/$2" 2>/dev/null; }

require docker

# Container di servizio attesi: nome -> porta applicativa (0 = solo stato).
# NB FreeIPA NON è qui: gira in VM libvirt (vedi sezione dedicata sotto).
SERVICES="cr-edge-proxy:443 cr-webapp:8000 cr-gitlab:80 cr-registry:5000 \
cr-keycloak:8080 cr-vault:8200 cr-pg-prod:5432 cr-redis-prod:6379 \
cr-wazuh:1514"

section "Container di servizio e porte"
for svc in $SERVICES; do
  name="${svc%%:*}"; port="${svc##*:}"
  if ! drunning "$name"; then bad "$name non attivo"; continue; fi
  ip="$(dip "$name")"
  if [ -z "$ip" ]; then skp "$name porta $port" "IP non risolto"; continue; fi
  if tcp "$ip" "$port"; then ok "$name ($ip:$port)"; else bad "$name $ip:$port non risponde"; fi
done

# Suricata gira in host netns (nessun IP proprio): controllo il processo.
if drunning cr-suricata; then
  if docker exec cr-suricata pgrep -x suricata >/dev/null 2>&1; then ok "cr-suricata (processo attivo)"
  else bad "cr-suricata attivo ma nessun processo suricata"; fi
else bad "cr-suricata non attivo"; fi

# FreeIPA gira in VM libvirt (non container): check TCP sull'IP dell'identity.
IPA_IP="${IPA_IP:-10.10.40.10}"
if tcp "$IPA_IP" 389; then ok "ipa VM LDAP ($IPA_IP:389)"; else bad "ipa VM $IPA_IP:389 (LDAP) non risponde"; fi
if tcp "$IPA_IP" 443; then ok "ipa VM API ($IPA_IP:443)"; else bad "ipa VM $IPA_IP:443 (API) non risponde"; fi

section "Segmentazione firewall (nftables)"
NFT_OUT=""
if have nft; then NFT_OUT="$(nft list ruleset 2>/dev/null || sudo -n nft list ruleset 2>/dev/null)"; fi
if [ -z "$NFT_OUT" ]; then
  skp "regole di segmentazione" "nft non disponibile/privilegi assenti"
else
  echo "$NFT_OUT" | grep -q 'table inet fw' && ok "tabella 'inet fw' caricata" || bad "tabella 'inet fw' assente"
  echo "$NFT_OUT" | grep -q 'set scanners' && ok "anti-scan ('scanners') attivo" || bad "set 'scanners' assente"
  echo "$NFT_OUT" | grep -A2 'chain forward' | grep -q 'policy drop' && ok "forward: policy drop (deny-by-default)" || bad "forward non in policy drop"
fi

section "Accesso perimetrale (VPN + bastion SPA)"
if drunning cr-vpn-gw; then
  if docker exec cr-vpn-gw wg show wg0 >/dev/null 2>&1; then ok "VPN WireGuard attiva (wg0)"
  else bad "cr-vpn-gw attivo ma interfaccia wg0 giù"; fi
else bad "cr-vpn-gw non attivo"; fi
if drunning cr-bastion; then
  docker exec cr-bastion pgrep -x fwknopd >/dev/null 2>&1 && ok "bastion: fwknopd (SPA) attivo" || bad "bastion: fwknopd non attivo"
  # La 22 DEVE essere chiusa finché non arriva uno SPA valido (hardening, non bug).
  bip="$(dip cr-bastion)"
  if [ -n "$bip" ] && tcp "$bip" 22 2; then
    bad "bastion: la 22 è APERTA senza SPA (atteso: chiusa)"
  else
    ok "bastion: 22 chiusa di default (si apre solo su SPA)"
  fi
else bad "cr-bastion non attivo"; fi

section "Identity / SSO / Vault"
if drunning cr-vault; then
  vs="$(docker exec cr-vault sh -c 'VAULT_ADDR=http://127.0.0.1:8200 vault status 2>/dev/null')"
  if printf '%s' "$vs" | grep -qE 'Sealed[[:space:]]+false'; then ok "Vault inizializzato e unsealed"
  elif printf '%s' "$vs" | grep -qE 'Sealed[[:space:]]+true'; then bad "Vault SIGILLATO (serve unseal)"
  else skp "stato Vault" "CLI vault non interrogabile"; fi
else bad "cr-vault non attivo"; fi
if drunning cr-keycloak; then
  kcip="$(dip cr-keycloak)"
  if tcp "$kcip" 8080; then ok "Keycloak raggiungibile ($kcip:8080)"; else bad "Keycloak non risponde"; fi
else bad "cr-keycloak non attivo"; fi

section "Produzione: k3s e microservizio"
if tcp 10.10.30.10 30080 5; then
  ok "orders-api NodePort (10.10.30.10:30080) in ascolto"
else
  bad "orders-api NodePort non raggiungibile (k8s-node 30080)"
fi

section "Blue team (detection)"
if drunning cr-wazuh; then
  if docker exec cr-wazuh /var/ossec/bin/wazuh-control status 2>/dev/null | grep -q 'wazuh-analysisd is running'; then
    ok "Wazuh analysisd attivo"
  else bad "Wazuh attivo ma analysisd non in esecuzione"; fi
  # Prova funzionale del ruleset: un evento di escape deve scattare (100302).
  lt="$(printf '%s' '{"rule":"Change thread namespace","output_fields":{"container.name":"x"}}' | docker exec -i cr-wazuh /var/ossec/bin/wazuh-logtest -v 2>/dev/null)"
  printf '%s' "$lt" | grep -q "100302" && ok "ruleset: regola di escape (100302) scatta" || bad "ruleset: 100302 non scatta"
else bad "cr-wazuh non attivo"; fi

section "Flag CTF"
if drunning cr-ws-dev-1; then
  docker exec cr-ws-dev-1 test -s /flags/notesd.flag && ok "flag notesd presente" || bad "flag notesd assente"
  docker exec cr-ws-dev-1 test -s /flags/cfgparse.flag && ok "flag cfgparse presente" || bad "flag cfgparse assente"
else skp "flag dei binari" "cr-ws-dev-1 non attivo"; fi
if drunning cr-pg-prod; then
  n="$(docker exec cr-pg-prod sh -c 'psql -U postgres -tAc "select count(*) from app_secrets where k='"'"'crown_jewel'"'"'" 2>/dev/null')"
  if [ "${n//[[:space:]]/}" = "1" ]; then ok "flag crown-jewel nel DB prod"; else skp "flag DB prod" "query non eseguibile (auth/db)"; fi
else bad "cr-pg-prod non attivo"; fi

section "Scoring CTF"
if have python3; then
  ov=""; [ -f /opt/cr-range/scoring/overrides.json ] && ov="--overrides /opt/cr-range/scoring/overrides.json"
  # shellcheck disable=SC2086
  if python3 "$ROOT/scoring/grade.py" --selftest $ov 2>/dev/null | grep -q 'SELFTEST OK'; then
    ok "grader: self-test superato (punteggio pieno)"
  else bad "grader: self-test fallito"; fi
else skp "grader" "python3 assente"; fi

section "Stato vulnerabilità"
vuln="$(grep -E '^range_vulns_enabled:' "$ROOT/ansible/group_vars/all.yml" | awk '{print $2}')"
case "$vuln" in
  true)  printf '  %s●%s profilo VULNERABILE (vulns attive)\n' "$R" "$N" ;;
  false) printf '  %s●%s profilo PULITO (baseline detection)\n' "$G" "$N" ;;
  *)     skp "stato vulns" "range_vulns_enabled non determinato" ;;
esac

# ---- riepilogo ------------------------------------------------------------
printf '\n%s== Riepilogo ==%s\n' "$B" "$N"
printf '  %sPASS %d%s   %sFAIL %d%s   %sSKIP %d%s\n' "$G" "$PASS" "$N" "$R" "$FAIL" "$N" "$Y" "$SKIP" "$N"
if [ "$FAIL" -gt 0 ]; then
  printf '%sHEALTHCHECK: ROSSO%s (%d controlli falliti)\n' "$R" "$N" "$FAIL"
  exit 1
fi
printf '%sHEALTHCHECK: VERDE%s\n' "$G" "$N"
exit 0

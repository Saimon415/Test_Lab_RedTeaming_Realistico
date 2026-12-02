# Check finale del range — esito onesto

Data: 2026-12-02. Scopo: verificare che l'infra funzioni nel suo complesso, che
il lab sia solvibile end-to-end e che la detection sia **solo osservazione, mai
prevenzione inline** (nessun WAF che renda insolvibile). Più la verifica
dell'anti-scan edge (le porte devono restare trovabili).

## Metodo e limiti (cosa è stato ESEGUITO vs validato solo STATICAMENTE)

L'ambiente di build **non** può avviare lo stack completo:

| Risorsa | Stato qui |
|---|---|
| daemon Docker | **assente** (nessun `/var/run/docker.sock`) |
| terraform | **non installato** |
| libvirt/`virsh` | **non installato** |
| collection Ansible (`community.docker`, …) | **bloccate** dal proxy (nessun egress Galaxy) |
| suricata / falco / wazuh | **non installati** |

Quindi **non** ho potuto fare `terraform apply`, `ansible-playbook site.yml`, né
`range healthcheck` reale. Non dichiaro "funziona" ciò che non ho eseguito.

**Eseguito e provato davvero (qui):**
- `make test` → PoC exploit **notesd** e **cfgparse**: entrambi leggono la flag
  con tutte le mitigazioni attive (PIE/ASLR/NX/canary/Full RELRO). 8/8 ripetuto.
  → lo step di binary-exploitation della KC-C è **dimostrato solvibile**.
- Grader scoring `--selftest`: 160/160, dedup e flag errate gestite. → scoring
  **dimostrato**.
- Report di debrief: aggregazione/filtri per team e finestra temporale provati.
- Lint completo: `ansible-lint` **PASS profilo production** (0/0, 143 file),
  `bash -n` su tutti gli script, `py_compile`, XML regole Wazuh ben formato,
  regole Suricata e Falco valide strutturalmente.
- **Ispezione di configurazione** (autorevole per la domanda "esiste un blocco
  inline?", che è una proprietà statica del codice/config).

**Validato solo staticamente (da confermare sull'host reale):** avvio di
container/VM, `range healthcheck`, `wazuh-logtest`/`suricata -T`/`falco
--validate` sui motori reali, ingest reale del blue team, percorribilità live
delle 3 kill chain, scatto reale degli alert, reazione OPSEC live.

## 1) Nessun controllo inline di blocco (la paura del WAF) — CONFERMATO

Verificato leggendo config/codice:

- **Suricata = IDS passivo**: nessuna regola `drop/reject`, solo `alert`; nessun
  `nfqueue`/IPS/copy-mode. Sniffa il bridge (`-i`), **fuori dal percorso** dei
  pacchetti → non può bloccare.
- **Wazuh = solo detection**: nessun blocco `<active-response>`/`<command>`/
  `firewall-drop` in `ossec.conf` → genera alert, non banna nulla.
- **Falco = solo telemetria**: output `json`/`file`/`stdout`, nessun
  `program_output`/`http_output`/talon → alert, non uccide processi.
- **nginx edge = reverse proxy puro**: nessun ModSecurity/WAF/`deny`. Gli header
  (incl. `X-Frame-Options: DENY`) sono header di **risposta** (anti-clickjacking
  lato browser), **non** filtrano i payload: SSTI/LFI/SSRF/pickle/IDOR avvengono
  lato server e passano. C'è un **rate-limit** generoso (20 r/s, burst 40),
  payload-agnostico: non è un WAF e non blocca lo sfruttamento.
- **Filtri della webapp = bypassabili per design** (`security_filters.py`): sono
  *parte della vuln* (es. `....//` per l'LFI, unpickler ristretto ma bypassabile),
  non una protezione.

➡️ **Le catene restano solvibili end-to-end con la detection attiva. La
detection costa solo OPSEC (alert + punteggio), mai la risoluzione.**

## 2) Anti-scan edge: porte trovabili ma "non gratis" — CONFERMATO

`fw_router` (nftables, `table inet fw`):
- Porte esposte: `fw_edge_open_tcp: [443]`. La `accept` delle nuove connessioni
  a 443 viene **prima** della regola di ban → l'ingresso legittimo passa sempre
  (da chi ha una rotta verso l'edge).
- Ban: solo per `>10 SYN/min` verso porte **chiuse** (`add @scanners … over
  10/minute`), **timeout 1h** → un `nmap` naive e veloce finisce bannato e vede
  quasi tutto "filtered"; un probe mirato/lento di 443 lo trova **OPEN**.
- Il ban è **a tempo** (mai permanente) → nessun lockout definitivo.

➡️ Un nmap naive vede pochissimo, ma il servizio **esiste ed è raggiungibile**
da chi procede con cura. Difficile e rumoroso, non impossibile.

## 3) Bug/gap trovati — TUTTI CORRETTI (validati staticamente, da provare su host)

- **(a) Raggiungibilità dall'attaccante separato — RISOLTO.** `edge_proxy` ora
  **pubblica** 80/443 sull'host (`edge_publish`, bind LAN configurabile) e
  `fw_router` ha un allow esplicito `→ edge DMZ` sulle porte web nella forward
  chain. ⚠️ Da verificare sull'host l'interazione con le regole nft di Docker
  (DNAT/userland-proxy): non eseguibile qui.
- **(b) Ban collaterale sull'ingresso — RISOLTO.** L'`accept` di 80/443 è stato
  spostato **sopra** `ip saddr @scanners drop`: l'ingresso web non è mai vittima
  dello scan-ban. `fw_scan_block_timeout` ridotto a **15m** (tunable).
- **(c) bastion / vpn-gw / fwknop (SPA) — IMPLEMENTATI.** Nuovi ruoli:
  - `dmz_vpn` (WireGuard): ingresso dell'attaccante nella rete, UDP pubblicato.
  - `dmz_bastion` (immagine `services/bastion/`): sshd + **fwknopd**; la 22 è
    chiusa di default e si apre solo su SPA valido. Chiavi SPA generate a deploy
    (mai nel repo); rc client in `/opt/cr-range/bastion/fwknoprc`.
  Verify e healthcheck aggiornati. ⚠️ La prova end-to-end dello SPA (knock → 22
  aperta) e l'effetto del NAT Docker sulla sorgente vanno provati sull'host.

## 4) Ulteriore gap trovato nel check approfondito — CORRETTO

- **`prod_orders_image` senza self-check** (violava il principio 4). Aggiunto
  `verify.yml` (immagine costruita + tar esportato non vuoto), gate nel ruolo e
  nel verify globale.

## Audit trasversali (check approfondito)

- **Segreti**: nessuna credenziale reale hardcoded. Tutte sono variabili Ansible
  con default *lab* sovrascrivibili; le chiavi SPA del bastion sono generate a
  deploy fuori dal repo; `.gitignore` esclude `*.key`, `*.pem`, `secrets/`,
  `*.tfvars`, immagini VM. L'email dell'utente non compare nel repo.
- **Coerenza verify/healthcheck**: 21 self-check nel verify globale, uno per
  ogni ruolo con `verify.yml`; i 14 nomi container dell'healthcheck combaciano
  con i default dei ruoli.
- **4 principi**: strict mode negli script, `any_errors_fatal` in ansible.cfg,
  ogni ruolo idempotente con gate verify, restart_policy sui container.

## Da eseguire sull'host reale per chiudere il cerchio

1. `./setup.sh` → `range up` → `range healthcheck` (deve finire VERDE).
2. Walkthrough delle 3 kill chain verificando che ogni passo rumoroso produca
   l'alert atteso (Suricata SID `31000xx`, Wazuh/Falco id `1003xx`/`1001xx`) e
   che lo scoring registri le flag.
3. Applicare e testare i fix (a)/(b); decidere su (c).

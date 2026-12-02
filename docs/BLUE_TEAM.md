# Blue team / telemetria (Fase E)

Pipeline di detection del range. Tre sensori convergono su un unico SIEM
(Wazuh Manager), con una baseline falsi positivi come gate di qualità.

```
  Falco (VM k8s-node) ──JSON──> wazuh-agent ──1514 secure──┐
  Suricata (bridge DMZ) ──EVE JSON (bind-mount)────────────┤
  Vault/k3s audit ──JSON (dir telemetria condivisa)────────┼─> Wazuh Manager
  webapp security log ──JSON/txt──────────────────────────-┘     (regole range)
```

## Componenti

| Ruolo          | Dove            | Funzione                                   |
|----------------|-----------------|--------------------------------------------|
| `sec_wazuh`    | host (Docker)   | SIEM/HIDS: decoder+regole, ingest, logtest |
| `sec_suricata` | host (netns)    | NIDS AF_PACKET sul bridge della DMZ        |
| `sec_falco`    | VM k8s-node     | runtime/eBPF + wazuh-agent (trasporto JSON)|
| `sec_baseline` | host (verifica) | matrice veri/falsi positivi                |

## Profilo RAM

Profilo ridotto (server singolo): gira **solo il Wazuh Manager** (motore di
detection). Indexer + Dashboard (OpenSearch, ~5 GB) sono **opt-in**
(`wazuh_stack_full: true` in `group_vars/all.yml`). Suricata ~0.5-1 GB, Falco
sulla VM ~0.2 GB.

## Regole e mappatura kill chain (→ MITRE ATT&CK)

Id locali Wazuh `>= 100000` (`roles/sec_wazuh/files/local_rules.xml`), SID
Suricata `>= 3100000` (`roles/sec_suricata/files/local.rules`).

- **KC-A — Web → DB prod**: Suricata SSTI/LFI/SSRF/pickle/IDOR (3100001-05) →
  Wazuh 100100/100101; bypass filtro webapp 100110; flag/DB letto 100120
  (T1190, T1213).
- **KC-B — SSO/OIDC → Vault/Root CA**: abuso client Keycloak 100200; escalation
  policy Vault 100210; operazione sulla Root CA 100220 (T1550, T1098, T1552).
- **KC-C — Pipeline → RBAC → escape**: shell in container 100300; container
  privilegiato 100301; escape/sensitive-mount/setns 100302; abuso RBAC
  ci-deployer 100310; lettura Secret `prod-crown` 100311 (T1611, T1098, T1552).

Livelli: 12 = gioiello della corona toccato, 10 = exploit riuscito, 7-8 =
sospetto, 0 = baseline/benigno.

## Baseline falsi positivi

`sec_baseline` passa a `wazuh-logtest` un corpus deterministico
(`roles/sec_baseline/defaults/main.yml`):

- **veri positivi** (uno per kill chain): devono far scattare la regola attesa;
- **benigni** (health-check, login OIDC riuscito, lettura flag dallo scoring,
  shell in container ops): non devono far scattare **alcuna** regola `attack`.

La soppressione dei benigni usa l'idioma Wazuh corretto: regole figlie `if_sid`
a livello 0 (es. 100002 figlia di 100300), non la disabilitazione della regola
padre. Il `toggle range_vulns_enabled` non influisce sulla baseline: valuta solo
la logica delle regole. Eseguita a ogni `range verify`.

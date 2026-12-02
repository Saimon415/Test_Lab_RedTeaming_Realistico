# Cyber Range Linux — IaC

Ambiente di addestramento Red/Blue Team, 100% Linux, orchestrato con
**Terraform + Ansible** su un mix **Docker + VM libvirt**. Implementa il design
del documento di progetto (architettura, kill chain, detection, scoring OPSEC a
doppio asse, snapshot/reset, report di debrief).

> ⚠️ Eseguire su un host **dedicato e isolato**, senza egress verso Internet o
> reti di produzione: i container escape e gli abusi di capability sono reali.

## Principi (non negoziabili)

Vedi [`docs/PRINCIPLES.md`](docs/PRINCIPLES.md). In breve:

1. Setup **idempotenti e auto-verificanti**.
2. Progettati per il **restart**, non solo per il primo avvio.
3. **Nessun errore ingoiato**.
4. Ogni componente ha un **check automatico** che dimostra l'obiettivo prima di
   dichiararlo "fatto" (`verify.yml` / smoke test come gate).

## Setup rapido (da host pulito)

```bash
./setup.sh        # o: ./scripts/bootstrap.sh
```

`setup.sh` è l'entrypoint one-shot: controlla prerequisiti e versioni, installa
le collection Ansible, genera la chiave SSH delle VM, crea `terraform.tfvars`,
esegue `range up` (Terraform + Ansible + verify) e termina con l'health check
end-to-end. È idempotente e restart-safe: rieseguirlo su un range già attivo
riconverge senza rompere nulla.

## Uso

| Comando | Cosa fa |
| --- | --- |
| `make up` / `./scripts/range up` | Provisioning (terraform + ansible) **poi** verify |
| `./scripts/range verify` | Esegue tutti i self-check dei componenti (gate) |
| `./scripts/range reset --to clean-vuln-v1` | Ripristino allo stato noto + verify |
| `./scripts/range report --team red-02 --window S/E` | Report di fine esercizio |
| `make lint` | Check statici (terraform/ansible/shell/yaml) |

## Requisiti host

- **Linux** dedicato e isolato (nessun egress verso Internet/produzione).
- **Docker Engine reale** ≥ 20.10 (rootful) — **non Podman**, vedi sotto.
  **Terraform** ≥ 1.6, **Ansible** ≥ 2.15, **libvirt/KVM** (`virsh`),
  `nftables`, `python3` ≥ 3.9, `git`.
- **~32 GB RAM** consigliati. Profilo ridotto ~18–20 GB; sotto i 30 GB
  `bootstrap.sh` avvisa, sotto i 16 GB si ferma.
- Virtualizzazione annidata abilitata (le VM `ci-runner`/`k8s-node` eseguono
  container/k3s al loro interno).

Sono VM libvirt `ci-runner` e `k8s-node` (kernel reale per escape/eBPF) e `ipa`
(FreeIPA con systemd nativo: in container dirsrv/gssproxy avevano attriti che
bloccavano il self-enroll); il resto gira in container Docker.

### Motore container (Docker vs Podman)

Il lab è costruito e verificato su **Docker Engine reale (rootful)**. Su alcune
distro (es. **ParrotOS**) `docker` è in realtà **Podman** (`podman-docker`):
`bootstrap.sh` e il preflight lo **rilevano** e si fermano con un messaggio
chiaro invece di fallire a metà. Podman non è supportato di default perché
cambia aspetti rilevanti per la fedeltà del lab:

- **Rete netavark/CNI**: i bridge non seguono lo schema `br-<id>` su cui si basa
  la risoluzione dell'interfaccia di **Suricata**, e le regole nftables di
  Podman possono confliggere con l'anti-scan (`table inet fw`).
- **Rootless**: i servizi su porte privilegiate (<1024: LDAP 389, DNS 53,
  syslog 514, …) non partono.
- **Modello di privilegi e superficie di container-escape** differenti.

Se vuoi provarci comunque, è necessario **Podman rootful** con socket API:

```bash
sudo systemctl enable --now podman.socket
RANGE_ALLOW_PODMAN=1 ./setup.sh     # o range_allow_podman=true per 'range up'
```

In questa modalità `bootstrap.sh` imposta `DOCKER_HOST` sul socket Podman e
controlla la versione di Podman (≥ 4.0). Resta **non supportata**: gli scenari
di escape della kill chain C e l'anti-scan possono comportarsi diversamente.
L'escape documentato della chain C avviene comunque dentro **k3s/containerd**
sulla VM `k8s-node`, quindi non dipende dal motore container dell'host.

### Scenario ParrotOS (host del lab + attaccante separato)

Topologia tipica: **host del lab = portatile ParrotOS (Debian-based) con 32 GB**
che fa girare il range; **attaccante = PC separato (anche 16 GB)** sulla stessa
LAN o collegato via `vpn-gw` nella DMZ. Due vie d'ingresso, entrambe dal
**perimetro DMZ** e pubblicate sull'IP LAN dell'host:

- **Web**: `edge-proxy` (TLS, `10.10.10.10:443`) → la webapp. È l'ingresso della
  kill chain A. Pubblicato sull'host (`edge_publish`).
- **VPN**: `vpn-gw` (WireGuard, UDP `51820`): l'attaccante entra nella rete del
  lab e pivota secondo la matrice del firewall. Le config peer sono generate in
  `/opt/cr-range/vpn/`.
- **Management**: `bastion` con **SSH dietro Single Packet Authorization**
  (fwknop). La 22 è chiusa; si apre solo dopo un knock SPA valido:
  `fwknop -n range-bastion` (rc client in `/opt/cr-range/bastion/fwknoprc`),
  poi `ssh ranger@<host>`. Imposta `bastion_authorized_key` con la tua pubblica.

I segmenti interni restano isolati. L'anti-scan rende l'enumerazione rumorosa ma
**non** chiude l'ingresso web (443 è accettata prima del ban, che è a tempo).

ParrotOS porta **Podman** con l'alias `podman-docker`. Il lab vuole **Docker
Engine reale**: ecco come installarlo **accanto a Podman** senza rompere i lab
Podman esistenti (storage separati: `/var/lib/docker` vs `/var/lib/containers`).

```bash
# 1) (opzionale) togli SOLO l'alias podman->docker: non tocca podman nè i suoi container
sudo apt remove -y podman-docker

# 2) repo ufficiale Docker per Debian
sudo apt update && sudo apt install -y ca-certificates curl gnupg
sudo install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/debian/gpg | sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg
sudo chmod a+r /etc/apt/keyrings/docker.gpg

# 3) codename Debian di base — Parrot 6 = bookworm, Parrot 5 = bullseye
cat /etc/os-release; cat /etc/debian_version   # 12.x=bookworm, 11.x=bullseye
CODENAME=bookworm                              # usa 'bullseye' se Parrot 5
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/debian $CODENAME stable" | sudo tee /etc/apt/sources.list.d/docker.list

# 4) Docker Engine + plugin compose
sudo apt update && sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo systemctl enable --now docker
sudo usermod -aG docker "$USER"                # poi ri-logga

# 5) verifica: Docker funziona e Podman è intatto
docker run --rm hello-world
podman ps -a                                   # i container Podman sono ancora lì
```

**Regola d'oro**: non tenere Docker e Podman attivi sulle stesse porte
contemporaneamente. Se Podman ha container/socket sulle porte usate dal range,
fermali prima (`podman stop -a`, `systemctl --user stop podman.socket`).

Prerequisiti ParrotOS per il resto dello stack:

```bash
sudo apt install -y libvirt-daemon-system libvirt-clients qemu-kvm \
                    ansible nftables git
sudo systemctl enable --now libvirtd
sudo usermod -aG libvirt "$USER"
# Terraform dal repo HashiCorp (non è nei repo Parrot di default):
#   https://developer.hashicorp.com/terraform/install#linux  (Debian/Ubuntu)
```

Avvio (da host pulito):

```bash
./setup.sh      # prereq+versioni -> collection -> chiavi/tfvars -> range up -> range healthcheck
```

`setup.sh` termina sull'**health check end-to-end**: verde = l'infra è su e
coerente.

## Stato della build (a fasi)

- [x] **Fase A** — scaffold, reti Terraform, base Ansible, CLI `range` + verify
- [x] **Fase B** — Identity (FreeIPA, Keycloak, Vault)
- [x] **Fase C** — Corporate/Dev (GitLab/CI, web app multi-componente, binari binexpl)
- [x] **Fase D** — Production (k3s, microservizi, DB)
- [x] **Fase E** — Blue team (Wazuh, Falco, Suricata + baseline falsi positivi)
- [x] **Fase F** — Edge hardening, scoring/flag, snapshot/reset, report + healthcheck

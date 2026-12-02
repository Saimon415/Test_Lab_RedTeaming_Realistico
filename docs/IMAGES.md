# Immagini base delle VM (pre-baked)

Le due VM libvirt (`ci-runner`, `k8s-node`) vivono su reti **interne senza
egress**: non possono scaricare pacchetti al boot. Le immagini base vanno quindi
preparate (pre-baked) con tutto il software già installato. Cloud-init si limita
a configurare rete, hostname e chiave SSH (vedi `terraform/templates/`).

Si consiglia di costruirle con Packer o `virt-customize` partendo da
`debian-12-genericcloud-amd64.qcow2`.

## Comune a tutte le VM

- `qemu-guest-agent` (snapshot consistenti via fsfreeze + fact Ansible)
- `python3` (controllo di Ansible)
- utente `ansible` con sudo NOPASSWD (lo crea cloud-init, ma python3 deve esserci)

## ci-runner

- **Docker Engine** (`docker`, servizio abilitato)
- **gitlab-runner** (binario + servizio)
- Nested virtualization / cgroup v2 attivi per i job in container

## k8s-node

- **k3s** (installer pre-scaricato o binario già presente) + containerd
- `kubectl`, `crictl`
- Moduli kernel per overlay/netfilter già caricabili
- **Falco** (>= 0.38, driver **modern eBPF**; servizio `falco-modern-bpf`) —
  runtime security con kernel reale. Il ruolo `sec_falco` lo CONFIGURA (regole
  del range + output JSON), non lo installa.
- **wazuh-agent** (binario in `/var/ossec`, non registrato) — inoltra gli alert
  Falco (JSON) al manager. Il ruolo lo configura e lo registra al primo `up`.
- Header del kernel / BTF disponibili per il driver modern-eBPF di Falco.

## Verifica rapida dell'immagine

```bash
# dentro l'immagine montata o in una VM di prova:
command -v qemu-ga python3 || echo "manca un prerequisito comune"
# ci-runner:
command -v docker gitlab-runner || echo "manca un prerequisito ci-runner"
# k8s-node:
command -v k3s kubectl falco || echo "manca un prerequisito k8s-node"
test -x /var/ossec/bin/wazuh-control || echo "manca wazuh-agent su k8s-node"
```

Se un prerequisito manca, il relativo ruolo Ansible fallisce **in modo esplicito**
al primo task (principio 3), indicando cosa installare nell'immagine.

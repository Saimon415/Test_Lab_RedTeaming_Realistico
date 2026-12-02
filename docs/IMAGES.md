# Immagini base delle VM (pre-baked)

Le VM libvirt (`ci-runner`, `k8s-node`, `ipa`) vivono su reti **interne senza
egress**: non possono scaricare pacchetti al boot. Le immagini base vanno quindi
preparate (pre-baked) con tutto il software già installato. Cloud-init si limita
a configurare rete, hostname e chiave SSH (vedi `terraform/templates/`).

Base SO per ruolo: `ci-runner` e `k8s-node` partono da
`debian-12-genericcloud-amd64.qcow2`; `ipa` da `Rocky-9-GenericCloud` (freeipa-server
è affidabile solo sulla famiglia RHEL). Si costruiscono con `virt-customize`.

## Build automatica (consigliata)

Lo script `services/images/build.sh` costruisce le immagini **per ruolo**
con `virt-customize`. Da un host **con rete** (anche lo stesso del range):

```bash
sudo apt-get install -y libguestfs-tools qemu-utils curl
cd services/images
sudo ./build.sh all     # oppure: ci-runner | k8s-node | ipa
```

Output ai path attesi da Terraform (variabili `vm_image_ci_runner` /
`vm_image_k8s_node` / `vm_image_ipa`):

- `/var/lib/libvirt/images/cr-base-ci-runner.qcow2`
- `/var/lib/libvirt/images/cr-base-k8s-node.qcow2`
- `/var/lib/libvirt/images/cr-base-ipa.qcow2`

Dettagli, variabili e caveat in `services/images/README.md`. Dopo la build,
`sudo ./setup.sh` (il preflight verifica che le immagini esistano).

## Comune a tutte le VM

- `qemu-guest-agent` (snapshot consistenti via fsfreeze + fact Ansible)
- `python3` (controllo di Ansible)
- utente `ansible` con sudo NOPASSWD (lo crea cloud-init, ma python3 deve esserci)

## ipa (base Rocky 9)

- **freeipa-server** + **freeipa-server-dns** + **ipa-client** (pacchetti dnf),
  installati ma **non configurati**: nessun `ipa-server-install` a build time.
  Il ruolo `identity_freeipa` esegue l'install OFFLINE al primo `range up`
  (systemd nativo della VM → niente attriti dirsrv/gssproxy del container).
- `firewalld` **disabilitato** (la segmentazione L3 è di `fw_router`, non del guest).
- SELinux **enforcing** (FreeIPA include la propria policy).
- Dominio/realm: `range.lab` / `RANGE.LAB`, host `ipa.range.lab` a `10.10.40.10`
  (stessi valori della precedente variante container).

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
# ipa:
command -v ipa-server-install ipa kinit || echo "manca un prerequisito ipa"
```

Se un prerequisito manca, il relativo ruolo Ansible fallisce **in modo esplicito**
al primo task (principio 3), indicando cosa installare nell'immagine.

# Build delle immagini VM pre-baked

Le due VM libvirt del range vivono su reti **interne senza egress**, quindi il
software va messo nell'immagine a build time. Qui c'e' lo script che le produce
con `virt-customize` (libguestfs). Vedi anche `docs/IMAGES.md` per i requisiti
per ruolo.

## Prerequisiti dell'host di build

Serve connettivita' di rete e:

```bash
sudo apt-get install -y libguestfs-tools qemu-utils curl
```

`virt-customize` abilita la rete nell'appliance di default (`--network`), quindi
i comandi `curl`/`apt` interni funzionano se l'host di build ha accesso a
Internet. (L'host di build puo' essere lo stesso del range: serve rete solo
durante la build, non al runtime delle VM.)

## Uso

```bash
sudo ./build.sh ci-runner   # -> /var/lib/libvirt/images/cr-base-ci-runner.qcow2
sudo ./build.sh k8s-node    # -> /var/lib/libvirt/images/cr-base-k8s-node.qcow2
sudo ./build.sh all         # entrambe
```

Variabili d'ambiente utili (con default):

| Var | Default | Note |
|-----|---------|------|
| `OUT_DIR` | `/var/lib/libvirt/images` | Deve combaciare con `vm_image_*` in Terraform |
| `DISK_SIZE` | `20G` | Virtual size; cloud-init espande il rootfs al boot |
| `K3S_VERSION` | `v1.30.6+k3s1` | Coerente con il ruolo `prod_k3s` |
| `BASE_URL` | Debian 12 genericcloud | Immagine base |

Dopo la build, le immagini sono ai path attesi da Terraform: rilancia
`sudo ./setup.sh` (il preflight verifica che esistano).

## Cosa contiene ciascuna immagine

- **Comune**: `qemu-guest-agent`, `python3`, `sudo`, console seriale.
- **ci-runner**: Docker Engine (abilitato) + `gitlab-runner` (installato, non
  abilitato: lo registra Ansible).
- **k8s-node**: k3s in modalita' **air-gap** (binario + tarball immagini
  pre-caricato in `/var/lib/rancher/k3s/agent/images/`), Falco (driver
  **modern-eBPF**) e `wazuh-agent` (in `/var/ossec`, non registrato). I servizi
  sono lasciati **disabilitati**: li configurano/avviano i ruoli `prod_k3s`,
  `sec_falco`, (wazuh) al primo `range up`.

## Note oneste / caveat

- Questi script **non** sono stati eseguiti nell'ambiente di sviluppo del repo
  (niente libguestfs/KVM). Sono la ricetta verificata a lettura.
- La build **k8s-node** e' la piu' delicata: Falco modern-eBPF richiede BTF nel
  kernel guest (`/sys/kernel/btf/vmlinux`), presente nei kernel Debian 12; se il
  kernel dell'immagine non esponesse BTF, usa il driver `ebpf` legacy con gli
  header del kernel. Puo' servire un paio di iterazioni.
- Le versioni (k3s, Falco, Wazuh) seguono i repo stabili: fissale se vuoi build
  riproducibili nel tempo.

# Le VM del range (il resto gira in container Docker).
#   - ci-runner : runner GitLab privilegiato (escape dal job container)   [kernel reale]
#   - k8s-node  : nodo k3s (escape dal pod / abuso RBAC)                   [kernel reale]
#   - ipa       : FreeIPA (Kerberos/LDAP/DNS/CA). In VM e non in container
#                 perche' dirsrv/gssproxy sotto systemd-in-Docker avevano
#                 attriti (namespacing 226/NAMESPACE, socket-activation) che
#                 bloccavano il self-enroll finale; in VM systemd gira nativo.

locals {
  # Immagine base PRE-BAKED per ciascun VM: ogni ruolo ha software diverso
  # (ci-runner/k8s-node = Debian 12; ipa = Rocky 9 + freeipa-server).
  vm_images = {
    "ci-runner" = var.vm_image_ci_runner
    "k8s-node"  = var.vm_image_k8s_node
    "ipa"       = var.vm_image_ipa
  }

  # MAC deterministico per VM. Il network-config di cloud-init matcha la NIC per
  # MAC, NON per nome: il nome varia tra distro (Debian genericcloud = enp1s0,
  # Rocky 9 cloud = eth0, perche' usa net.ifnames=0) e un nome fisso lasciava la
  # VM Rocky senza IP -> ARP incomplete -> "No route to host". 52:54:00 e' l'OUI
  # QEMU/KVM; gli ultimi due byte ricordano subnet.host.
  vm_mac = {
    "ci-runner" = "52:54:00:20:11:0b"
    "k8s-node"  = "52:54:00:30:10:0c"
    "ipa"       = "52:54:00:40:10:0a"
  }
}

resource "libvirt_volume" "vm" {
  for_each = var.vms

  name   = "cr-${each.key}.qcow2"
  pool   = var.libvirt_pool
  source = local.vm_images[each.key]
  format = "qcow2"
}

resource "libvirt_cloudinit_disk" "vm" {
  for_each = var.vms

  name = "cr-${each.key}-cloudinit.iso"
  pool = var.libvirt_pool

  user_data = templatefile("${path.module}/templates/cloud-init.user-data.yaml.tftpl", {
    hostname = each.key
    fqdn     = "${each.key}.${var.domain}"
    ssh_key  = var.ssh_public_key
    # Il server IPA possiede il proprio /etc/hosts (FQDN sull'IP reale): cloud-init
    # non deve gestirlo, o rimetterebbe il FQDN su 127.0.0.1 ad ogni boot.
    manage_hosts = each.key == "ipa" ? false : true
  })

  network_config = templatefile("${path.module}/templates/cloud-init.network.yaml.tftpl", {
    mac     = local.vm_mac[each.key]
    ip      = each.value.ip
    gateway = cidrhost(local.segments[each.value.segment].cidr, 1)
    # DNS bootstrap sul fw_router; passa a FreeIPA (.40.10) in Fase B.
    dns = cidrhost(local.segments[each.value.segment].cidr, 1)
  })
}

resource "libvirt_domain" "vm" {
  for_each = var.vms

  name       = "cr-${each.key}"
  memory     = each.value.memory
  vcpu       = each.value.vcpu
  qemu_agent = true # canale guest-agent: snapshot consistenti (fsfreeze) + Ansible facts
  cloudinit  = libvirt_cloudinit_disk.vm[each.key].id

  cpu {
    mode = "host-passthrough"
  }

  disk {
    volume_id = libvirt_volume.vm[each.key].id
  }

  network_interface {
    # bridge = stesso L2 del segmento Docker; IP statico via cloud-init (no lease).
    # mac fisso: il network-config di cloud-init matcha la NIC per MAC, non per nome
    # (il nome varia tra distro: Debian=enp1s0, Rocky=eth0).
    bridge         = "cr-${each.value.segment}"
    mac            = local.vm_mac[each.key]
    wait_for_lease = false
  }

  console {
    type        = "pty"
    target_type = "serial"
    target_port = "0"
  }

  graphics {
    type        = "vnc"
    listen_type = "address"
  }

  # Il volume è creato prima del dominio; dipendenza implicita via volume_id.
  depends_on = [docker_network.seg]
}

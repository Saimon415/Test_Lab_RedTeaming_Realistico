variable "docker_host" {
  description = "Endpoint del daemon Docker."
  type        = string
  default     = "unix:///var/run/docker.sock"
}

variable "libvirt_uri" {
  description = "URI di connessione a libvirt per le VM (ci-runner, k8s-node)."
  type        = string
  default     = "qemu:///system"
}

variable "libvirt_pool" {
  description = "Storage pool libvirt per i volumi delle VM."
  type        = string
  default     = "default"
}

# Immagini PRE-BAKED per RUOLO (ogni VM ha software diverso). Vanno costruite
# con services/images/build.sh: le reti interne non hanno egress, quindi tutto il
# software (docker/gitlab-runner, k3s/falco/wazuh-agent) dev'essere gia' dentro.
# NB: il path dell'immagine base NON deve coincidere col nome del volume creato
# da libvirt nel pool (cr-<vm>.qcow2), da qui il prefisso cr-base-*.
variable "vm_image_ci_runner" {
  description = "Immagine qcow2 pre-baked per ci-runner (Docker + gitlab-runner)."
  type        = string
  default     = "/var/lib/libvirt/images/cr-base-ci-runner.qcow2"
}

variable "vm_image_k8s_node" {
  description = "Immagine qcow2 pre-baked per k8s-node (k3s air-gap + Falco + wazuh-agent)."
  type        = string
  default     = "/var/lib/libvirt/images/cr-base-k8s-node.qcow2"
}

# FreeIPA gira in VM (systemd nativo): nel container dirsvc/gssproxy avevano
# attriti di namespacing/socket-activation che bloccavano il self-enroll. La VM
# e' la via supportata da FreeIPA. Base Rocky 9 (freeipa-server affidabile solo
# su famiglia RHEL), con freeipa-server gia' pre-baked (rete identity senza egress).
variable "vm_image_ipa" {
  description = "Immagine qcow2 pre-baked per ipa (Rocky 9 + freeipa-server)."
  type        = string
  default     = "/var/lib/libvirt/images/cr-base-ipa.qcow2"
}

variable "domain" {
  description = "Dominio interno del range (FreeIPA lo gestisce in Fase B)."
  type        = string
  default     = "range.lab"
}

variable "ssh_public_key" {
  description = "Chiave SSH pubblica iniettata nelle VM via cloud-init (usata da Ansible)."
  type        = string
}

variable "vms" {
  description = "VM libvirt: solo dove serve un kernel reale (container escape / eBPF)."
  type = map(object({
    segment = string
    ip      = string
    vcpu    = number
    memory  = number # MiB
    role    = string
  }))
  default = {
    ci-runner = { segment = "corp", ip = "10.10.20.11", vcpu = 2, memory = 3072, role = "gitlab_runner" }
    k8s-node  = { segment = "prod", ip = "10.10.30.10", vcpu = 2, memory = 4096, role = "k3s_server" }
    # Identity: FreeIPA (Kerberos/LDAP/DNS/CA). 4 GiB per dirsrv + CA (dogtag/tomcat).
    # IP/hostname invariati rispetto alla variante container: nulla cambia a valle.
    ipa = { segment = "identity", ip = "10.10.40.10", vcpu = 2, memory = 4096, role = "freeipa_server" }
  }
}

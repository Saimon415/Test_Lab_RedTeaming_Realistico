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

variable "vm_base_image" {
  description = <<-EOT
    Path/URL dell'immagine cloud base (qcow2) per le VM. L'immagine deve essere
    PRE-BAKED con qemu-guest-agent e python3: le reti interne non hanno egress,
    quindi non è possibile installare pacchetti al boot.
  EOT
  type        = string
  default     = "/var/lib/libvirt/images/debian-12-genericcloud-amd64.qcow2"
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
  }
}

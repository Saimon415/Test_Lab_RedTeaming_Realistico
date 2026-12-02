output "segments" {
  description = "Segmenti di rete del range."
  value = {
    for k, v in local.segments : k => {
      subnet   = v.cidr
      bridge   = "cr-${k}"
      gateway  = cidrhost(v.cidr, 1)
      internal = v.internal
    }
  }
}

output "vms" {
  description = "VM libvirt e relativi IP statici."
  value = {
    for k, v in var.vms : k => {
      ip      = v.ip
      segment = v.segment
      role    = v.role
    }
  }
}

output "networks_created" {
  description = "ID delle reti Docker create (verifica post-apply)."
  value       = { for k, n in docker_network.seg : k => n.id }
}

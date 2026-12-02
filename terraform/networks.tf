# I 5 segmenti di rete del range.
#
# Modello di isolamento:
#   - I segmenti interni (corp/prod/identity/security) sono reti Docker
#     `internal = true`: nessun egress verso Internet (isolamento del lab).
#   - La DMZ è l'unico segmento con uscita a L3, perché ospita l'ingresso del
#     Red Team (VPN/bastion/edge-proxy). L'egress reale della DMZ è comunque
#     negato via nftables (ruolo fw_router): l'unico traffico ammesso è quello
#     dichiarato nella policy.
#   - La segmentazione L3 effettiva tra segmenti è imposta dal ruolo fw_router
#     sull'host (catena DOCKER-USER + table inet), non dal routing di default
#     di Docker. Vedi ansible/roles/fw_router.

locals {
  segments = {
    dmz      = { cidr = "10.10.10.0/24", internal = false, desc = "DMZ / edge: VPN gateway, reverse proxy, bastion" }
    corp     = { cidr = "10.10.20.0/24", internal = true, desc = "Corporate & Dev: GitLab, registry, workstation dev" }
    prod     = { cidr = "10.10.30.0/24", internal = true, desc = "Production: k3s, PostgreSQL, Redis" }
    identity = { cidr = "10.10.40.0/24", internal = true, desc = "Identity: FreeIPA, Keycloak, Vault, AWX" }
    security = { cidr = "10.10.50.0/24", internal = true, desc = "Security: Wazuh, Suricata" }
  }
}

resource "docker_network" "seg" {
  for_each = local.segments

  name     = "cr-${each.key}"
  driver   = "bridge"
  internal = each.value.internal

  ipam_config {
    subnet  = each.value.cidr
    gateway = cidrhost(each.value.cidr, 1) # .1 = fw_router, su ogni segmento
  }

  options = {
    # Nome deterministico del bridge Linux: così le VM libvirt possono
    # agganciarsi allo stesso L2 (network_interface.bridge = "cr-<seg>").
    "com.docker.network.bridge.name" = "cr-${each.key}"
  }

  labels {
    label = "range.segment"
    value = each.key
  }
}

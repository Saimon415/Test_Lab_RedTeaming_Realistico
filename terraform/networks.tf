# I 5 segmenti di rete del range.
#
# Modello di isolamento:
#   - TUTTE le reti sono `internal = false`. NB: `internal = true` su Docker non
#     significa "solo niente Internet": crea la catena DOCKER-INTERNAL che DROPpa
#     ogni pacchetto che attraversa il confine del bridge (anche inter-segmento),
#     scavalcando le regole di fw_router (un drop in una base chain vince sugli
#     accept di un'altra). Rende quindi impercorribili TUTTI i flussi inter-segmento
#     previsti dal design (edge->gitlab, corp->identity, ci->k8s, prod->vault,
#     telemetria ->security). L'isolamento NON si delega a Docker.
#   - La segmentazione L3 effettiva tra segmenti, E il divieto di egress verso
#     Internet, sono imposti dal ruolo fw_router sull'host (table inet + policy
#     drop, vedi fw_allowed_flows e fw_allow_internet_egress). Vedi
#     ansible/roles/fw_router. Docker non governa nulla a L3 tra i segmenti.

locals {
  segments = {
    # internal = false su tutti: l'isolamento (inter-segmento + no-Internet) e'
    # imposto da fw_router (nftables), non da Docker. Vedi commento in testa.
    dmz      = { cidr = "10.10.10.0/24", internal = false, desc = "DMZ / edge: VPN gateway, reverse proxy, bastion" }
    corp     = { cidr = "10.10.20.0/24", internal = false, desc = "Corporate & Dev: GitLab, registry, workstation dev" }
    prod     = { cidr = "10.10.30.0/24", internal = false, desc = "Production: k3s, PostgreSQL, Redis" }
    identity = { cidr = "10.10.40.0/24", internal = false, desc = "Identity: FreeIPA, Keycloak, Vault, AWX" }
    security = { cidr = "10.10.50.0/24", internal = false, desc = "Security: Wazuh, Suricata" }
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

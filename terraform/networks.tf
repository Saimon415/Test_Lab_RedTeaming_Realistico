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

    # Docker >= 28 aggiunge, in `table ip raw` PREROUTING, una regola anti-spoofing
    # per OGNI IP container ("ip daddr <ip> iifname != <bridge> drop") che scarta
    # ogni pacchetto inter-bridge PRIMA del conntrack e PRIMA di DOCKER-USER/fw. La
    # doc Docker è esplicita: essendo droppato in raw, NON è possibile ammetterlo da
    # DOCKER-USER. Questa regola annulla il design del lab: blocca TUTTI i flussi
    # inter-segmento instradati dall'host via fw_router (edge->corp, corp->identity,
    # prod->vault e la telemetria ->security — es. l'enrollment dell'agent Falco
    # k8s-node(prod) -> wazuh(security):1515, che andava in timeout).
    #
    # `nat-unprotected` (gateway mode introdotto in Docker 29) mantiene NAT e
    # port-publishing identici a `nat`, ma NON crea la regola raw: la rete "accetta
    # il traffico inoltrato". La protezione L3 resta così interamente a fw_router
    # (table inet fw: policy drop + soli fw_allowed_flows), ESATTAMENTE come dichiara
    # il commento in testa a questo file. Non apre nulla verso Internet (quello lo
    # nega fw_router), rimuove solo il drop di Docker che scavalcava la policy.
    "com.docker.network.bridge.gateway_mode_ipv4" = "nat-unprotected"
  }

  labels {
    label = "range.segment"
    value = each.key
  }
}

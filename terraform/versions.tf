terraform {
  required_version = ">= 1.6.0"

  required_providers {
    docker = {
      source  = "kreuzwerker/docker"
      version = "~> 3.0"
    }
    libvirt = {
      source = "dmacvicar/libvirt"
      # Restare sulla linea LEGACY 0.8.x: la 0.9.x e' una riscrittura (nuovo plugin
      # framework, schema che specchia l'XML di libvirt) INCOMPATIBILE con questo HCL
      # (blocchi disk/network_interface/cpu/console/graphics, qemu_agent, cloudinit).
      # "~> 0.8.0" == >= 0.8.0, < 0.9.0 (l'ultima legacy e' la 0.8.3).
      # NB: il vecchio "~> 0.7" valeva >= 0.7.0, < 1.0.0 e tirava per errore la 0.9.x.
      version = "~> 0.8.0"
    }
  }
}

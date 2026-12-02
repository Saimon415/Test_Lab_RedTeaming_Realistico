provider "docker" {
  host = var.docker_host
}

provider "libvirt" {
  uri = var.libvirt_uri
}

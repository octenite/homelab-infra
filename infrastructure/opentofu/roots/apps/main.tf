# The applications VM of ADR 0008: a Debian VM in the servers network that
# runs the household's applications with Docker Compose. What may reach it
# and what it may reach is enforced outside this file: by the router (E5,
# E26, E27) and by the hypervisor's own firewall file for guest 5030, which
# the hypervisor play writes. What runs on it is the configuration play's.
module "apps1" {
  source = "../../modules/pve-vm"

  node_name = "pve1"
  # 5030: VLAN 50, host 30, clear of the cluster's planned addresses (.10,
  # .11, .21, .22, .200 to .219). The hypervisor play's firewall file and the
  # tests name the same number (pve_guest_firewalls, scripts/tests/apps.sh).
  vm_id    = 5030
  hostname = "apps1"

  # Literals on purpose: `tofu validate` refuses only what it can see.
  placement    = { pool_id = "apps", vlan_id = 50 }
  ipv4_address = "10.0.50.30/24"
  ipv4_gateway = "10.0.50.1"
  dns_servers  = ["10.0.50.1"]
  dns_domain   = "home.arpa"

  image_file_id   = "local:import/${var.image_file}"
  username        = "ops"
  ssh_public_keys = var.ssh_public_keys

  # ADR 0008, decision N1: 2 vCPU, 4 GiB, 40 GiB. Memory is fixed, not a
  # limit: it comes out of the hypervisor's 16 GB whether the machine uses it
  # or not, and the 1.5 GiB headroom gate is read after the first start.
  cores      = 2
  memory_mib = 4096
  disk_gib   = 40

  protection    = true
  start_on_boot = true
}

output "vm_id" {
  description = "Guest id of the applications machine."
  value       = module.apps1.vm_id
}

# What the module refuses for the applications VM, proven without an API: the
# provider is a mock and every run is a plan. A mock does not apply the
# provider's defaults, so the asserts read only what the module writes out.
# CI runs this through scripts/tofu/lint.sh. The staging root's tests cover
# the staging pair; these cover the apps pair and the crossings between them.
mock_provider "proxmox" {}

variables {
  # The root's own variables.
  image_file   = "debian-13-genericcloud-amd64-20261111-2659.qcow2"
  image_sha512 = "not-read-by-a-test"
  # The module's variables, for the runs that load it directly.
  node_name       = "pve1"
  vm_id           = 9998
  hostname        = "placement-test"
  placement       = { pool_id = "apps", vlan_id = 50 }
  ipv4_address    = "10.0.50.30/24"
  ipv4_gateway    = "10.0.50.1"
  dns_servers     = ["10.0.50.1"]
  dns_domain      = "home.arpa"
  image_file_id   = "local:import/debian-13-genericcloud-amd64-20261111-2659.qcow2"
  username        = "ops"
  ssh_public_keys = ["ssh-ed25519 AAAA placement-test-1", "ssh-ed25519 AAAA placement-test-2"]
  cores           = 1
  memory_mib      = 512
  disk_gib        = 4
  protection      = true
  start_on_boot   = false
}

# The root as committed: whatever main.tf passes, the plan must end on VLAN 50
# in pool apps.
run "root_as_committed" {
  command = plan

  assert {
    condition     = module.apps1.network.bridge == "vmbr0" && module.apps1.network.vlan_id == 50
    error_message = "apps1 must be planned on vmbr0 with VLAN tag 50."
  }

  assert {
    condition     = module.apps1.pool_id == "apps"
    error_message = "apps1 must be planned in pool apps."
  }
}

run "tag_50_in_pool_apps_is_planned" {
  command = plan

  module {
    source = "../../modules/pve-vm"
  }

  assert {
    condition     = length(proxmox_virtual_environment_vm.this.network_device) == 1
    error_message = "Exactly one network device."
  }

  assert {
    condition     = proxmox_virtual_environment_vm.this.network_device[0].vlan_id == 50 && proxmox_virtual_environment_vm.this.network_device[0].bridge == "vmbr0"
    error_message = "The device must be on vmbr0 with tag 50."
  }

  assert {
    condition     = proxmox_virtual_environment_vm.this.network_device[0].firewall
    error_message = "The device must carry the firewall flag."
  }

  assert {
    condition     = proxmox_virtual_environment_vm.this.started == false
    error_message = "The machine is created stopped."
  }
}

# The two allowed pairs must not cross: pool apps with the staging VLAN, pool
# staging with the servers VLAN.
run "pool_apps_with_tag_40_is_refused" {
  command = plan

  module {
    source = "../../modules/pve-vm"
  }

  variables {
    placement = { pool_id = "apps", vlan_id = 40 }
  }

  expect_failures = [var.placement]
}

run "pool_staging_with_tag_50_is_refused" {
  command = plan

  module {
    source = "../../modules/pve-vm"
  }

  variables {
    placement = { pool_id = "staging", vlan_id = 50 }
  }

  expect_failures = [var.placement]
}

run "pool_talos_with_tag_50_is_refused" {
  command = plan

  module {
    source = "../../modules/pve-vm"
  }

  variables {
    placement = { pool_id = "talos", vlan_id = 50 }
  }

  expect_failures = [var.placement]
}

run "pool_apps_without_tag_is_refused" {
  command = plan

  module {
    source = "../../modules/pve-vm"
  }

  variables {
    placement = { pool_id = "apps", vlan_id = null }
  }

  expect_failures = [var.placement]
}

run "pool_apps_with_tag_10_is_refused" {
  command = plan

  module {
    source = "../../modules/pve-vm"
  }

  variables {
    placement = { pool_id = "apps", vlan_id = 10 }
  }

  expect_failures = [var.placement]
}

# An allowed pool with an address of the other allowed network: each passes
# its own validation, the resource's precondition refuses the pair.
run "apps_with_a_staging_address_is_refused" {
  command = plan

  module {
    source = "../../modules/pve-vm"
  }

  variables {
    ipv4_address = "10.0.40.30/24"
    ipv4_gateway = "10.0.40.1"
    dns_servers  = ["10.0.40.1"]
  }

  expect_failures = [proxmox_virtual_environment_vm.this]
}

run "apps_with_the_staging_gateway_is_refused" {
  command = plan

  module {
    source = "../../modules/pve-vm"
  }

  variables {
    ipv4_gateway = "10.0.40.1"
  }

  expect_failures = [proxmox_virtual_environment_vm.this]
}

run "apps_with_another_resolver_is_refused" {
  command = plan

  module {
    source = "../../modules/pve-vm"
  }

  variables {
    dns_servers = ["1.1.1.1"]
  }

  expect_failures = [proxmox_virtual_environment_vm.this]
}

run "address_in_the_management_network_is_refused" {
  command = plan

  module {
    source = "../../modules/pve-vm"
  }

  variables {
    ipv4_address = "10.0.10.30/24"
  }

  expect_failures = [var.ipv4_address]
}

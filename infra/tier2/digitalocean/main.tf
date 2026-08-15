resource "digitalocean_ssh_key" "main" {
  name       = var.project_name
  public_key = file(pathexpand(var.ssh_public_key_path))
}

resource "digitalocean_droplet" "main" {
  name       = var.project_name
  image      = var.droplet_image
  region     = var.region
  size       = var.droplet_size
  ssh_keys   = [digitalocean_ssh_key.main.fingerprint]
  monitoring = true
  backups    = var.enable_backups
  tags       = var.tags

  # apt's index is stale on first boot; the Ansible playbook (next step) needs it fresh.
  user_data = "#!/bin/bash\napt-get update\n"
}

resource "digitalocean_firewall" "main" {
  name        = "${var.project_name}-only-22-80-443"
  droplet_ids = [digitalocean_droplet.main.id]

  inbound_rule {
    protocol         = "tcp"
    port_range       = "22"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  inbound_rule {
    protocol         = "tcp"
    port_range       = "80"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  inbound_rule {
    protocol         = "tcp"
    port_range       = "443"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  inbound_rule {
    protocol         = "icmp"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "tcp"
    port_range            = "1-65535"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "udp"
    port_range            = "1-65535"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "icmp"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
}

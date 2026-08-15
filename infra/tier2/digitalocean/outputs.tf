output "droplet_ip" {
  value = digitalocean_droplet.main.ipv4_address
}

output "droplet_id" {
  value = digitalocean_droplet.main.id
}

terraform {
  required_version = ">= 1.2"

  required_providers {
    digitalocean = {
      source  = "digitalocean/digitalocean"
      version = "~> 2.98"
    }
  }
}

# Set DIGITALOCEAN_TOKEN or DIGITALOCEAN_ACCESS_TOKEN in your env.
provider "digitalocean" {}

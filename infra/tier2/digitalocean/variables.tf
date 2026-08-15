variable "project_name" {
  type    = string
  default = "guarded-agentic-chatbot"
}

variable "region" {
  type    = string
  default = "tor1"
}

variable "droplet_size" {
  description = "s-2vcpu-4gb ($24/mo): bare minimum to host app + Phoenix + Postgres + Redis together."
  type        = string
  default     = "s-2vcpu-4gb"
}

variable "droplet_image" {
  type    = string
  default = "ubuntu-24-04-x64"
}

variable "ssh_public_key_path" {
  type    = string
  default = "~/.ssh/id_ed25519.pub"
}

variable "enable_backups" {
  description = "DigitalOcean's automated droplet backups, +20% of droplet cost."
  type        = bool
  default     = false
}

variable "tags" {
  type    = list(string)
  default = ["guarded-agentic-chatbot"]
}

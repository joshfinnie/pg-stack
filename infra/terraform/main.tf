terraform {
  required_version = ">= 1.11"

  backend "s3" {
    key          = "droplet.tfstate"
    encrypt      = true
    use_lockfile = true
  }

  required_providers {
    digitalocean = {
      source  = "digitalocean/digitalocean"
      version = "~> 2.30"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.4"
    }
  }
}


provider "digitalocean" {
  token = var.do_token
}

resource "digitalocean_droplet" "pg" {
  name   = var.droplet_name
  region = var.droplet_region
  size   = var.droplet_size
  image  = "ubuntu-22-04-x64"

  ssh_keys   = [var.ssh_fingerprint]
  backups    = true
  monitoring = true

  user_data = templatefile("${path.module}/cloud-init.yml.tpl", {
    username       = var.username
    ssh_public_key = var.ssh_public_key
  })
}

resource "digitalocean_firewall" "pg_fw" {
  name = "${var.droplet_name}-fw"

  droplet_ids = [digitalocean_droplet.pg.id]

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
    protocol         = "tcp"
    port_range       = "6432"
    source_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "tcp"
    port_range            = "all"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "udp"
    port_range            = "53"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "udp"
    port_range            = "123"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }

  outbound_rule {
    protocol              = "udp"
    port_range            = "51820"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
}

# PostgreSQL stops accepting writes when the disk is full.
resource "digitalocean_monitor_alert" "disk" {
  description = "${var.droplet_name} disk is over ${var.disk_alert_percent}% full"
  type        = "v1/insights/droplet/disk_utilization_percent"
  compare     = "GreaterThan"
  value       = var.disk_alert_percent
  window      = "5m"
  entities    = [digitalocean_droplet.pg.id]
  enabled     = true

  alerts {
    email = [var.alert_email]
  }
}

resource "local_file" "ansible_inventory" {
  content = <<EOT
[pg]
${digitalocean_droplet.pg.ipv4_address} ansible_user=${var.username}
EOT

  filename = "${path.module}/../../ansible/inventory.ini"
}

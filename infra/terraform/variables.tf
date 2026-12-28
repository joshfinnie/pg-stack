variable "do_token" {
  description = "DigitalOcean API token"
  type        = string
  sensitive   = true
}

variable "ssh_fingerprint" {
  description = "SSH key fingerprint registered with DigitalOcean"
  type        = string
}

variable "ssh_public_key" {
  description = "SSH public key content to add to the droplet user"
  type        = string
}

variable "username" {
  description = "Username to create on the droplet"
  type        = string
  default     = "josh"
}

variable "droplet_name" {
  description = "Name of the droplet"
  type        = string
  default     = "pg-core"
}

variable "droplet_region" {
  description = "DigitalOcean region for the droplet"
  type        = string
  default     = "nyc3"
}

variable "droplet_size" {
  description = "Droplet size slug"
  type        = string
  default     = "s-1vcpu-1gb"
}

variable "alert_email" {
  description = "Email address for disk space alerts. It must be verified in your DigitalOcean account."
  type        = string

  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+$", var.alert_email))
    error_message = "Set alert_email to an email address."
  }
}

variable "disk_alert_percent" {
  description = "How full the disk can get, in percent, before an alert is sent"
  type        = number
  default     = 80

  validation {
    condition     = var.disk_alert_percent > 0 && var.disk_alert_percent < 100
    error_message = "Set disk_alert_percent between 0 and 100."
  }
}

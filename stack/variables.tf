variable "tenancy_ocid" {}
variable "compartment_ocid" {}
variable "region" {}

variable "ssh_public_key" {
  type        = string
  description = "Noi dung public key SSH (ssh-ed25519 ... hoac ssh-rsa ...)"
}

variable "instance_name" {
  type    = string
  default = "free-a1"
}

# Always Free hien tai (docs.oracle.com/iaas/Content/FreeTier/resourceref.htm): 2 OCPU / 12 GB / 200 GB.
# validation de PAYG khong bao gio bi tinh tien vi vuot han muc.
variable "ocpus" {
  type    = number
  default = 2
  validation {
    condition     = var.ocpus >= 1 && var.ocpus <= 2
    error_message = "Always Free A1 toi da 2 OCPU."
  }
}

variable "memory_gbs" {
  type    = number
  default = 12
  validation {
    condition     = var.memory_gbs >= 1 && var.memory_gbs <= 12
    error_message = "Always Free A1 toi da 12 GB RAM."
  }
}

variable "boot_volume_gbs" {
  type    = number
  default = 150
  validation {
    condition     = var.boot_volume_gbs >= 50 && var.boot_volume_gbs <= 200
    error_message = "Boot volume 50..200 GB (200 GB la tong Always Free)."
  }
}

# Chi so Availability Domain (0,1,2...). Region nhieu AD thi doi so nay neu AD dau het may.
variable "ad_index" {
  type    = number
  default = 0
}

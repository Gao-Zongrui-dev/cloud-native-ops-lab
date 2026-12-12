variable "region" {
  description = "Region selected from the actual account quotation."
  type        = string
}

variable "availability_zone" {
  description = "Availability zone with stock for the quoted instance type."
  type        = string
}

variable "instance_type" {
  description = "Small pay-as-you-go CVM instance type verified before creation."
  type        = string
}

variable "image_id" {
  description = "A public Linux image ID with no additional image charge."
  type        = string
}

variable "system_disk_type" {
  description = "System disk type available for the selected instance and image."
  type        = string
}

variable "system_disk_size" {
  description = "System disk size in GiB, based on the image requirements and quote."
  type        = number

  validation {
    condition     = var.system_disk_size >= 20 && var.system_disk_size <= 50 && floor(var.system_disk_size) == var.system_disk_size
    error_message = "Select a whole-number system disk size from 20 to 50 GiB."
  }
}

variable "key_id" {
  description = "An existing SSH key pair ID from the selected region."
  type        = string
}

terraform {
  required_version = ">= 1.8, < 2.0"

  required_providers {
    tencentcloud = {
      source  = "opentofu/tencentcloud"
      version = "1.83.17"
    }
  }
}

provider "tencentcloud" {
  region = var.region
}

locals {
  name = "cloud-ops-lab"
  tags = {
    project     = local.name
    environment = "lab"
  }
}

resource "tencentcloud_vpc" "lab" {
  name       = local.name
  cidr_block = "10.42.0.0/16"
  tags       = local.tags
}

resource "tencentcloud_subnet" "lab" {
  name              = local.name
  vpc_id            = tencentcloud_vpc.lab.id
  availability_zone = var.availability_zone
  cidr_block        = "10.42.1.0/24"
  tags              = local.tags
}

resource "tencentcloud_security_group" "lab" {
  name        = local.name
  description = "Isolated short-lived CVM lifecycle lab"
}

resource "tencentcloud_security_group_rule_set" "lab" {
  security_group_id = tencentcloud_security_group.lab.id

  # This exercise verifies the infrastructure lifecycle from the console.
  # There is no public service or SSH endpoint to expose.
  ingress {
    action     = "DROP"
    cidr_block = "0.0.0.0/0"
    protocol   = "ALL"
    port       = "ALL"
  }
}

resource "tencentcloud_instance" "lab" {
  instance_name           = local.name
  hostname                = local.name
  availability_zone       = var.availability_zone
  instance_type           = var.instance_type
  image_id                = var.image_id
  instance_charge_type    = "POSTPAID_BY_HOUR"
  system_disk_type        = var.system_disk_type
  system_disk_size        = var.system_disk_size
  vpc_id                  = tencentcloud_vpc.lab.id
  subnet_id               = tencentcloud_subnet.lab.id
  orderly_security_groups = [tencentcloud_security_group.lab.id]
  allocate_public_ip      = false
  key_ids                 = [var.key_id]
  tags                    = local.tags

  # Finish the security group configuration before creating the instance.
  depends_on = [tencentcloud_security_group_rule_set.lab]
}

output "instance_id" {
  description = "CVM identifier for console verification and cleanup."
  value       = tencentcloud_instance.lab.id
}

output "private_ip" {
  description = "Private instance address inside the lab VPC."
  value       = tencentcloud_instance.lab.private_ip
}

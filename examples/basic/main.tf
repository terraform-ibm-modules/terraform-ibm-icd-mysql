locals {
  is_gen2 = can(regex("-gen2$", var.plan))

  gen2_host_flavor    = "bx3d.4x20"
  classic_host_flavor = "multitenant"

  endpoint_type = var.service_endpoints == "public-and-private" ? "private" : var.service_endpoints

  gen2_service_credential_names = [
    {
      name     = "mysql_manager"
      role     = "Manager"
      endpoint = local.endpoint_type
    },
    {
      name     = "mysql_writer"
      role     = "Writer"
      endpoint = local.endpoint_type
    },
    {
      name     = "mysql_reader"
      role     = "Reader"
      endpoint = local.endpoint_type
    }
  ]

  classic_service_credential_names = [
    {
      name     = "mysql_admin"
      role     = "Administrator"
      endpoint = local.endpoint_type
    },
    {
      name     = "mysql_operator"
      role     = "Operator"
      endpoint = local.endpoint_type
    },
    {
      name     = "mysql_viewer"
      role     = "Viewer"
      endpoint = local.endpoint_type
    },
    {
      name     = "mysql_editor"
      role     = "Editor"
      endpoint = local.endpoint_type
    }
  ]
}

##############################################################################
# Resource Group
##############################################################################

module "resource_group" {
  source  = "terraform-ibm-modules/resource-group/ibm"
  version = "1.6.1"
  # if an existing resource group is not set (null) create a new one using prefix
  resource_group_name          = var.resource_group == null ? "${var.prefix}-resource-group" : null
  existing_resource_group_name = var.resource_group
}

##############################################################################
# ICD mysql database
##############################################################################

module "database" {
  source = "../.."
  # remove the above line and uncomment the below 2 lines to consume the module from the registry
  # source            = "terraform-ibm-modules/icd-mysql/ibm"
  # version           = "X.Y.Z" # Replace "X.Y.Z" with a release version to lock into a specific release
  resource_group_id        = module.resource_group.resource_group_id
  name                     = "${var.prefix}-mysql"
  region                   = var.region
  plan                     = var.plan
  mysql_version            = var.mysql_version
  access_tags              = var.access_tags
  resource_tags            = var.resource_tags
  service_endpoints        = var.service_endpoints
  member_host_flavor       = local.is_gen2 ? local.gen2_host_flavor : local.classic_host_flavor
  deletion_protection      = false
  service_credential_names = local.is_gen2 ? local.gen2_service_credential_names : local.classic_service_credential_names
}

# On destroy, we are seeing that even though the replica has been returned as
# destroyed by terraform, the leader instance destroy can fail with: "You
# must delete all replicas before disabling the leader. Try again with valid
# values or contact support if the issue persists."
# The ICD team have recommended to wait for a period of time after the replica
# destroy completes before attempting to destroy the leader instance, so hence
# adding a time sleep here.

resource "time_sleep" "wait_time" {
  depends_on = [module.database]

  destroy_duration = "5m"
}

##############################################################################
# ICD mysql read-only-replica
##############################################################################

module "read_only_replica_mysql_db" {
  count  = var.read_only_replicas_count
  source = "../.."
  # remove the above line and uncomment the below 2 lines to consume the module from the registry
  # source            = "terraform-ibm-modules/icd-mysql/ibm"
  # version           = "X.Y.Z" # Replace "X.Y.Z" with a release version to lock into a specific release
  resource_group_id   = module.resource_group.resource_group_id
  name                = "${var.prefix}-read-only-replica-${count.index}"
  region              = var.region
  plan                = var.plan
  resource_tags       = var.resource_tags
  access_tags         = var.access_tags
  mysql_version       = var.mysql_version
  service_endpoints   = local.is_gen2 ? var.service_endpoints : "private"
  member_host_flavor  = local.is_gen2 ? local.gen2_host_flavor : null
  deletion_protection = false
  remote_leader_crn   = module.database.crn
  memory_mb           = local.is_gen2 ? 4096 : 12288 # Classic: must be an increment of 384 megabytes, the minimum size of a read-only replica is 12 GB RAM. Gen2: memory is determined by the host flavor, so keep the module default
  disk_mb             = 10240                        # Must be an increment of 512 megabytes. The minimum size of a read-only replica is 10 GB of disk
  # The leader module already creates the Gen2 independent backup auth policies in this resource group, creating them again fails with a 409 (identical policy already exists)
  skip_independent_backup_auth_policies = true
  depends_on                            = [time_sleep.wait_time]
}

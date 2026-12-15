# War — staging environment
# The physical database cluster is owned by shared/.

terraform {
  required_version = ">= 1.10, < 2.0"

  required_providers {
    digitalocean = { source = "digitalocean/digitalocean", version = "~> 2.43" }
    cloudflare   = { source = "cloudflare/cloudflare", version = "~> 5.28" }
    time         = { source = "hashicorp/time", version = "~> 0.12" }
    random       = { source = "hashicorp/random", version = "~> 3.7" }
  }

  backend "s3" {
    # The R2 account endpoint comes from AWS_ENDPOINT_URL_S3.
    bucket                      = "war-tfstate"
    key                         = "envs/staging/terraform.tfstate"
    region                      = "auto"
    skip_credentials_validation = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    skip_s3_checksum            = true
    use_path_style              = true
    use_lockfile                = true
  }
}

locals {
  shared_pool_size = 5
  env              = "staging"
  domain           = "staging.war.tmad.dev"
}

# ── Credentials ───────────────────────────────────────────────────────────────
# Supplied by the pipeline as TF_VAR_* from GitHub Actions secrets.

variable "do_token" {
  type      = string
  sensitive = true
}

variable "cloudflare_api_token" {
  type      = string
  sensitive = true
}

variable "cloudflare_zone_id" {
  type      = string
  sensitive = true
}

variable "cloudflare_account_id" {
  type      = string
  sensitive = true
}

provider "digitalocean" {
  token = var.do_token
}

provider "cloudflare" {
  api_token = var.cloudflare_api_token
}

# ── App secrets ───────────────────────────────────────────────────────────────
# Generated here rather than held as CI secrets. The app pipeline reads them
# from state and substitutes them into the platform spec, so they must stay
# plain alphanumerics: no character that render-spec.sh or YAML would mangle.

resource "random_password" "jwt_secret" {
  length  = 48
  special = false
}

resource "random_password" "internal_task_token" {
  length  = 48
  special = false
}

# ── Data ──────────────────────────────────────────────────────────────────────

data "digitalocean_database_cluster" "shared" {
  name = "war-staging-pg"
}

module "data" {
  source = "../../modules/data"

  cluster_id    = data.digitalocean_database_cluster.shared.id
  database_name = "war"
  user_name     = "war_api"
  pool_name     = "war-staging-pool"
  pool_size     = local.shared_pool_size
}

# ── Storage ───────────────────────────────────────────────────────────────────

module "storage" {
  source     = "../../modules/storage"
  env        = local.env
  account_id = var.cloudflare_account_id
}

# ── Compute ───────────────────────────────────────────────────────────────────
# Creates the app; platform/staging.yaml owns its spec thereafter.

module "compute" {
  source = "../../modules/compute"

  env                   = local.env
  domain                = local.domain
  database_cluster_name = data.digitalocean_database_cluster.shared.name
}

# DO's API can report a just-created app as having no active deployment yet
# ("Warning: No active deployment found for app") right when
# digitalocean_app.war's create call returns; module.compute.app_default_host
# is that same first read and cannot recover from a stale value by itself.
# time_sleep + a fresh data source read guards against that. Separately —
# and this is what actually broke the DNS record even once the read was
# fresh — default_ingress is a full URL ("https://<app>.ondigitalocean.app"),
# not a bare hostname, despite the compute module's own doc comment; a
# cloudflare_record CNAME's content must be a bare hostname, and prepending
# "https://" again for scheduler's api_origin would have double-scheme'd it.
# trimprefix below and the plain read here are both fixes for that, not the
# sleep/re-read.
resource "time_sleep" "app_ingress" {
  depends_on      = [module.compute]
  create_duration = "30s"
}

data "digitalocean_app" "war" {
  app_id     = module.compute.app_id
  depends_on = [time_sleep.app_ingress]
}

# ── Edge ──────────────────────────────────────────────────────────────────────

module "edge" {
  source = "../../modules/edge"

  env              = local.env
  zone_id          = var.cloudflare_zone_id
  account_id       = var.cloudflare_account_id
  domain           = local.domain
  app_default_host = trimprefix(data.digitalocean_app.war.default_ingress, "https://")
  media_bucket     = module.storage.media_bucket
}

# ── Scheduler ─────────────────────────────────────────────────────────────────

module "scheduler" {
  source = "../../modules/scheduler"

  env                 = local.env
  account_id          = var.cloudflare_account_id
  api_origin          = data.digitalocean_app.war.default_ingress
  internal_task_token = random_password.internal_task_token.result
}

# Adopts the existing cron schedule under the cron trigger's new address in
# modules/scheduler (provider v5 cannot upgrade the v4 state in place).
import {
  to = module.scheduler.cloudflare_workers_cron_trigger.cron
  id = "${nonsensitive(var.cloudflare_account_id)}/war-scheduled-tasks-${local.env}"
}

# ── Outputs ───────────────────────────────────────────────────────────────────
# app_id is consumed by the deploy pipelines as the DO_APP_ID environment
# variable.

output "app_id" {
  value = module.compute.app_id
}

output "public_base_url" {
  value = "https://${local.domain}"
}

output "media_bucket" {
  value = module.storage.media_bucket
}

# Read by the app pipeline's deploy jobs.
output "jwt_secret" {
  value     = random_password.jwt_secret.result
  sensitive = true
}

output "internal_task_token" {
  value     = random_password.internal_task_token.result
  sensitive = true
}


output "database_cluster_name" {
  value = data.digitalocean_database_cluster.shared.name
}

# Shared state adopts these first. Forget without deleting either live object.
removed {
  from = module.data.digitalocean_database_cluster.pg
  lifecycle {
    destroy = false
  }
}

removed {
  from = module.data.digitalocean_database_firewall.pg
  lifecycle {
    destroy = false
  }
}

variable "alert_email" {
  description = "DigitalOcean team email address for monitoring alerts."
  type        = string
  sensitive   = true
}

module "monitoring" {
  source      = "../../modules/monitoring"
  domain      = local.domain
  alert_email = var.alert_email
}

removed {
  from = module.storage.digitalocean_spaces_bucket.media
  lifecycle {
    destroy = false
  }
}

removed {
  from = module.storage.digitalocean_spaces_bucket_policy.media
  lifecycle {
    destroy = false
  }
}

removed {
  from = module.storage.digitalocean_cdn.media
  lifecycle {
    destroy = false
  }
}

removed {
  from = module.storage.digitalocean_spaces_bucket.ui_custom
  lifecycle {
    destroy = false
  }
}

removed {
  from = module.storage.digitalocean_spaces_bucket_policy.ui_custom
  lifecycle {
    destroy = false
  }
}

removed {
  from = module.storage.digitalocean_cdn.ui_custom
  lifecycle {
    destroy = false
  }
}

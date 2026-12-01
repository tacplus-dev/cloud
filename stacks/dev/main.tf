# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# The dev project: the dev cluster, DNS for dev hostnames, the cluster pipeline's identity, the deployments'
# certificate secrets and challenge zones, the gateway's address and tacplus.dev's zone (and tac.plus's beside it, #145), the runners' token secrets and
# the cluster pipeline's cluster-admin in the cluster (#18), and the TCP proxy load balancer on the gateway's address
# (#21), and the Admiral's workload identity provider (#84), and the quotas its node pools need (#88). Its folder is the folder stack's; its billing account is the bootstrap
# project's.

variable "parent_folder" {
  description = "The parent folder's numeric ID: the protected GitLab variable GCP_PARENT_FOLDER (ci/lib.sh), never written here."
  type        = string
}

variable "runner_token_adders" {
  description = "Who adds the runners' token versions (#18): the protected GitLab variable GCP_RUNNER_TOKEN_ADDERS (ci/lib.sh), accounts of the host's directory, never written here. Jody's account today."
  type        = list(string)
  default     = []
}

variable "google_signin_adders" {
  description = "Who makes the deployments' Google sign-in clients and adds their secrets' versions, in the Console (#37, #56): the protected GitLab variable GCP_GOOGLE_SIGNIN_ADDERS (ci/lib.sh), accounts of the host's directory, never written here. Jody's account today."
  type        = list(string)
  default     = []
}

variable "quota_contact" {
  description = "Who Google asks about an increase of the pools' quotas (#88): the protected GitLab variable GCP_QUOTA_CONTACT (ci/lib.sh), an email of the host's directory, never written here. Jody's today."
  type        = string
  default     = null
}

module "settings" {
  source        = "../../modules/settings"
  parent_folder = var.parent_folder
}

provider "google" {
  region = module.settings.region
}

# The quota preferences' alone (#90): Cloud Quotas counts its calls against the caller's project, tacplus-bootstrap,
# whose API is off until the bootstrap is run again by hand; these count them against tacplus-dev, whose module enables
# the API (the pipeline's serviceusage.services.use there is the host's serviceUsageAdmin on the parent folder).
provider "google" {
  alias                 = "quotas"
  region                = module.settings.region
  user_project_override = true
  billing_project       = module.settings.projects.dev.project
}

# In the dev cluster, as this pipeline (cloud-admin-pipeline: its container.admin from the parent folder covers GKE's RBAC): the
# cluster pipeline's ClusterRoleBinding. Its token is ephemeral, opened afresh by the plan and again by the apply, so
# that none is in the saved plan or the state, and none expires while the apply waits for its turn.
ephemeral "google_client_config" "this" {}

provider "kubernetes" {
  host                   = module.dev.cluster_api.host
  cluster_ca_certificate = base64decode(module.dev.cluster_api.cluster_ca_certificate)
  token                  = ephemeral.google_client_config.this.access_token
}

data "google_active_folder" "dev" {
  display_name = module.settings.projects.dev.folder
  parent       = module.settings.parent_folder
}

data "google_project" "bootstrap" {
  project_id = module.settings.bootstrap.project
}

module "dev" {
  source = "../../modules/projects/dev"
  providers = {
    google        = google
    google.quotas = google.quotas
    kubernetes    = kubernetes
  }
  project_id      = module.settings.projects.dev.project
  name            = module.settings.projects.dev.name
  folder          = data.google_active_folder.dev.name
  billing_account = data.google_project.bootstrap.billing_account
  region          = module.settings.region
  cluster = {
    name            = "dev"
    zone            = "${module.settings.region}-a"
    release_channel = "REGULAR"
    disk_gb         = 100
    # Jody, 2026-11-04 (#7): 3 x c4a-standard-2 on demand; builds on c4a-standard-4 spot, from 0 to 3.
    # Jody, 2026-11-20: the spot build pool to 5 (tacplus gates take a whole c4a-standard-4 each; it scales from 0, so idle costs nothing).
    # Jody, 2026-11-23 (#96): to 8; on 2026-11-22 it sat at 5 with 18 builds queued, a tacplus batch candidate waiting 1h17m.
    normal = { machine_type = "c4a-standard-2", nodes = 3 }
    spot   = { machine_type = "c4a-standard-4", max_nodes = 8 }
    # Jody, 2026-11-22 (#95): the looper runs' overflow on a pool from 0 to X, on demand, X = 2 (at most the $130/month
    # Jody approved; a larger X needs Jody's yes).
    # Jody, 2026-11-24 (#107): to 4 (at most about $260/month); at 19:59Z the control runner sat at its 17 (cluster#53)
    # with 18 jobs pending, 5 of them managers, the looper pool at its 2.
    # Jody, 2026-11-27: back, from 0 to 2, after #114 step 1 took it away: the looper runs are on their VMs, but the
    # in-cluster runners' job pods (cloud's, cluster's and the fleets' pipelines, the managers) still land on the 3
    # normal nodes beside seatrials' pods, and three pipelines that day lost jobs to "Insufficient cpu" (pods Pending
    # 10 minutes and more). On demand, from 0: it costs only while a pipeline's pods overflow.
    looper = { machine_type = "c4a-standard-2", max_nodes = 2 }
  }
  network = {
    nodes         = "10.20.0.0/20"
    pods          = "10.24.0.0/14"
    services      = "10.28.0.0/20"
    control_plane = "172.16.0.0/28"
  }
  dns  = { zone = "dev-tacplus-dev", domain = "dev.tacplus.dev." }
  zone = module.settings.zone
  # tac.plus's zone beside it (#145): its name servers in apply:dev's outputs, for the registrar.
  tac_plus_zone = module.settings.tac_plus_zone
  cluster_pipeline = {
    account_id     = "cluster-admin-pipeline"
    gitlab_project = "tacplus-dev/cluster"
    pool           = "gitlab-com"
    provider       = "tacplus-dev-cluster"
    # Its GitLab Runner images (tacplus-dev/cluster#21, the hub's decision (1), 2026-11-12).
    registry = "ci-images"
  }
  deployments = module.settings.deployments
  # Jody adds the runners' token versions (#18): the hub registers each runner and pipes its token in, as Jody.
  runner_token_adders = var.runner_token_adders
  # Jody adds the Google sign-in clients' secrets (#37), in the Console: Google has no API that makes a web client.
  google_signin_adders = var.google_signin_adders
  # The TCP proxy on the address gateway, to the NEGs the settings name (#21).
  load_balancer = module.settings.load_balancer
  # The C4A CPUs and Hyperdisk Balanced GB its pools need, asked of Google (#88): who it asks about an increase.
  quota_contact = var.quota_contact
  # The Admiral's federation (#84): its fleet kernel's issuer, for its SPIFFE ID alone; its account, key and secret
  # are the ci stack's.
  admiral = { for a, v in module.settings.admiral : a => v if contains(["pool", "provider", "issuer", "subject"], a) }
  # The pull-through cache of ghcr.io (#134): the nodes pull ghcr.io's images through it, off the NAT.
  ghcr_cache = module.settings.ghcr_cache
  # The crates.io caching proxy (#136): the Rust builds fetch crates through it, off the NAT.
  crates_cache = module.settings.crates_cache
  # The Go and Maven caches (#134): the Go and Java builds fetch through them, off the NAT.
  package_caches = module.settings.package_caches
}

output "project_id" {
  value = module.dev.project_id
}

output "cluster" {
  value = module.dev.cluster
}

output "quotas" {
  value = module.dev.quotas
}

output "dns_name_servers" {
  value = module.dev.dns_name_servers
}

output "cluster_pipeline" {
  value = module.dev.cluster_pipeline
}

output "deployments" {
  value = module.dev.deployments
}

output "gateway_address" {
  value = module.dev.gateway_address
}

output "zone" {
  value = module.dev.zone
}

output "tac_plus_zone" {
  value = module.dev.tac_plus_zone
}

output "runner_tokens" {
  value = module.dev.runner_tokens
}

output "load_balancer" {
  value = module.dev.load_balancer
}

output "admiral" {
  value = module.dev.admiral
}

# The pull-through cache of ghcr.io (#134): tacplus-dev/cluster's runners' and the pipelines' images by this prefix.
output "ghcr_cache" {
  value = module.dev.ghcr_cache
}

# The crates.io caching proxy (#136): Cargo's registry URL for it, tacplus-dev/cluster's CI jobs replace crates-io with it.
output "crates_cache" {
  value = module.dev.crates_cache
}

# The Go and Maven caches (#134): GOPROXY's and Maven's URLs, tacplus-dev/cluster's CI jobs fetch through them.
output "package_caches" {
  value = module.dev.package_caches
}

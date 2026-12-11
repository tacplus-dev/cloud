# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0

output "project_id" {
  description = "The dev project's ID."
  value       = google_project.dev.project_id
}

output "cluster" {
  description = "The dev cluster's name and zone, the spot build pool's node label and taint, which only build pods tolerate (tacplus-dev/cluster#6), and the looper pool's, which only the control runner's job pods tolerate (tacplus-dev/cluster#47)."
  value = {
    name         = google_container_cluster.dev.name
    zone         = google_container_cluster.dev.location
    spot_label   = local.pools.spot.labels
    spot_taint   = local.pools.spot.taints[0]
    looper_label = local.pools.looper.labels
    looper_taint = local.pools.looper.taints[0]
  }
}

output "quotas" {
  description = "The quotas the pools need (#88), each its Cloud Quotas ID and dimensions, what the pools need and what the project asks."
  value       = local.quotas
}

output "dns_name_servers" {
  description = "The dev zone's name servers: the NS records its delegation in tacplus.dev's zone needs."
  value       = google_dns_managed_zone.dev.name_servers
}

output "cluster_pipeline" {
  description = "tacplus-dev/cluster's GCP_WIF_PROVIDER and GCP_DEPLOY_SA, and its registry's path (gitlab-runner/pin.yaml)."
  value = {
    wif_provider = google_iam_workload_identity_pool_provider.cluster.name
    sa           = google_service_account.cluster_pipeline.email
    registry     = "${google_artifact_registry_repository.ci_images.location}-docker.pkg.dev/${google_project.dev.project_id}/${google_artifact_registry_repository.ci_images.repository_id}"
  }
}

output "deployments" {
  description = "Each deployment's GCP_WIF_PROVIDER and service account, its certificate secrets, its challenge zone with the name servers its delegation needs, its deploy registry and its Cloud Build bucket and account (null without images), its environment accounts' service accounts, by GitLab environment, and, by environment, its environment accounts' certificate secrets and challenge zone with its name servers, and their secrets, and its fleet secrets, including admin_creds by tenant, with the init-secrets job's environment and service account (null without init_secrets), and its Google sign-in client secret (null without google_signin)."
  value = {
    for k, d in var.deployments : k => {
      wif_provider         = google_iam_workload_identity_pool_provider.deploy[k].name
      sa                   = google_service_account.deploy[k].email
      secrets              = { tls = "projects/${google_project.dev.project_id}/secrets/tls-${k}", acme_account = "projects/${google_project.dev.project_id}/secrets/acme-account-${d.environment}" }
      challenge_zone       = google_dns_managed_zone.acme_challenge[k].name
      name_servers         = google_dns_managed_zone.acme_challenge[k].name_servers
      registry             = d.images == null ? null : "${google_artifact_registry_repository.deploy[k].location}-docker.pkg.dev/${google_project.dev.project_id}/${google_artifact_registry_repository.deploy[k].repository_id}"
      build                = d.images == null ? null : { bucket = "gs://${google_storage_bucket.build[k].name}", sa = google_service_account.build[k].email }
      environment_accounts = { for e in keys(d.environment_accounts) : e => google_service_account.environment["${k}/${e}"].email }
      environment_certificates = { for e in keys(d.environment_certificates) : e => {
        secrets        = { tls = "projects/${google_project.dev.project_id}/secrets/${local.certificates["${k}/${e}"].tls}", acme_account = "projects/${google_project.dev.project_id}/secrets/${local.certificates["${k}/${e}"].acme_account}" }
        challenge_zone = google_dns_managed_zone.acme_challenge["${k}/${e}"].name
        name_servers   = google_dns_managed_zone.acme_challenge["${k}/${e}"].name_servers
      } }
      environment_secrets = { for e, ids in d.environment_secrets : e => [for id in ids : "projects/${google_project.dev.project_id}/secrets/${google_secret_manager_secret.environment[id].secret_id}"] }
      fleet_secrets = d.init_secrets == null ? null : {
        ca          = "projects/${google_project.dev.project_id}/secrets/${google_secret_manager_secret.fleet["fleet-ca-${k}"].secret_id}"
        crypto      = "projects/${google_project.dev.project_id}/secrets/${google_secret_manager_secret.fleet["fleet-crypto-${k}"].secret_id}"
        root_cred   = "projects/${google_project.dev.project_id}/secrets/${google_secret_manager_secret.fleet["fleet-root-cred-${k}"].secret_id}"
        admin_creds = tomap({ for t in d.init_secrets.tenants : t => "projects/${google_project.dev.project_id}/secrets/${google_secret_manager_secret.fleet["fleet-admin-cred-${t}-${k}"].secret_id}" })
        environment = d.init_secrets.environment
        sa          = google_service_account.init_secrets[k].email
      }
      google_signin = d.google_signin ? "projects/${google_project.dev.project_id}/secrets/${google_secret_manager_secret.google_signin[k].secret_id}" : null
    }
  }
}

output "gateway_address" {
  description = "The public address: its name, which the load balancer's forwarding rules name, and its IP, which the hostnames get."
  value = {
    name    = google_compute_global_address.gateway.name
    address = google_compute_global_address.gateway.address
  }
}

output "zone" {
  description = "The domain's zone: its name, its domain, and its name servers, the values the registrar is given (README, The tacplus.dev cutover)."
  value = {
    name         = google_dns_managed_zone.zone.name
    domain       = google_dns_managed_zone.zone.dns_name
    name_servers = google_dns_managed_zone.zone.name_servers
  }
}

output "tac_plus_zone" {
  description = "tac.plus's zone (#145): its name, its domain, and its name servers, the values the registrar is given; null without tac_plus_zone."
  value = var.tac_plus_zone == null ? null : {
    name         = google_dns_managed_zone.tac_plus[0].name
    domain       = google_dns_managed_zone.tac_plus[0].dns_name
    name_servers = google_dns_managed_zone.tac_plus[0].name_servers
  }
}

output "runner_tokens" {
  description = "The runners' token secrets, by runner (tacplus-dev/cluster's tacplus.token names their versions)."
  value       = { for k, s in local.runner_tokens : k => "projects/${google_project.dev.project_id}/secrets/${google_secret_manager_secret.runner_token[s].secret_id}" }
}

output "cluster_api" {
  description = "The dev cluster's API, for the stack's kubernetes provider (cluster-pipeline.tf): its endpoint, and its CA certificate in base64, as GKE gives it."
  value = {
    host                   = "https://${google_container_cluster.dev.endpoint}"
    cluster_ca_certificate = one(google_container_cluster.dev.master_auth[*].cluster_ca_certificate)
  }
}

output "load_balancer" {
  description = "The public entry (#21): the address's IP, and by listener its NEG's name and zone, its port on the address and its endpoints' port (the contract with the Services that expose the NEGs), and the ranges the nodes admit their connections from."
  value = {
    address       = google_compute_global_address.gateway.address
    negs          = { for k, l in var.load_balancer : k => { neg = l.neg, zone = var.cluster.zone, port = l.port, endpoint_port = l.endpoint_port } }
    source_ranges = sort(local.google_proxy_ranges)
  }
}

output "admiral" {
  description = "The Admiral's provider (#84): its resource name, and the audience its kernel's token is for (the provider's own, //iam.googleapis.com/ and its name); null without admiral."
  value = var.admiral == null ? null : {
    wif_provider = google_iam_workload_identity_pool_provider.admiral[0].name
    audience     = "//iam.googleapis.com/${google_iam_workload_identity_pool_provider.admiral[0].name}"
  }
}

output "ghcr_cache" {
  description = "The pull-through cache of ghcr.io (#134): where the cluster pulls a ghcr.io image from (<region>-docker.pkg.dev/<project>/<repository>, then its ghcr.io path); null without ghcr_cache."
  value       = var.ghcr_cache == null ? null : "${google_artifact_registry_repository.ghcr[0].location}-docker.pkg.dev/${google_project.dev.project_id}/${google_artifact_registry_repository.ghcr[0].repository_id}"
}

output "crates_cache" {
  description = "The crates.io caching proxy (#136): Cargo's registry URL for it (sparse+https://<service>.run.app/index/), for tacplus-dev/cluster's CI jobs; null without crates_cache."
  value       = var.crates_cache == null ? null : module.crates_cache[0].registry
}

output "package_caches" {
  description = "The Go and Maven caches (#134): GOPROXY's URL (https://<region>-go.pkg.dev/<project>/<repository>) and Maven's (https://<region>-maven.pkg.dev/<project>/<repository>), for tacplus-dev/cluster's CI jobs; null without package_caches."
  value = var.package_caches == null ? null : {
    go    = "https://${google_artifact_registry_repository.package["go"].location}-go.pkg.dev/${google_project.dev.project_id}/${google_artifact_registry_repository.package["go"].repository_id}"
    maven = "https://${google_artifact_registry_repository.package["maven"].location}-maven.pkg.dev/${google_project.dev.project_id}/${google_artifact_registry_repository.package["maven"].repository_id}"
  }
}

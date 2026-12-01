# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# The Go and Maven caches (#134), as the ci project's (modules/projects/ci/package-caches.tf): Artifact Registry remote
# repositories of proxy.golang.org and of Maven Central in the region, which the cluster's CI jobs fetch through over
# Private Google Access (the nodes' subnet has it), never the NAT. The spot build pool's ~96 node starts a day each
# fetched its jobs' modules and artifacts from the internet: most of tacplus-dev's 640 GiB a day that its nodes'
# images were not. Only caches, their cached versions deleted days after they were fetched.
#
# Their readers are the pods of the cluster's namespaces named (Workload Identity for GKE, every service account in
# the namespace, by its principal set: the CI jobs' ci), authoritative: a pod's token is its own, from the GKE metadata
# server, never the nodes' account. tacplus-dev/cluster points the jobs' GOPROXY and Maven settings at them.

locals {
  package_caches = var.package_caches == null ? {} : {
    go    = { repository = var.package_caches.go, format = "GO" }
    maven = { repository = var.package_caches.maven, format = "MAVEN" }
  }
  package_readers = var.package_caches == null ? [] : sort([for n in var.package_caches.namespaces : "principalSet://iam.googleapis.com/projects/${google_project.dev.number}/locations/global/workloadIdentityPools/${google_project.dev.project_id}.svc.id.goog/namespace/${n}"])
}

resource "google_artifact_registry_repository" "package" {
  for_each      = local.package_caches
  project       = google_project.dev.project_id
  location      = var.region
  repository_id = each.value.repository
  format        = each.value.format
  mode          = "REMOTE_REPOSITORY"
  description   = "Cache of ${each.key == "go" ? "proxy.golang.org" : "Maven Central"} for the dev cluster's CI jobs (tacplus-dev/cloud #134)"
  labels        = { managed-by = "tacplus-dev-cloud" }
  remote_repository_config {
    description = each.key == "go" ? "proxy.golang.org" : "Maven Central"
    dynamic "common_repository" {
      for_each = each.key == "go" ? [1] : []
      content {
        uri = "https://proxy.golang.org"
      }
    }
    dynamic "maven_repository" {
      for_each = each.key == "maven" ? [1] : []
      content {
        public_repository = "MAVEN_CENTRAL"
      }
    }
  }
  cleanup_policy_dry_run = false
  cleanup_policies {
    id     = "cached-${var.package_caches.days}d"
    action = "DELETE"
    condition {
      tag_state  = "ANY"
      older_than = "${var.package_caches.days * 86400}s"
    }
  }
  depends_on = [terraform_data.iam_ready]
}

resource "google_artifact_registry_repository_iam_binding" "package" {
  for_each   = length(local.package_readers) == 0 ? {} : local.package_caches
  project    = google_project.dev.project_id
  location   = google_artifact_registry_repository.package[each.key].location
  repository = google_artifact_registry_repository.package[each.key].repository_id
  role       = "roles/artifactregistry.reader"
  members    = local.package_readers
}

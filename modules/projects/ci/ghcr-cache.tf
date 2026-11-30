# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# The pull-through cache of ghcr.io (#134; Jody, 2026-11-30: "we have to fix this. this is way over budget"): every
# image the looper VMs and the reserved machines pulled from ghcr.io crossed the NAT, Cloud NAT's data processing
# the largest line of the bill (3.42 GiB for the looper image alone, per VM start). An Artifact Registry remote
# repository of https://ghcr.io in the region: its subnet has Private Google Access, so a pull of
# <region>-docker.pkg.dev/<project>/<repository>/<ghcr path> never crosses the NAT, and Artifact Registry fetches a
# layer from ghcr.io once, on its side. Anonymous upstream: the images pulled (tacplus-dev/looper,
# tacplus-dev/tacplus/build) are public packages; a private one needs an upstream credential (PROPOSALS.md). Only a
# cache: a version cached days ago is deleted, and the next pull fetches it again. Its readers are the VMs' accounts,
# written out, authoritative; nobody writes it (a remote repository takes no push).

locals {
  ghcr_cache_readers = sort(concat(values(local.looper_vm_member), values(local.reserved_vm_member)))
  # Where the VMs pull a ghcr.io image from: the same path under the cache; any other image as it is.
  ghcr_mirror = var.ghcr_cache == null ? "" : "${var.region}-docker.pkg.dev/${google_project.ci.project_id}/${var.ghcr_cache.repository}"
  vm_images   = { for i in distinct(concat([for v in var.looper_vms : v.image], [for v in var.reserved_vms : v.image])) : i => local.ghcr_mirror != "" && startswith(i, "ghcr.io/") ? "${local.ghcr_mirror}/${trimprefix(i, "ghcr.io/")}" : i }
}

resource "google_artifact_registry_repository" "ghcr" {
  count         = var.ghcr_cache == null ? 0 : 1
  project       = google_project.ci.project_id
  location      = var.region
  repository_id = var.ghcr_cache.repository
  format        = "DOCKER"
  mode          = "REMOTE_REPOSITORY"
  description   = "Pull-through cache of ghcr.io for the looper VMs and the reserved machines (tacplus-dev/cloud #134)"
  labels        = { managed-by = "tacplus-dev-cloud" }
  remote_repository_config {
    description = "ghcr.io, anonymous"
    docker_repository {
      custom_repository {
        uri = "https://ghcr.io"
      }
    }
  }
  cleanup_policy_dry_run = false
  cleanup_policies {
    id     = "cached-${var.ghcr_cache.days}d"
    action = "DELETE"
    condition {
      tag_state  = "ANY"
      older_than = "${var.ghcr_cache.days * 86400}s"
    }
  }
  depends_on = [terraform_data.iam_ready]
}

resource "google_artifact_registry_repository_iam_binding" "ghcr" {
  count      = var.ghcr_cache == null || length(local.ghcr_cache_readers) == 0 ? 0 : 1
  project    = google_project.ci.project_id
  location   = google_artifact_registry_repository.ghcr[0].location
  repository = google_artifact_registry_repository.ghcr[0].repository_id
  role       = "roles/artifactregistry.reader"
  members    = local.ghcr_cache_readers
  depends_on = [google_service_account.looper_vm, google_service_account.reserved_vm]
}

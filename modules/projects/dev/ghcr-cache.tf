# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# The pull-through cache of ghcr.io (#134), as the ci project's (modules/projects/ci/ghcr-cache.tf): an Artifact
# Registry remote repository of https://ghcr.io in the region, which the nodes pull through over Private Google Access
# (the nodes' subnet has it), never the NAT. The cluster's runners started some 900 CI jobs a day, each pulling its
# multi-GiB build image from ghcr.io onto spot nodes that start empty: tacplus-dev's NAT carried ~620 GiB a day. Their
# image references move to <region>-docker.pkg.dev/<project>/<repository>/<ghcr path> in tacplus-dev/cluster and in
# each pipeline's image (their issues, linked from #134). Anonymous upstream (public packages); only a cache, its
# cached versions deleted days after they were fetched. Its one reader is the nodes' account, authoritative; nobody
# writes it.

resource "google_artifact_registry_repository" "ghcr" {
  count         = var.ghcr_cache == null ? 0 : 1
  project       = google_project.dev.project_id
  location      = var.region
  repository_id = var.ghcr_cache.repository
  format        = "DOCKER"
  mode          = "REMOTE_REPOSITORY"
  description   = "Pull-through cache of ghcr.io for the dev cluster's nodes (tacplus-dev/cloud #134)"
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
  count      = var.ghcr_cache == null ? 0 : 1
  project    = google_project.dev.project_id
  location   = google_artifact_registry_repository.ghcr[0].location
  repository = google_artifact_registry_repository.ghcr[0].repository_id
  role       = "roles/artifactregistry.reader"
  members    = [google_service_account.nodes.member]
}

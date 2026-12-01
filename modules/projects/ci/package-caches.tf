# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# The Go and Maven caches (#134; Jody, 2026-11-30: "We use Google's native stuff for everything except for Rust. And for
# Rust, we just run our own." — Rust's is crates-cache.tf, #136): Artifact Registry remote repositories of
# proxy.golang.org and of Maven Central in the region, so that a build's modules and artifacts are fetched over Private
# Google Access (the subnet has it), never the NAT, and from the internet once, on Google's side. Only caches: a version
# cached days ago is deleted, and the next fetch fetches it again.
#
# Neither takes an anonymous read, and the builds on the VMs are cut off from the VM's account (#111: its tokens sign
# with its GitHub App's key). So their one reader is an account of their own, package-reader, which reads these and
# nothing else, keyless; the VMs' accounts alone mint its tokens (an hour's), which the looper gives
# its builds (LOOPER_PACKAGE_READER, files/looper-vm.sh; the looper's half). The URLs and the account are the project's
# metadata, so that adding them replaced no looper VM, whose boot disk is its cache.

locals {
  package_reader = "package-reader@${google_project.ci.project_id}.iam.gserviceaccount.com"
  # The accounts that mint its tokens: the VMs', written out.
  package_minters = sort(concat(values(local.looper_vm_member), values(local.reserved_vm_member)))
  package_caches = var.package_caches == null ? {} : {
    go    = { repository = var.package_caches.go, format = "GO", key = "looper-go-proxy" }
    maven = { repository = var.package_caches.maven, format = "MAVEN", key = "looper-maven-mirror" }
  }
}

resource "google_artifact_registry_repository" "package" {
  for_each      = local.package_caches
  project       = google_project.ci.project_id
  location      = var.region
  repository_id = each.value.repository
  format        = each.value.format
  mode          = "REMOTE_REPOSITORY"
  description   = "Cache of ${each.key == "go" ? "proxy.golang.org" : "Maven Central"} for the looper VMs' and the reserved machines' builds (tacplus-dev/cloud #134)"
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

resource "google_service_account" "package_reader" {
  count        = var.package_caches == null ? 0 : 1
  project      = google_project.ci.project_id
  account_id   = "package-reader"
  display_name = "Reads the package caches for the VMs' builds (tacplus-dev/cloud #134)"
  depends_on   = [terraform_data.iam_ready]
}

# Authoritative: package-reader alone reads them.
resource "google_artifact_registry_repository_iam_binding" "package" {
  for_each   = local.package_caches
  project    = google_project.ci.project_id
  location   = google_artifact_registry_repository.package[each.key].location
  repository = google_artifact_registry_repository.package[each.key].repository_id
  role       = "roles/artifactregistry.reader"
  members    = ["serviceAccount:${local.package_reader}"]
  depends_on = [google_service_account.package_reader]
}

# The VMs' accounts mint its tokens, and nobody else: authoritative.
resource "google_service_account_iam_binding" "package_reader" {
  count              = var.package_caches == null || length(local.package_minters) == 0 ? 0 : 1
  service_account_id = google_service_account.package_reader[0].name
  role               = "roles/iam.serviceAccountTokenCreator"
  members            = local.package_minters
  depends_on         = [google_service_account.looper_vm, google_service_account.reserved_vm]
}

resource "google_compute_project_metadata_item" "package_caches" {
  for_each   = local.package_caches
  project    = google_project.ci.project_id
  key        = each.value.key
  value      = "https://${var.region}-${lower(each.value.format)}.pkg.dev/${google_project.ci.project_id}/${each.value.repository}"
  depends_on = [google_artifact_registry_repository_iam_binding.package]
}

resource "google_compute_project_metadata_item" "package_reader" {
  count      = var.package_caches == null ? 0 : 1
  project    = google_project.ci.project_id
  key        = "looper-package-reader"
  value      = local.package_reader
  depends_on = [google_service_account_iam_binding.package_reader]
}

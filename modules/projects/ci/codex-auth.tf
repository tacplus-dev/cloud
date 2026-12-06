# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# The project machine's Codex sign-in (tacplus-dev/looper#385). The pipeline adds versions; no value enters state.
resource "google_secret_manager_secret" "codex_auth" {
  project   = google_project.ci.project_id
  secret_id = "codex-auth"
  labels    = { managed-by = "tacplus-dev-cloud" }
  replication {
    user_managed {
      replicas {
        location = var.region
      }
    }
  }
  depends_on = [terraform_data.iam_ready]
}

resource "google_secret_manager_secret_iam_binding" "codex_auth_reader" {
  for_each   = length(local.reserved_vm_project) > 0 ? toset(["roles/secretmanager.secretAccessor", "roles/secretmanager.viewer"]) : toset([])
  project    = google_project.ci.project_id
  secret_id  = google_secret_manager_secret.codex_auth.secret_id
  role       = each.key
  members    = [for k in sort(keys(local.reserved_vm_project)) : local.reserved_vm_member[k]]
  depends_on = [google_service_account.reserved_vm]
}

resource "google_secret_manager_secret_iam_binding" "codex_auth_adder" {
  project   = google_project.ci.project_id
  secret_id = google_secret_manager_secret.codex_auth.secret_id
  role      = "roles/secretmanager.secretVersionAdder"
  members   = ["serviceAccount:cloud-admin-pipeline@tacplus-bootstrap.iam.gserviceaccount.com"]
}

resource "google_secret_manager_secret" "hub_sign_in" {
  project   = google_project.ci.project_id
  secret_id = "hub-sign-in"
  labels    = { managed-by = "tacplus-dev-cloud" }
  replication {
    user_managed {
      replicas {
        location = var.region
      }
    }
  }
  depends_on = [terraform_data.iam_ready]
}

resource "google_secret_manager_secret_iam_binding" "hub_sign_in_reader" {
  for_each   = length(local.reserved_vm_project) > 0 ? toset(["roles/secretmanager.secretAccessor", "roles/secretmanager.viewer"]) : toset([])
  project    = google_project.ci.project_id
  secret_id  = google_secret_manager_secret.hub_sign_in.secret_id
  role       = each.key
  members    = [for k in sort(keys(local.reserved_vm_project)) : local.reserved_vm_member[k]]
  depends_on = [google_service_account.reserved_vm]
}

resource "google_secret_manager_secret_iam_binding" "hub_sign_in_adder" {
  project   = google_project.ci.project_id
  secret_id = google_secret_manager_secret.hub_sign_in.secret_id
  role      = "roles/secretmanager.secretVersionAdder"
  members   = ["serviceAccount:cloud-admin-pipeline@tacplus-bootstrap.iam.gserviceaccount.com"]
}

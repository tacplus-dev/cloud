# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# The project machine's Codex sign-in (tacplus-dev/looper#385), the hub's sign-in code, and the project looper's
# GitLab read token (below). The pipeline adds versions; no value enters state.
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

# The project looper's GitLab read token (tacplus-dev/looper#373): a `read_api` token of the tacplus-dev group, so
# the project machine's parent reads fleet-seatrials' pipelines (the deploys' test job, the heads run's report) and
# tacplus-dev/build's, which are private; it writes nothing on GitLab and never reaches a child. The protected
# GitLab variable PROJECT_GITLAB_TOKEN supplies it; ci/codex-auth.sh adds a version only when it changes.
resource "google_secret_manager_secret" "project_gitlab_token" {
  project   = google_project.ci.project_id
  secret_id = "project-gitlab-token"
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

resource "google_secret_manager_secret_iam_binding" "project_gitlab_token_reader" {
  for_each   = length(local.reserved_vm_project) > 0 ? toset(["roles/secretmanager.secretAccessor", "roles/secretmanager.viewer"]) : toset([])
  project    = google_project.ci.project_id
  secret_id  = google_secret_manager_secret.project_gitlab_token.secret_id
  role       = each.key
  members    = [for k in sort(keys(local.reserved_vm_project)) : local.reserved_vm_member[k]]
  depends_on = [google_service_account.reserved_vm]
}

resource "google_secret_manager_secret_iam_binding" "project_gitlab_token_adder" {
  project   = google_project.ci.project_id
  secret_id = google_secret_manager_secret.project_gitlab_token.secret_id
  role      = "roles/secretmanager.secretVersionAdder"
  members   = ["serviceAccount:cloud-admin-pipeline@tacplus-bootstrap.iam.gserviceaccount.com"]
}

# The supervisor's off-box heartbeat (#167), supplied by the protected, masked LOOPER_HEARTBEAT_URL.
resource "google_secret_manager_secret" "looper_heartbeat_url" {
  project   = google_project.ci.project_id
  secret_id = "looper-heartbeat-url"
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

resource "google_secret_manager_secret_iam_binding" "looper_heartbeat_url_reader" {
  for_each   = length(local.reserved_vm_project) > 0 ? toset(["roles/secretmanager.secretAccessor", "roles/secretmanager.viewer"]) : toset([])
  project    = google_project.ci.project_id
  secret_id  = google_secret_manager_secret.looper_heartbeat_url.secret_id
  role       = each.key
  members    = [for k in sort(keys(local.reserved_vm_project)) : local.reserved_vm_member[k]]
  depends_on = [google_service_account.reserved_vm]
}

resource "google_secret_manager_secret_iam_binding" "looper_heartbeat_url_adder" {
  project   = google_project.ci.project_id
  secret_id = google_secret_manager_secret.looper_heartbeat_url.secret_id
  role      = "roles/secretmanager.secretVersionAdder"
  members   = ["serviceAccount:cloud-admin-pipeline@tacplus-bootstrap.iam.gserviceaccount.com"]
}

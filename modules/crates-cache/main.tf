# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# The crates.io caching proxy (#136; Jody, 2026-11-30: "We use Google's native stuff for everything except for Rust.
# And for Rust, we just run our own."): Artifact Registry has no Cargo format, so every crate a Rust build fetched
# crossed the NAT (#134). In a project, a Cloud Run service of the official nginx image, pinned by digest
# (modules/settings crates_cache), that is a sparse registry Cargo replaces crates-io with (nginx.conf): the index
# passed to index.crates.io, the crates kept in a bucket, mounted, and fetched from static.crates.io once.
#   - Off the NAT: its project's subnets have Private Google Access, which reaches a run.app URL on Google's network;
#     its own egress to crates.io is Cloud Run's, not the network's.
#   - Not public: ingress INGRESS_TRAFFIC_INTERNAL_ONLY, so only its project's networks reach it (ci/policy.sh refuses a
#     Cloud Run service reached from the internet). No invoker IAM (Cargo sends no Google token): what it serves is
#     crates.io's, public already.
#   - No standing cost: it scales to zero, is billed by the request (cpu_idle), and its bucket holds crates alone,
#     each deleted days after it was stored (the next build fetches it again).
# A build whose proxy is down falls back to crates.io: the builds' configuration probes it first (the looper's and
# the cluster's halves, README, The crates.io proxy).

resource "google_service_account" "crates" {
  project      = var.project
  account_id   = var.name
  display_name = "The crates.io proxy (tacplus-dev/cloud #136): its bucket alone"
}

resource "google_storage_bucket" "crates" {
  project                     = var.project
  name                        = "${var.project}-${var.name}"
  location                    = var.region
  storage_class               = "STANDARD"
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = true # only a cache
  labels                      = { managed-by = "tacplus-dev-cloud" }
  # A deleted crate is gone: a cache keeps no soft-deleted copies to bill.
  soft_delete_policy {
    retention_duration_seconds = 0
  }
  lifecycle_rule {
    action {
      type = "Delete"
    }
    condition {
      age = var.days
    }
  }
}

# Its one reader and writer, authoritative.
resource "google_storage_bucket_iam_binding" "crates" {
  bucket  = google_storage_bucket.crates.name
  role    = "roles/storage.objectUser"
  members = [google_service_account.crates.member]
}

locals {
  # The container's start: nginx.conf with the nameserver and the port put in, as the image's conf.d/default.conf.
  start = <<-EOT
    set -eu
    resolver=$(awk '$1 == "nameserver" { print $2; exit }' /etc/resolv.conf)
    printf '%s\n' "$CRATES_NGINX_CONF" | sed -e "s/@RESOLVER@/$${resolver:?no nameserver in /etc/resolv.conf}/" -e "s/@PORT@/$${PORT:-8080}/" > /etc/nginx/conf.d/default.conf
    exec nginx -g 'daemon off;'
  EOT
}

resource "google_cloud_run_v2_service" "crates" {
  project              = var.project
  name                 = var.name
  location             = var.region
  description          = "crates.io caching proxy, for the Rust builds (tacplus-dev/cloud #136)"
  ingress              = "INGRESS_TRAFFIC_INTERNAL_ONLY"
  invoker_iam_disabled = true
  deletion_protection  = false
  labels               = { managed-by = "tacplus-dev-cloud" }

  template {
    service_account                  = google_service_account.crates.email
    execution_environment            = "EXECUTION_ENVIRONMENT_GEN2" # the bucket's mount
    max_instance_request_concurrency = 100
    timeout                          = "300s"
    scaling {
      min_instance_count = 0
      max_instance_count = var.max_instances
    }
    containers {
      image   = var.image
      command = ["/bin/sh", "-c"]
      args    = [local.start]
      ports {
        container_port = 8080
      }
      env {
        name  = "CRATES_NGINX_CONF"
        value = file("${path.module}/nginx.conf")
      }
      resources {
        limits            = { cpu = "1", memory = "512Mi" }
        cpu_idle          = true
        startup_cpu_boost = true
      }
      startup_probe {
        http_get {
          path = "/healthz"
        }
      }
      volume_mounts {
        name       = "cache"
        mount_path = "/cache"
      }
    }
    volumes {
      name = "cache"
      gcs {
        bucket    = google_storage_bucket.crates.name
        read_only = false
        # The image's nginx workers run as nginx (101:101), and store what they fetch.
        mount_options = ["uid=101", "gid=101"]
      }
    }
  }

  depends_on = [google_storage_bucket_iam_binding.crates]
}

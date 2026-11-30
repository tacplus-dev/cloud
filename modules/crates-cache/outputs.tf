# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0

output "registry" {
  description = "Cargo's registry URL for it (sparse+https://<service>.run.app/index/), which crates-io is replaced with."
  value       = "sparse+${google_cloud_run_v2_service.crates.uri}/index/"
}

output "bucket" {
  description = "Its bucket of crates."
  value       = google_storage_bucket.crates.name
}

output "account" {
  description = "Its account's email."
  value       = google_service_account.crates.email
}

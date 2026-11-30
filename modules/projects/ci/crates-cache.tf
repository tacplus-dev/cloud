# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# The crates.io caching proxy (#136; modules/crates-cache): the looper VMs' builds fetch crates through it, over the
# subnet's Private Google Access, off the NAT. Its registry URL is the project's metadata looper-crates-mirror, which
# looper-vm.sh gives the looper (LOOPER_CRATES_MIRROR); the looper replaces crates-io with it in its builds, and falls
# back to crates.io when it does not answer (tacplus-dev/looper#310). The project's, not the templates': the URL is
# known only once the service is made, and an unknown value makes a template's whole metadata unknown at plan, which
# ci/policy.sh then refuses (no SSH key, block-project-ssh-keys); nor does a new URL replace every VM.

module "crates_cache" {
  source        = "../../crates-cache"
  count         = var.crates_cache == null ? 0 : 1
  project       = google_project.ci.project_id
  region        = var.region
  image         = var.crates_cache.image
  days          = var.crates_cache.days
  max_instances = var.crates_cache.max_instances
  depends_on    = [terraform_data.iam_ready]
}

resource "google_compute_project_metadata_item" "crates_mirror" {
  count      = var.crates_cache == null ? 0 : 1
  project    = google_project.ci.project_id
  key        = "looper-crates-mirror"
  value      = module.crates_cache[0].registry
  depends_on = [terraform_data.iam_ready]
}

# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# The crates.io caching proxy (#136; modules/crates-cache), as the ci project's: the cluster's CI jobs fetch crates
# through it, over the nodes' subnet's Private Google Access (the pods' ranges are its secondary ranges), off the NAT.
# Its registry URL is the stack's output crates_cache, which tacplus-dev/cluster gives the jobs' environment; they
# replace crates-io with it, and fall back to crates.io when it does not answer (tacplus-dev/cluster's half).

module "crates_cache" {
  source        = "../../crates-cache"
  count         = var.crates_cache == null ? 0 : 1
  project       = google_project.dev.project_id
  region        = var.region
  image         = var.crates_cache.image
  days          = var.crates_cache.days
  max_instances = var.crates_cache.max_instances
  depends_on    = [terraform_data.iam_ready]
}

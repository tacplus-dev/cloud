# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# The public entry point and the domain's own zone (#13; decisions/only-vms-are-k8s-nodes-2026-11-04.md, its addendum on
# the new cluster; decisions/network-exposure-2026-11-03.md). The load balancer has the one public IP, a reserved
# global address its forwarding rules name (load-balancer.tf, #21), which outlives any rebuild of the load balancer. The
# zone of the domain (tacplus.dev) is written only by this pipeline: the records copied from the zone it replaces, each
# deployment's hostnames to the gateway's address, and the delegations of the dev zone and the challenge zones. Its
# name servers are what the registrar is given (README, The tacplus.dev cutover).

# IPv4 only: an IPv6 address beside it would be a second public IP (PROPOSALS.md, IPv6 on the address).
resource "google_compute_global_address" "gateway" {
  project      = google_project.dev.project_id
  name         = "gateway"
  description  = "The dev cluster's Gateway load balancer: the one public IP (tacplus-dev/cloud)"
  address_type = "EXTERNAL"
  ip_version   = "IPV4"
  depends_on   = [terraform_data.iam_ready]
  lifecycle {
    prevent_destroy = true
  }
}

locals {
  # The domain without its trailing dot, and each record by "<name> <type>".
  zone_domain = trimsuffix(var.zone.domain, ".")
  copied      = { for r in var.zone.records : "${r.name} ${r.type}" => r }
  # Each deployment's hostnames in this zone: A to the gateway's address.
  hostnames = toset(flatten([for d in values(var.deployments) : [for h in d.hostnames : "${h}."]]))
  # The zones under this one, delegated by NS records to their name servers: the dev zone, and each challenge zone
  # whose domain is this zone's own (not the dev zone's).
  delegations = merge(
    endswith(var.dns.domain, ".${var.zone.domain}") ? { (var.dns.domain) = google_dns_managed_zone.dev.name_servers } : {},
    { for k, c in local.certificates : "_acme-challenge.${c.domain}." => google_dns_managed_zone.acme_challenge[k].name_servers if(c.domain == local.zone_domain || endswith("${c.domain}.", ".${var.zone.domain}")) && !endswith("${c.domain}.", ".${var.dns.domain}") && "${c.domain}." != var.dns.domain },
  )
}

resource "google_dns_managed_zone" "zone" {
  project     = google_project.dev.project_id
  name        = var.zone.zone
  dns_name    = var.zone.domain
  description = "${local.zone_domain}: written only by tacplus-dev/cloud's pipeline"
  labels      = { managed-by = "tacplus-dev-cloud" }
  dnssec_config {
    state = "on"
  }
  depends_on = [terraform_data.iam_ready]
  lifecycle {
    precondition {
      condition     = alltrue([for h in local.hostnames : endswith(h, ".${var.zone.domain}")])
      error_message = "A deployment's hostname is not in ${var.zone.domain}."
    }
    precondition {
      condition     = alltrue([for r in var.zone.records : !contains(keys(local.delegations), r.name) && !(contains(local.hostnames, r.name) && contains(["A", "CNAME"], r.type))])
      error_message = "A copied record is at a delegated name, or at a deployment's hostname, which point elsewhere."
    }
  }
}

# The records of the zone it replaces, as they are there.
resource "google_dns_record_set" "copied" {
  for_each     = local.copied
  project      = google_project.dev.project_id
  managed_zone = google_dns_managed_zone.zone.name
  name         = each.value.name
  type         = each.value.type
  ttl          = each.value.ttl
  rrdatas      = each.value.rrdatas
}

# Short-lived, so that a new address reaches the resolvers within minutes.
resource "google_dns_record_set" "gateway" {
  for_each     = local.hostnames
  project      = google_project.dev.project_id
  managed_zone = google_dns_managed_zone.zone.name
  name         = each.key
  type         = "A"
  ttl          = 300
  rrdatas      = [google_compute_global_address.gateway.address]
}

resource "google_dns_record_set" "delegation" {
  for_each     = local.delegations
  project      = google_project.dev.project_id
  managed_zone = google_dns_managed_zone.zone.name
  name         = each.key
  type         = "NS"
  ttl          = 300
  rrdatas      = each.value
}

# tac.plus's zone (#145, step 1 of the move to tac.plus; Jody, 2026-12-01), beside tacplus.dev's, which nothing here
# changes: empty but for the SOA and NS Cloud DNS writes until the hostnames move to it (step 2). Its name servers are
# what the registrar (GoDaddy) is given.
resource "google_dns_managed_zone" "tac_plus" {
  count       = var.tac_plus_zone == null ? 0 : 1
  project     = google_project.dev.project_id
  name        = var.tac_plus_zone.zone
  dns_name    = var.tac_plus_zone.domain
  description = "${trimsuffix(var.tac_plus_zone.domain, ".")}: written only by tacplus-dev/cloud's pipeline"
  visibility  = "public"
  labels      = { managed-by = "tacplus-dev-cloud" }
  dnssec_config {
    state = "on"
  }
  depends_on = [terraform_data.iam_ready]
}

# The site's records in tac.plus's zone (Jody, 2026-12-03: "tac.plus needs to work"): the apex and www to GitHub Pages,
# as tacplus.dev's zone has them. One record set each.
resource "google_dns_record_set" "tac_plus" {
  for_each     = var.tac_plus_zone == null ? {} : { for r in var.tac_plus_zone.records : "${r.name} ${r.type}" => r }
  project      = google_project.dev.project_id
  managed_zone = google_dns_managed_zone.tac_plus[0].name
  name         = each.value.name
  type         = each.value.type
  ttl          = each.value.ttl
  rrdatas      = each.value.rrdatas
}

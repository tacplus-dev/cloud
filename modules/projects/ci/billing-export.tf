# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# The billing export (#171, Jody 2026-12-11: both the standard and detailed exports are disabled). This stack owns
# the destination dataset; on activation Google creates and writes the standard export table. The account also
# bills projects outside tac.plus: hub-audit reads only our projects' rows through an authorized view in a dataset
# of its own. Its project-wide jobUser runs the query job and by itself reads no table.

resource "google_bigquery_dataset" "billing_export" {
  project                    = google_project.ci.project_id
  dataset_id                 = var.billing_export.dataset
  location                   = var.billing_export.location
  description                = "The billing account's standard usage cost export (tacplus-dev/cloud #171)"
  delete_contents_on_destroy = false
  # No table or partition expiration: Google cannot backfill deleted rows. No authoritative access blocks:
  # Google adds its export writer as a dataset owner after activation, and must keep it.
  lifecycle {
    prevent_destroy = true
  }
  depends_on = [terraform_data.iam_ready]
}

resource "google_bigquery_dataset" "billing_tacplus" {
  project                    = google_project.ci.project_id
  dataset_id                 = var.billing_export.view_dataset
  location                   = var.billing_export.location
  description                = "The authorized view of the tac.plus projects' costs alone (tacplus-dev/cloud #171)"
  delete_contents_on_destroy = false
  depends_on                 = [terraform_data.iam_ready]
}

locals {
  billing_export_query = <<-SQL
    SELECT
      project.id AS project_id,
      service.description AS service,
      sku.id AS sku_id,
      sku.description AS sku,
      usage_start_time,
      usage_end_time,
      cost,
      currency,
      (SELECT IFNULL(SUM(c.amount), 0) FROM UNNEST(credits) AS c) AS credits,
      cost_type,
      invoice.month AS invoice_month,
      export_time,
      location.region AS region,
      _PARTITIONTIME AS partition_time
    FROM `${google_bigquery_dataset.billing_export.project}.${google_bigquery_dataset.billing_export.dataset_id}.gcp_billing_export_v1_${replace(var.billing_account, "-", "_")}`
    WHERE project.id IN (${join(", ", [for p in sort(var.billing_export.projects) : "'${p}'"])})
  SQL
}

resource "google_bigquery_table" "tacplus_costs" {
  count               = var.billing_export.view_ready ? 1 : 0
  project             = google_bigquery_dataset.billing_tacplus.project
  dataset_id          = google_bigquery_dataset.billing_tacplus.dataset_id
  table_id            = var.billing_export.view
  deletion_protection = false
  view {
    use_legacy_sql = false
    query          = local.billing_export_query
  }
}

# One additive entry on the private dataset authorizes the view; the audit account has no grant there.
resource "google_bigquery_dataset_access" "tacplus_costs" {
  count      = var.billing_export.view_ready ? 1 : 0
  project    = google_bigquery_dataset.billing_export.project
  dataset_id = google_bigquery_dataset.billing_export.dataset_id
  view {
    project_id = google_bigquery_table.tacplus_costs[count.index].project
    dataset_id = google_bigquery_table.tacplus_costs[count.index].dataset_id
    table_id   = google_bigquery_table.tacplus_costs[count.index].table_id
  }
}

resource "google_bigquery_dataset_iam_member" "billing_reader" {
  project    = google_bigquery_dataset.billing_tacplus.project
  dataset_id = google_bigquery_dataset.billing_tacplus.dataset_id
  role       = "roles/bigquery.dataViewer"
  member     = local.hub_audit_member
  depends_on = [google_service_account.hub_audit]
}

resource "google_project_iam_member" "hub_audit_bigquery_jobs" {
  project    = google_project.ci.project_id
  role       = "roles/bigquery.jobUser"
  member     = local.hub_audit_member
  depends_on = [google_service_account.hub_audit]
}

# The billing administrator activates the standard export in the Console (#171, Jody 2026-12-12): the export's dataset
# picker needs the project and its datasets visible (resourcemanager.projects.get, bigquery.datasets.get). Jody
# authorized roles/bigquery.user on tacplus-ci for that account alone, given privately (GCP_BILLING_EXPORT_ADMINS).
# It lists datasets and runs jobs; it reads no table of billing_export (no dataViewer there), so other projects' rows
# stay private. Google adds the export's own writer on activation.
resource "google_project_iam_member" "billing_export_admins" {
  for_each   = toset(var.billing_export_admins)
  project    = google_project.ci.project_id
  role       = "roles/bigquery.user"
  member     = each.value
  depends_on = [terraform_data.iam_ready]
}

# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# The looper VMs (#108; tacplus-dev/roadmap decisions/looper-build-vms-2026-11-24.md): one looper+builder per
# project, outside the deployment cluster, each a zonal instance group of 0..1 spot arm64 VMs on stock
# Container-Optimized OS, started by one generic cloud-init (files/looper-vm-cloud-init.yaml and files/looper-vm.sh,
# the same for every project; the project, its image and its group are only metadata). Its boot disk is only a cache
# (point 3), kept while the VM is stopped (#134). No external address (NAT, as the runners), no SSH in any form: no key in its
# metadata, the project's blocked, no firewall rule targets it (the runners' one SSH rule is tagged runner-worker);
# break-glass is its logs (roles/logging.logWriter, google-logging-enabled) and its serial console.
#
# Each VM runs as its own account, looper-vm-<name>, keyless, which may: write logs; read the secret looper-model-token,
# and no other; sign with the reports' GitHub App key (looper_vm_app_key, github-apps.tf's local.app_signers, never the
# manager's); and stop its own VM through its own group alone (idle). The kicker (tacplus-dev/looper#241), the looper
# project's jobs of its environment kicker, may start the looper VMs' stopped VMs, or size a group with none to 1, on
# those groups alone (when its project has work: tacplus-dev/looper#339). Members are
# written out, not the accounts' computed ones, so that every plan, the first too, names who each grant is to.

locals {
  looper_vm_member = { for k, v in var.looper_vms : k => "serviceAccount:looper-vm-${k}@${google_project.ci.project_id}.iam.gserviceaccount.com" }
  # Each VM's group, by its resource name as IAM's conditions see it (and as the VM's metadata looper-group names it,
  # which its idle stop calls): the template cannot name the group, which names the template.
  looper_vm_group_prefix = "projects/${google_project.ci.project_id}/zones/${var.zone}/instanceGroupManagers/looper-vm-"
  looper_vm_group        = { for k, v in var.looper_vms : k => "${local.looper_vm_group_prefix}${k}" }
  # The repositories with a VM of their own: an org's shared VM works every other one (decision point 12).
  looper_vm_own = sort([for k, v in var.looper_vms : k if v.org == ""])
  # The kicker's jobs: tacplus-dev/looper's protected ref in its environment kicker, as local.app_signers names them.
  looper_vm_kicker = "${local.app_pool}/attribute.role/${local.apps.looper.project_id}:${local.apps.looper.ref}:true:kicker"
  # The plan (looper-dispatch plan, environment looper-plan) asks the same of a VM project before it plans its reports.
  looper_vm_plan = "${local.app_pool}/attribute.role/${local.apps.looper.project_id}:${local.apps.looper.ref}:true:looper-plan"
  # Who reads the model token: each looper VM's account, and each project machine's (#157, reserved-vms.tf).
  model_token_readers = concat([for k in sort(keys(var.looper_vms)) : local.looper_vm_member[k]], [for k in sort(keys(local.reserved_vm_project)) : local.reserved_vm_member[k]])
}

resource "google_service_account" "looper_vm" {
  for_each     = var.looper_vms
  project      = google_project.ci.project_id
  account_id   = "looper-vm-${each.key}"
  display_name = "Looper VM ${each.key} (tacplus-dev/cloud #108)"
  depends_on   = [terraform_data.iam_ready]
}

# Its container's logs and the journal reach Cloud Logging: with no SSH, the only window on the VM.
resource "google_project_iam_member" "looper_vm_log" {
  for_each   = var.looper_vms
  project    = google_project.ci.project_id
  role       = "roles/logging.logWriter"
  member     = local.looper_vm_member[each.key]
  depends_on = [google_service_account.looper_vm]
}

# The model token the looper VMs read: a static secret for now (decision point 11; later the cluster issues VMs
# tokens by their cloud identity). Made with no version: its value is never in this repository, a plan or the state.
# A version is added by one pipeline job alone (#108): tacplus-dev/looper's manual job looper-vm-secret, in its
# environment looper-vm-secret, copies the looper project's masked CLAUDE_CODE_OAUTH_TOKEN in, so no person handles
# it (Jody, 2026-11-24: "Yes pipeline").
resource "google_secret_manager_secret" "looper_model_token" {
  project   = google_project.ci.project_id
  secret_id = "looper-model-token"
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

# Authoritative: the looper VMs' accounts and the project machine's alone read it; a grant added by hand is drift.
resource "google_secret_manager_secret_iam_binding" "looper_model_token" {
  count      = length(local.model_token_readers) > 0 ? 1 : 0
  project    = google_project.ci.project_id
  secret_id  = google_secret_manager_secret.looper_model_token.secret_id
  role       = "roles/secretmanager.secretAccessor"
  members    = local.model_token_readers
  depends_on = [google_service_account.looper_vm, google_service_account.reserved_vm]
}

# The one adder (#108): the looper project's protected main, environment looper-vm-secret, federated through the
# loopers pool (the attribute role, as the app keys' signers). Authoritative: nobody else adds a version.
resource "google_secret_manager_secret_iam_binding" "looper_model_token_adder" {
  count      = length(local.model_token_readers) > 0 ? 1 : 0
  project    = google_project.ci.project_id
  secret_id  = google_secret_manager_secret.looper_model_token.secret_id
  role       = "roles/secretmanager.secretVersionAdder"
  members    = ["${local.app_pool}/attribute.role/${local.apps.looper.project_id}:${local.apps.looper.ref}:true:looper-vm-secret"]
  depends_on = [terraform_data.iam_ready]
}

# A resize of a looper VM's group, and nothing else: the get its caller reads the group with, and the update a resize
# is (instanceGroupManagers.resize needs compute.instanceGroupManagers.update alone, as do its stopInstances and
# startInstances, a reserved check machine's: reserved-vms.tf). Each grant of it is conditioned on the groups' names.
resource "google_project_iam_custom_role" "looper_vm_resizer" {
  project     = google_project.ci.project_id
  role_id     = "looperVmResizer"
  title       = "Looper VM group resizer"
  description = "Resizes a looper VM's or a reserved machine's instance group, or stops or starts its VM, conditioned on the group's name (tacplus-dev/cloud #108, #111)."
  permissions = ["compute.instanceGroupManagers.get", "compute.instanceGroupManagers.update"]
  depends_on  = [terraform_data.iam_ready]
}

# Idle, a VM has its own group stop it (files/looper-vm.sh post): its account's grant is on that group alone.
resource "google_project_iam_member" "looper_vm_self_stop" {
  for_each = var.looper_vms
  project  = google_project.ci.project_id
  role     = "projects/${google_project.ci.project_id}/roles/${google_project_iam_custom_role.looper_vm_resizer.role_id}"
  member   = local.looper_vm_member[each.key]
  condition {
    title       = "looper-vm-${each.key} only"
    description = "The VM's own instance group alone (tacplus-dev/cloud #108)"
    expression  = "resource.name == \"${local.looper_vm_group[each.key]}\""
  }
  depends_on = [google_service_account.looper_vm]
}

# The kicker starts a project's stopped VM, or sizes a group with none to 1, when it has work (tacplus-dev/looper#241,
# #339): on the looper VMs' groups alone.
resource "google_project_iam_member" "looper_vm_kicker" {
  count   = length(var.looper_vms) > 0 ? 1 : 0
  project = google_project.ci.project_id
  role    = "projects/${google_project.ci.project_id}/roles/${google_project_iam_custom_role.looper_vm_resizer.role_id}"
  member  = local.looper_vm_kicker
  condition {
    title       = "looper-vm groups only"
    description = "The looper VMs' instance groups alone (tacplus-dev/cloud #108, tacplus-dev/looper#241)"
    expression  = "resource.name.startsWith(\"${local.looper_vm_group_prefix}\")"
  }
}

# The plan starts the VM too, or reads it up, before it skips a VM project's reports (tacplus-dev/looper#241): without
# this its every look failed ("could not be read (Compute)") and the project's reports ran in the cluster instead.
resource "google_project_iam_member" "looper_vm_plan" {
  count   = length(var.looper_vms) > 0 ? 1 : 0
  project = google_project.ci.project_id
  role    = "projects/${google_project.ci.project_id}/roles/${google_project_iam_custom_role.looper_vm_resizer.role_id}"
  member  = local.looper_vm_plan
  condition {
    title       = "looper-vm groups only"
    description = "The looper VMs' instance groups alone (tacplus-dev/cloud #108, tacplus-dev/looper#241)"
    expression  = "resource.name.startsWith(\"${local.looper_vm_group_prefix}\")"
  }
}

# The VMs' diagnosis, read only (hub, 2026-11-25; no gcloud on a Mac and no SSH): the plan's identity, in
# tacplus-dev/looper's manual job looper-vm-diagnose, reads a looper VM's serial console (those instances alone) and
# the project's logs (the VM's container logs through google-logging-enabled), nothing it can change.
resource "google_project_iam_custom_role" "looper_vm_console" {
  count       = length(var.looper_vms) > 0 ? 1 : 0
  project     = google_project.ci.project_id
  role_id     = "looperVmConsole"
  title       = "Looper VM console reader"
  description = "Reads a looper VM's serial console (tacplus-dev/cloud #108)."
  permissions = ["compute.instances.getSerialPortOutput", "compute.instances.get"]
  depends_on  = [terraform_data.iam_ready]
}

resource "google_project_iam_member" "looper_vm_console" {
  count   = length(var.looper_vms) > 0 ? 1 : 0
  project = google_project.ci.project_id
  role    = google_project_iam_custom_role.looper_vm_console[0].id
  member  = local.looper_vm_plan
  condition {
    title       = "looper-vm instances only"
    description = "The looper VMs' instances alone (tacplus-dev/cloud #108)"
    expression  = "resource.name.startsWith(\"projects/${google_project.ci.project_id}/zones/${var.zone}/instances/looper-vm-\")"
  }
  depends_on = [terraform_data.iam_ready]
}

resource "google_project_iam_member" "looper_vm_logs" {
  count      = length(var.looper_vms) > 0 ? 1 : 0
  project    = google_project.ci.project_id
  role       = "roles/logging.viewer"
  member     = local.looper_vm_plan
  depends_on = [terraform_data.iam_ready]
}

# And its monitoring, read only (#127): the job's CPULOAD lines, each looper VM's CPU and memory over time.
resource "google_project_iam_member" "looper_vm_monitoring" {
  count      = length(var.looper_vms) > 0 ? 1 : 0
  project    = google_project.ci.project_id
  role       = "roles/monitoring.viewer"
  member     = local.looper_vm_plan
  depends_on = [terraform_data.iam_ready]
}

resource "google_compute_instance_template" "looper_vm" {
  for_each     = var.looper_vms
  project      = google_project.ci.project_id
  name_prefix  = "looper-vm-${each.key}-"
  machine_type = each.value.machine_type
  region       = var.region
  tags         = ["looper-vm"]
  labels       = { managed-by = "tacplus-dev-cloud", looper-vm = each.key }

  # C4A has no pd-* disk: Hyperdisk Balanced. The boot disk is the cache too, kept while the VM is stopped, deleted with
  # the VM.
  disk {
    source_image = var.looper_vm_os_image
    disk_size_gb = each.value.disk_gb
    disk_type    = "hyperdisk-balanced"
    boot         = true
    auto_delete  = true
  }

  network_interface {
    subnetwork = google_compute_subnetwork.runners.id
  }

  service_account {
    email  = google_service_account.looper_vm[each.key].email
    scopes = ["cloud-platform"]
  }

  # A reclaimed spot VM stops (STOP, the only action a group admits), and its group, while at 1, recreates it (the
  # default repair: unlike the runner pools', nobody else deletes it). The container has about 30 s from the
  # preemption's shutdown to push its checkpoints (files/looper-vm-cloud-init.yaml).
  scheduling {
    provisioning_model          = each.value.spot ? "SPOT" : "STANDARD"
    preemptible                 = each.value.spot
    automatic_restart           = !each.value.spot
    on_host_maintenance         = "TERMINATE"
    instance_termination_action = each.value.spot ? "STOP" : null
  }

  # Stock Container-Optimized OS (point 10): cloud-init from user-data, the OS's own Docker, no OS update (the image
  # changes only with its pin). Its project and image are metadata, no secret: a ghcr.io image by its path under the
  # ghcr.io cache (ghcr-cache.tf, #134), which looper-ghcr-mirror names to the container for its builds' images. No
  # SSH: no ssh-keys, and the project's keys blocked.
  metadata = {
    user-data              = templatefile("${path.module}/files/looper-vm-cloud-init.yaml", { script = file("${path.module}/files/looper-vm.sh") })
    looper-repo            = each.value.org == "" ? each.key : ""
    looper-org             = each.value.org
    looper-except          = each.value.org == "" ? "" : join(",", local.looper_vm_own)
    looper-image           = local.vm_images[each.value.image]
    looper-ghcr-mirror     = local.ghcr_mirror
    looper-group           = local.looper_vm_group[each.key]
    google-logging-enabled = "true"
    cos-update-strategy    = "update_disabled"
    block-project-ssh-keys = "true"
  }

  lifecycle {
    create_before_destroy = true
  }
  # Its image is pulled through the ghcr.io cache: the VM it starts may read it.
  depends_on = [google_artifact_registry_repository_iam_binding.ghcr]
}

# 0..1 running, started by the kicker (startInstances; a group with no VM yet, resize to 1: tacplus-dev/looper#339)
# and stopped by the VM itself (idle, stopInstances), never sized by a plan; as a check machine's (reserved-vms.tf), its
# stopped VM, a standby the group keeps (manual: only those calls start or stop it), is its cache between starts, its
# images and modules kept. A re-pin refreshes a running VM's metadata in place: the script reads looper-image again at
# its next run; a stopped VM is refreshed when it is started. A change metadata cannot carry (its OS image, machine
# type or disk) still replaces it. Before #134 an idle VM sized its group to 0, which deleted the VM and its boot disk,
# and each re-pin replaced it: every start was cold, its images and modules fetched again through the NAT (35 VMs and
# 327.8 GiB in a day, the audit of 11-29/30). No instance_lifecycle_policy: a VM its group did not stop (a spot VM
# reclaimed) is repaired while the group is at 1.
resource "google_compute_instance_group_manager" "looper_vm" {
  for_each            = var.looper_vms
  project             = google_project.ci.project_id
  name                = "looper-vm-${each.key}"
  zone                = var.zone
  base_instance_name  = "looper-vm-${each.key}"
  target_size         = 0
  target_stopped_size = 0
  standby_policy {
    mode = "MANUAL"
  }
  version {
    instance_template = google_compute_instance_template.looper_vm[each.key].self_link_unique
  }
  update_policy {
    type                           = "PROACTIVE"
    minimal_action                 = "REFRESH"
    most_disruptive_allowed_action = "REPLACE"
    max_surge_fixed                = 0
    max_unavailable_fixed          = 1
  }
  lifecycle {
    ignore_changes = [target_size, target_stopped_size]
  }
}

# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0

variable "project_id" {
  description = "The ci project's ID."
  type        = string
}

variable "name" {
  description = "The ci project's display name."
  type        = string
}

variable "folder" {
  description = "The folder the project is in (folders/N)."
  type        = string
}

variable "billing_account" {
  description = "The billing account the project is linked to (the bootstrap project's)."
  type        = string
}

variable "billing_export" {
  description = "The standard usage cost export (#171, billing-export.tf): Google's destination dataset and the authorized view in view_dataset in the same region. Only rows of projects are visible to hub-audit. view_ready is true once Google has created the export table."
  type = object({
    dataset      = string
    view_dataset = string
    view         = string
    location     = string
    view_ready   = bool
    projects     = list(string)
  })
  validation {
    condition     = var.billing_export.location == var.region
    error_message = "The billing export must be in the region the host's gcp.resourceLocations admits (#171)."
  }
  validation {
    condition     = length(var.billing_export.projects) > 0 && alltrue([for p in var.billing_export.projects : can(regex("^tacplus-[a-z0-9-]+$", p))])
    error_message = "The billing view needs at least one project, each a tacplus- project ID (#171)."
  }
}

variable "region" {
  description = "The region of every regional resource."
  type        = string
}

variable "zone" {
  description = "The zone of the looper VMs' and the reserved machines' instance groups (one that has C4A, arm64)."
  type        = string
}

variable "subnet_cidr" {
  description = "The subnet of the network runners, the looper VMs' and the reserved machines'."
  type        = string
}

variable "build_cache" {
  description = "The build cache (decisions/builds-in-containers-2026-11-03.md): a bucket <project>-<name> and a Docker registry <name>, an entry deleted once unused for days; written and read by the service account account_id only, which only the jobs of gitlab_project become, through the Workload Identity Federation pool wif_pool and its provider wif_provider for gitlab.com."
  type = object({
    name           = string
    days           = number
    gitlab_project = string
    account_id     = string
    wif_pool       = string
    wif_provider   = string
  })
}

variable "github_apps" {
  description = "The GitHub Apps' keys (modules/settings github_apps): the key ring key_ring, the workload identity pool wif_pool, the namespace's provider (namespace: its GitLab ID and provider ID) and the looper project's (looper: its GitLab project ID, the ref its signers run on and its provider ID); pools, other projects' workload identity pools by name (projects/N/locations/global/workloadIdentityPools/P), whose providers map attribute.project_path; per key, import (an import job, and the importers' bindings), namespace (the namespace's protected refs sign), environments (the looper project's environments that sign), accounts (by account ID, an account here that signs, which only gitlab_project's jobs federated through pool may become) and projects (GitLab projects whose jobs, federated through pool, sign as themselves)."
  type = object({
    key_ring  = string
    wif_pool  = string
    namespace = object({ id = string, wif_provider = string })
    looper    = object({ project_id = string, ref = string, wif_provider = string })
    pools     = optional(map(string), {})
    keys = map(object({
      import       = bool
      namespace    = bool
      environments = list(string)
      accounts     = optional(map(object({ pool = string, gitlab_project = string })), {})
      projects     = optional(list(object({ pool = string, gitlab_project = string })), [])
    }))
  })
  validation {
    condition     = can(regex("^[0-9]+$", var.github_apps.namespace.id)) && can(regex("^[0-9]+$", var.github_apps.looper.project_id)) && alltrue([for k in values(var.github_apps.keys) : alltrue([for e in k.environments : can(regex("^[a-z0-9][a-z0-9-]*$", e))])])
    error_message = "The namespace and the looper project are GitLab's numeric IDs, and an environment is a GitLab environment's name."
  }
  validation {
    condition     = alltrue(flatten([for k in values(var.github_apps.keys) : [for s in concat(values(k.accounts), k.projects) : contains(keys(var.github_apps.pools), s.pool) && can(regex("^projects/[0-9]+/locations/global/workloadIdentityPools/[a-z0-9-]+$", var.github_apps.pools[s.pool])) && can(regex("^[a-z0-9][a-z0-9._-]*(/[a-z0-9][a-z0-9._-]*)+$", s.gitlab_project))]])) && alltrue([for id in flatten([for k in values(var.github_apps.keys) : keys(k.accounts)]) : can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", id))])
    error_message = "An account's or a project's pool is not one of pools, a pool's resource name, or its GitLab project not a project's path; or an account ID is not a service account's."
  }
  validation {
    condition     = length(flatten([for k in values(var.github_apps.keys) : keys(k.accounts)])) == length(distinct(flatten([for k in values(var.github_apps.keys) : keys(k.accounts)])))
    error_message = "Two keys have the same account: an account signs for one key."
  }
  validation {
    condition     = !contains(try(var.github_apps.keys["tacplus-manager"].environments, []), "looper-report")
    error_message = "tacplus-manager never signs for looper-report: a report's code runs in its job, and would mint the bypass of main's ruleset (tacplus-dev/looper#90)."
  }
}

variable "kms_key_importers" {
  description = "Who imports the apps' keys (github-apps.tf): roles/cloudkms.importer on each import job and the versions-create permission on each key with one. Members as IAM writes them (user:, group:, serviceAccount:), of a domain the host organization's iam.allowedPolicyMemberDomains admits. Empty: nobody."
  type        = list(string)
  default     = []
  validation {
    condition     = alltrue([for m in var.kms_key_importers : can(regex("^(user|group|serviceAccount):[^@]+@[^@]+$", m))])
    error_message = "An importer is user:, group: or serviceAccount: and an email."
  }
}

variable "admiral" {
  description = "The Admiral's credentials (admiral.tf, #84): its account's ID, here; the workload identity pool (projects/N/locations/global/workloadIdentityPools/P) whose provider admits its fleet kernel's issuer, and its subject there (its SPIFFE ID), which alone becomes it; key, the github_apps key it alone signs with; and secret, the ID of the secret it alone reads. Null: none."
  type = object({
    account_id = string
    pool       = string
    subject    = string
    key        = string
    secret     = string
  })
  default = null
  validation {
    condition     = var.admiral == null ? true : (can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", var.admiral.account_id)) && can(regex("^projects/[0-9]+/locations/global/workloadIdentityPools/[a-z0-9-]+$", var.admiral.pool)) && can(regex("^spiffe://[a-z0-9.-]+(/[A-Za-z0-9._-]+)+$", var.admiral.subject)) && contains(keys(var.github_apps.keys), var.admiral.key) && can(regex("^[A-Za-z0-9_-]{1,255}$", var.admiral.secret)))
    error_message = "The Admiral's account ID is not a service account's, its pool not a pool's resource name, its subject not a SPIFFE ID, its key not one of github_apps' keys, or its secret not a secret's ID."
  }
}

variable "releases" {
  description = "The release registry (releases.tf, #115): a Docker repository named repository in location (the region: #120), with no cleanup policy, which only the service account account_id writes, and only the jobs of gitlab_project on its protected main, in its GitLab environment environment, become it, through the build cache's pool (build_cache.wif_pool) and a provider of its own, wif_provider, and its protected tags in that environment through another, tags_wif_provider (#148); readers, the members (serviceAccount:, written out) who alone read it, each deployment's that copies the releases into its own registry. Null: none."
  type = object({
    repository        = string
    location          = string
    account_id        = string
    gitlab_project    = string
    environment       = string
    wif_provider      = string
    tags_wif_provider = string
    readers           = list(string)
  })
  default = null
  validation {
    condition     = var.releases == null ? true : (can(regex("^[a-z][a-z0-9-]{0,62}$", var.releases.repository)) && can(regex("^[a-z][a-z0-9-]*$", var.releases.location)) && can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", var.releases.account_id)) && can(regex("^[a-z0-9][a-z0-9._-]*(/[a-z0-9][a-z0-9._-]*)+$", var.releases.gitlab_project)) && can(regex("^[A-Za-z0-9_-]+$", var.releases.environment)) && can(regex("^[a-z0-9-]{4,32}$", var.releases.wif_provider)) && can(regex("^[a-z0-9-]{4,32}$", var.releases.tags_wif_provider)) && var.releases.tags_wif_provider != var.releases.wif_provider)
    error_message = "The release registry's repository, location, account ID, GitLab project, environment or providers are not of their form, or its tags' provider is its main's."
  }
  validation {
    condition     = var.releases == null ? true : alltrue([for m in var.releases.readers : can(regex("^serviceAccount:[a-z][a-z0-9-]{4,28}[a-z0-9]@[a-z][a-z0-9-]+\\.iam\\.gserviceaccount\\.com$", m))])
    error_message = "A release reader is not a service account (serviceAccount:<id>@<project>.iam.gserviceaccount.com): only a deployment's account copies the releases."
  }
  # The host's gcp.resourceLocations (in:us-central1-locations, README) admits the region alone: the multi-region us
  # failed apply:ci (#120).
  validation {
    condition     = var.releases == null ? true : var.releases.location == var.region
    error_message = "The release registry is not in the region: the host organization's gcp.resourceLocations admits no other location (#120)."
  }
}

variable "ghcr_cache" {
  description = "The pull-through cache of ghcr.io (ghcr-cache.tf, #134): an Artifact Registry remote repository named repository in the region, whose cached versions are deleted days after they were fetched, read by the looper VMs' and the reserved machines' accounts alone, which pull their ghcr.io images through it. Null: none, and they pull from ghcr.io, through the NAT."
  type = object({
    repository = string
    days       = number
  })
  default = null
  validation {
    condition     = var.ghcr_cache == null ? true : can(regex("^[a-z][a-z0-9-]{0,62}$", var.ghcr_cache.repository)) && var.ghcr_cache.days >= 1 && floor(var.ghcr_cache.days) == var.ghcr_cache.days
    error_message = "The ghcr.io cache's repository is not a repository's ID, or its days not a whole number of 1 or more."
  }
}

variable "admiral_secret_adders" {
  description = "Who adds the Admiral's secret's versions by hand (admiral.tf): secretVersionAdder on it, which adds versions and reads none. Members as IAM writes them (user:, group:, serviceAccount:), of a domain the host organization's iam.allowedPolicyMemberDomains admits. Empty: nobody."
  type        = list(string)
  default     = []
  validation {
    condition     = alltrue([for m in var.admiral_secret_adders : can(regex("^(user|group|serviceAccount):[^@]+@[^@]+$", m))])
    error_message = "An adder is user:, group: or serviceAccount: and an email."
  }
}

variable "billing_export_admins" {
  description = "Who activates the standard billing export in the Console (billing-export.tf, #171): roles/bigquery.user on the project, so the export's dataset picker lists billing_export; it reads no table of it. Members as IAM writes them (user:, group:, serviceAccount:), of a domain the host organization's iam.allowedPolicyMemberDomains admits. Empty: nobody."
  type        = list(string)
  default     = []
  validation {
    condition     = alltrue([for m in var.billing_export_admins : can(regex("^(user|group|serviceAccount):[^@]+@[^@]+$", m))])
    error_message = "A billing export admin is user:, group: or serviceAccount: and an email."
  }
}

variable "hub_audit" {
  description = "The audit job's account (#77, hub-audit.tf): its account ID, here; the projects it reads and its roles on each, read roles only; the workload identity pool (projects/N/locations/global/workloadIdentityPools/P, whose provider maps attribute.project_path) and the GitLab project whose jobs alone become it; and autoscaler_log (#85), whether it reads the cluster autoscaler's log: the view hub-audit-autoscaler on each project's _Default bucket and roles/logging.viewAccessor on that view alone, false (none) until the host grants the pipeline roles/logging.configWriter, which the views need."
  type = object({
    account_id     = string
    projects       = list(string)
    roles          = list(string)
    pool           = string
    gitlab_project = string
    autoscaler_log = optional(bool, false)
  })
  validation {
    condition     = alltrue([for r in var.hub_audit.roles : contains(["roles/compute.viewer", "roles/container.viewer", "roles/monitoring.viewer", "roles/serviceusage.serviceUsageConsumer", "roles/secretmanager.viewer", "roles/cloudquotas.viewer"], r)])
    error_message = "hub-audit reads only: its roles are compute, container, monitoring, secretmanager and cloudquotas viewer and serviceusage.serviceUsageConsumer (ci/policy.sh refuses any other in a plan too)."
  }
  validation {
    condition     = can(regex("^projects/[0-9]+/locations/global/workloadIdentityPools/[a-z0-9-]+$", var.hub_audit.pool)) && can(regex("^[a-z0-9][a-z0-9._-]*(/[a-z0-9][a-z0-9._-]*)+$", var.hub_audit.gitlab_project))
    error_message = "hub-audit's pool is not a pool's resource name, or its GitLab project not a project's path."
  }
}

variable "looper_vms" {
  description = "The looper VMs (looper-vms.tf, #108; decisions/looper-build-vms-2026-11-24.md), by tacplus-dev repository name, or with org set an org's shared VM (decision point 12) by any name: each a zonal instance group of 0..1 arm64 VMs on looper_vm_os_image, machine_type (C4A) with a disk_gb Hyperdisk Balanced boot disk (its cache), spot or not, running image (the looper-vm image, by digest; empty: the VM runs nothing), as an account of its own, looper-vm-<name>. A shared VM works every org repository but those with a VM of their own (the entries with no org)."
  type = map(object({
    machine_type = string
    disk_gb      = number
    spot         = bool
    image        = string
    org          = optional(string, "")
  }))
  default = {}
  validation {
    condition     = alltrue([for k, v in var.looper_vms : can(regex("^[a-z][a-z0-9-]{0,18}[a-z0-9]$", k)) && can(regex("^c4a-", v.machine_type)) && v.disk_gb >= 10 && floor(v.disk_gb) == v.disk_gb && (v.image == "" || can(regex("^[^[:space:]@]+@sha256:[0-9a-f]{64}$", v.image))) && (v.org == "" || can(regex("^[A-Za-z0-9][A-Za-z0-9._-]*$", v.org)))])
    error_message = "A looper VM is named by its repository (lowercase, 2 to 20 characters: looper-vm-<name> is its account's ID), is a C4A machine (arm64, Hyperdisk Balanced), has a whole disk of 10 GB or more, runs an image by digest, or none (\"\"), and names an org (a shared VM) or none."
  }
}

variable "looper_vm_os_image" {
  description = "The looper VMs' boot image: stock Container-Optimized OS for arm64, by name (never a family)."
  type        = string
  validation {
    condition     = can(regex("^projects/cos-cloud/global/images/cos-arm64-[0-9]+-[0-9]+-[0-9]+-[0-9]+$", var.looper_vm_os_image))
    error_message = "The looper VMs boot Container-Optimized OS for arm64 pinned by its image name (projects/cos-cloud/global/images/cos-arm64-<milestone>-<build>), never a family."
  }
}

variable "looper_vm_app_key" {
  description = "The GitHub App key (github_apps' keys) each looper VM's account signs with: the reports' (tacplus-looper), never the manager's."
  type        = string
  default     = "tacplus-looper"
  validation {
    condition     = (length(var.looper_vms) == 0 || contains(keys(var.github_apps.keys), var.looper_vm_app_key)) && var.looper_vm_app_key != "tacplus-manager"
    error_message = "The looper VMs' key is not one of github_apps' keys (with looper VMs), or is tacplus-manager: a looper VM's code runs on its VM, and would mint the bypass of main's ruleset (tacplus-dev/looper#90)."
  }
}

variable "reserved_vms" {
  description = "The reserved machines (reserved-vms.tf, #111; tacplus-dev/roadmap decisions/agentic-dev-flow-2026-11-25.md), by name: each a zonal instance group of one on-demand arm64 VM on looper_vm_os_image, machine_type (C4A, its disk_gb boot disk Hyperdisk Balanced, or T2A, pd-balanced: its own cache), running image (the looper image, by digest) in its role, check (the rolling check of main: looper-vm check, its builds through the container socket; its group 0..1, its VM stopped while idle and started by the merger's machine) or merger (looper-vm merger, no container socket: it runs no project code; the one always-on machine, at 1 while it has an image, and the check machines' orchestrator) or project (#157: looper-vm project, the org's project looper and the hub, with the socket; always on, at 1 while it has an image; its cache a persistent data disk of data_gb, made while it has an image, which outlives the VM), for the tacplus-dev repository repo or every repository of the org org (an org's check, every one but those with a check of their own), as an account of its own, <name>, which writes logs and signs with key alone: its GitHub App's, app_id and installation_id its IDs. The checks share one key; a merger's key has no other signer but while it is tacplus-manager (the identity that merges today, until tacplus-merger exists), or the project machine's."
  type = map(object({
    role            = string
    repo            = optional(string, "")
    org             = optional(string, "")
    machine_type    = string
    disk_gb         = number
    data_gb         = optional(number, 0)
    image           = string
    key             = string
    app_id          = optional(string, "")
    installation_id = optional(string, "")
  }))
  default = {}
  validation {
    condition     = alltrue([for k, v in var.reserved_vms : can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", k)) && contains(["check", "merger", "project"], v.role) && ((v.repo == "") != (v.org == "")) && (v.role != "project" || v.org != "") && (v.role == "project" ? v.data_gb >= 10 && floor(v.data_gb) == v.data_gb : v.data_gb == 0) && (v.repo == "" || can(regex("^[a-z0-9][a-z0-9._-]*$", v.repo))) && (v.org == "" || can(regex("^[A-Za-z0-9][A-Za-z0-9._-]*$", v.org))) && can(regex("^(c4a|t2a)-", v.machine_type)) && v.disk_gb >= 10 && floor(v.disk_gb) == v.disk_gb && (v.image == "" || can(regex("^[^[:space:]@]+@sha256:[0-9a-f]{64}$", v.image))) && (v.image == "" || (can(regex("^[0-9]+$", v.app_id)) && can(regex("^[0-9]+$", v.installation_id))))])
    error_message = "A reserved machine is named as an account (6 to 30 characters: <name> is its account's ID), is a check, a merger or a project machine, serves a repository or an org (one of them; a project machine an org), has a whole data disk of 10 GB or more if it is a project machine and none otherwise, is a C4A or T2A machine (arm64), has a whole disk of 10 GB or more, and runs an image by digest, or none (\"\"); with an image, its app's IDs are GitHub's numbers."
  }
  # Its key is never the reports' (looper_vm_app_key, which model-written code signs with: the panel's finding 5). The
  # checks share one, the login the merger's gate trusts. A merger's own key (tacplus-merger), the one that accepts and
  # merges, is signed by no job, account or other machine, and never a check's; until it exists the merger signs as
  # tacplus-manager, the identity that merges today, beside the managers' jobs (the hub, for Jody, 2026-11-25: no new
  # App to go live), and so may the checks, whose builds cannot reach their machine's metadata server.
  # Relaxed, deliberately, for the project machine alone (#157; Jody, 2026-12-02, decisions/project-looper-2026-12-02.md:
  # "Yes. Reuse for now. We have no time for days"): it runs model-written code and signs with the merger's key, the
  # bypass of every main's ruleset, as the project looper is the only committer, straight to main, with no gate in front
  # of it for now. A dedicated identity replaces it when the gate returns for the release. It is never the reports' key.
  validation {
    condition     = alltrue([for k, v in var.reserved_vms : contains(keys(var.github_apps.keys), v.key) && v.key != var.looper_vm_app_key && (v.role != "merger" || v.key == "tacplus-manager" || (length(var.github_apps.keys[v.key].environments) == 0 && !var.github_apps.keys[v.key].namespace && length(var.github_apps.keys[v.key].accounts) == 0 && length(var.github_apps.keys[v.key].projects) == 0 && length([for o, w in var.reserved_vms : o if w.key == v.key && w.role != "project"]) == 1))]) && length(distinct([for k, v in var.reserved_vms : v.key if v.role == "check"])) <= 1
    error_message = "A reserved machine's key is not one of github_apps' keys or is the reports' (looper_vm_app_key); the checks' keys differ; or a merger's key, not tacplus-manager, is signed by something else too (a job, an account, a project, another machine but the project machine)."
  }
}

variable "crates_cache" {
  description = "The crates.io caching proxy (crates-cache.tf, #136; modules/crates-cache): its nginx image by digest, the days a crate stays in its bucket, and its most instances. Null: none, and the builds fetch crates from crates.io, through the NAT."
  type = object({
    image         = string
    days          = number
    max_instances = number
  })
  default = null
}

variable "package_caches" {
  description = "The Go and Maven caches (package-caches.tf, #134): Artifact Registry remote repositories named go (of proxy.golang.org) and maven (of Maven Central) in the region, whose cached versions are deleted days after they were fetched, read by the account package-reader, whose tokens the looper VMs' and the reserved machines' accounts mint for their builds. Null: none, and the builds fetch from the internet, through the NAT."
  type = object({
    go         = string
    maven      = string
    days       = number
    namespaces = optional(list(string), [])
  })
  default = null
  validation {
    condition     = var.package_caches == null ? true : alltrue([for r in [var.package_caches.go, var.package_caches.maven] : can(regex("^[a-z][a-z0-9-]{0,62}$", r))]) && var.package_caches.go != var.package_caches.maven && var.package_caches.days >= 1 && floor(var.package_caches.days) == var.package_caches.days && alltrue([for n in var.package_caches.namespaces : can(regex("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", n))])
    error_message = "The Go and Maven caches' repositories are not two repositories' IDs, their days not a whole number of 1 or more, or a namespace not a namespace's name."
  }
}

variable "quota_contact" {
  description = "Who Google asks about an increase of the pools' quotas (#88): an email of the host's directory with quota update permission on the project. Null: none, and ci/policy.sh refuses the plan, as Google refuses an increase without one."
  type        = string
  default     = null
  validation {
    condition     = var.quota_contact == null || can(regex("^[^@:\\s]+@[^@\\s]+$", var.quota_contact))
    error_message = "The quota contact is an email."
  }
}

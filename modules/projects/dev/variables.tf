# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0

variable "project_id" {
  description = "The dev project's ID."
  type        = string
}

variable "name" {
  description = "The dev project's display name."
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

variable "region" {
  description = "The region of every regional resource."
  type        = string
}

variable "cluster" {
  description = "The dev GKE cluster: its name and zone, its release channel, its nodes' disk, and its three node pools (arm64, Axion C4A): normal, a fixed number of on-demand nodes; spot, the build pool, from 0 to max_nodes in all the region's zones that offer its machine type; and looper, the looper runs' overflow, on demand, from 0 to max_nodes in the cluster's zone."
  type = object({
    name            = string
    zone            = string
    release_channel = string
    disk_gb         = number
    normal = object({
      machine_type = string
      nodes        = number
    })
    spot = object({
      machine_type = string
      max_nodes    = number
    })
    looper = object({
      machine_type = string
      max_nodes    = number
    })
  })
  validation {
    condition     = startswith(var.cluster.normal.machine_type, "c4a-") && startswith(var.cluster.spot.machine_type, "c4a-") && startswith(var.cluster.looper.machine_type, "c4a-")
    error_message = "The node pools are Axion (c4a-*): arm64."
  }
  validation {
    condition     = var.cluster.normal.nodes >= 1 && var.cluster.spot.max_nodes >= 1 && var.cluster.looper.max_nodes >= 1
    error_message = "The normal pool has a node, and the spot and looper pools can grow to one."
  }
}

variable "network" {
  description = "The dev network's ranges: nodes, pods, services, the control plane."
  type = object({
    nodes         = string
    pods          = string
    services      = string
    control_plane = string
  })
}

variable "dns" {
  description = "The DNS zone for dev hostnames: its zone name and domain (with the trailing dot)."
  type = object({
    zone   = string
    domain = string
  })
}

variable "zone" {
  description = "The domain's own zone (tacplus.dev), written only by this pipeline (#13): its zone name, its domain (with the trailing dot) and the records copied from the zone it replaces (names with the trailing dot, rrdatas as Cloud DNS writes them). The deployments' hostnames, to the gateway's address, and the delegations of the dev zone and the challenge zones are added to them."
  type = object({
    zone   = string
    domain = string
    records = list(object({
      name    = string
      type    = string
      ttl     = number
      rrdatas = list(string)
    }))
  })
  validation {
    condition     = alltrue([for r in var.zone.records : (r.name == var.zone.domain || endswith(r.name, ".${var.zone.domain}")) && r.type != "SOA" && !(r.type == "NS" && r.name == var.zone.domain)])
    error_message = "A copied record is outside the zone's domain, or is its SOA or its own NS: Cloud DNS writes those."
  }
  validation {
    condition     = length(distinct([for r in var.zone.records : "${r.name} ${r.type}"])) == length(var.zone.records)
    error_message = "Two copied records have the same name and type: one record set each."
  }
}

variable "tac_plus_zone" {
  description = "tac.plus's zone (#145, step 1 of the move to tac.plus), beside tacplus.dev's (zone), written only by this pipeline: its zone name and its domain (with the trailing dot). It holds only what Cloud DNS writes (SOA, NS) until the hostnames move to it; its name servers are what the registrar is given. Null: none."
  type = object({
    zone   = string
    domain = string

    # The site's records in it (the move's first hostnames: the site, GitHub Pages), each one record set.
    records = optional(list(object({
      name    = string
      type    = string
      ttl     = number
      rrdatas = list(string)
    })), [])
  })
  default = null
  validation {
    condition     = var.tac_plus_zone == null ? true : alltrue([for r in var.tac_plus_zone.records : r.name == var.tac_plus_zone.domain || endswith(r.name, ".${var.tac_plus_zone.domain}")])
    error_message = "A record of tac_plus_zone is not in its domain."
  }
}

variable "cluster_pipeline" {
  description = "The cluster pipeline's identity: its service account's ID, the GitLab project it federates (protected main only), the pool and provider names, and the name of its Docker registry (cluster-pipeline.tf), which it alone writes and the nodes read."
  type = object({
    account_id     = string
    gitlab_project = string
    pool           = string
    provider       = string
    registry       = string
  })
}

variable "ghcr_cache" {
  description = "The pull-through cache of ghcr.io (ghcr-cache.tf, #134): an Artifact Registry remote repository named repository in the region, whose cached versions are deleted days after they were fetched, read by the nodes' account alone. Null: none."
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

variable "deployments" {
  description = "The deployments whose pipelines own their certificates: each one's GitLab project (protected main only), GitLab environment, certificate domain, its hostnames (in the zone, behind the gateway's address), and its identity's service account ID and provider name; optionally its images (deploy.tf): its deploy registry's name, its build bucket's name (after the project ID), the service account ID its Cloud Build builds run as and the days the bucket keeps an object; and its environment accounts (deploy.tf): by GitLab environment, the service account ID only its project's jobs in that environment, on protected main, may become; and, by environment of those accounts, its certificate's domain (certificates.tf: the secrets tls-<environment> and acme-account-<environment> and a challenge zone of its own, the account's alone) and the IDs of the secrets the account and the deployment's identity alone add versions to and read (deploy.tf); and its init_secrets (fleet-secrets.tf): the GitLab environment of its init-secrets job and the service account ID only its project's jobs in that environment, on protected main, may become, which adds the versions of its fleet secrets, and the tenants whose admin credential fleet-admin-cred-<tenant>-<deployment> the job adds; and google_signin (google-signin.tf): whether it has a Google sign-in client secret, google-signin-<deployment>, which its identity alone reads."
  type = map(object({
    gitlab_project = string
    environment    = string
    domain         = string
    hostnames      = list(string)
    account_id     = string
    wif_provider   = string
    images = optional(object({
      registry   = string
      bucket     = string
      account_id = string
      days       = number
    }))
    environment_accounts     = optional(map(string), {})
    environment_certificates = optional(map(string), {})
    environment_secrets      = optional(map(list(string)), {})
    init_secrets = optional(object({
      environment = string
      account_id  = string
      tenants     = optional(list(string), [])
    }))
    google_signin = optional(bool, false)
  }))
  default = {}
  validation {
    condition     = length(distinct([for d in values(var.deployments) : d.environment])) == length(var.deployments) && length(distinct([for d in values(var.deployments) : d.domain])) == length(var.deployments)
    error_message = "Each deployment has an environment and a domain of its own: its ACME account and its challenge zone are its pipeline's alone."
  }
  validation {
    condition     = length(flatten([for d in values(var.deployments) : concat([d.account_id], d.images == null ? [] : [d.images.account_id], values(d.environment_accounts), d.init_secrets == null ? [] : [d.init_secrets.account_id])])) == length(distinct(flatten([for d in values(var.deployments) : concat([d.account_id], d.images == null ? [] : [d.images.account_id], values(d.environment_accounts), d.init_secrets == null ? [] : [d.init_secrets.account_id])])))
    error_message = "A deployment's identity, its builds' account, its environment accounts and its init-secrets account are each an account of its own."
  }
  validation {
    condition     = alltrue([for d in values(var.deployments) : d.init_secrets == null || !contains(concat([d.environment], keys(d.environment_accounts)), try(d.init_secrets.environment, ""))])
    error_message = "A deployment's init-secrets job has a GitLab environment of its own: no other of its jobs becomes its account."
  }
  validation {
    condition = alltrue(flatten([for k, d in var.deployments : [
      for t in try(d.init_secrets.tenants, []) : can(regex("^[a-z][a-z0-9-]*$", t)) && length("fleet-admin-cred-${t}-${k}") <= 255
    ]]))
    error_message = "A tenant name must start with a lowercase letter, contain only lowercase letters, digits and hyphens, and fit in its 255-character secret ID."
  }
  validation {
    condition     = alltrue([for d in values(var.deployments) : length(setsubtract(concat(keys(d.environment_certificates), keys(d.environment_secrets)), keys(d.environment_accounts))) == 0])
    error_message = "An environment's certificate or secrets are its environment account's: the environment has none."
  }
  validation {
    condition     = length(flatten([for d in values(var.deployments) : concat([d.domain], values(d.environment_certificates))])) == length(distinct(flatten([for d in values(var.deployments) : concat([d.domain], values(d.environment_certificates))])))
    error_message = "Each certificate, a deployment's or an environment's, has a domain of its own: its challenge zone is its account's alone."
  }
  validation {
    condition     = length(flatten([for k, d in var.deployments : concat(["tls-${k}", "acme-account-${d.environment}"], flatten([for e in keys(d.environment_certificates) : ["tls-${e}", "acme-account-${e}"]]), flatten(values(d.environment_secrets)), d.init_secrets == null ? [] : concat(["fleet-ca-${k}", "fleet-crypto-${k}", "fleet-root-cred-${k}"], [for t in d.init_secrets.tenants : "fleet-admin-cred-${t}-${k}"]))])) == length(distinct(flatten([for k, d in var.deployments : concat(["tls-${k}", "acme-account-${d.environment}"], flatten([for e in keys(d.environment_certificates) : ["tls-${e}", "acme-account-${e}"]]), flatten(values(d.environment_secrets)), d.init_secrets == null ? [] : concat(["fleet-ca-${k}", "fleet-crypto-${k}", "fleet-root-cred-${k}"], [for t in d.init_secrets.tenants : "fleet-admin-cred-${t}-${k}"]))])))
    error_message = "Each secret, a certificate's, an environment's or a fleet secret, is one account's alone: no two have one ID."
  }
}

variable "runner_token_adders" {
  description = "Who adds the runners' token versions by hand (runner-tokens.tf): secretVersionAdder on gitlab-runner-build, gitlab-runner-control, gitlab-runner-infra, gitlab-runner-kick, gitlab-runner-build-report, gitlab-runner-build-light, gitlab-runner-manager and gitlab-runner-nightly, which adds versions and reads none (infra's, kick's, build-report's, build-light's, manager's and nightly's version 1 are the gitlab stack's, #64, #81, #93, #100, #106, #116). Members as IAM writes them (user:, group:, serviceAccount:), of a domain the host organization's iam.allowedPolicyMemberDomains admits. Empty: nobody."
  type        = list(string)
  default     = []
  validation {
    condition     = alltrue([for m in var.runner_token_adders : can(regex("^(user|group|serviceAccount):[^@]+@[^@]+$", m))])
    error_message = "An adder is user:, group: or serviceAccount: and an email."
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

variable "google_signin_adders" {
  description = "Who adds the versions of the deployments' Google sign-in client secrets (google-signin.tf), in the Console: secretVersionAdder on each google-signin-<deployment>, which adds versions and reads none, and roles/oauthconfig.editor on the project, which makes the web client in Google Auth Platform (#56). Members as IAM writes them (user:, group:, serviceAccount:), of a domain the host organization's iam.allowedPolicyMemberDomains admits. Empty: nobody."
  type        = list(string)
  default     = []
  validation {
    condition     = alltrue([for m in var.google_signin_adders : can(regex("^(user|group|serviceAccount):[^@]+@[^@]+$", m))])
    error_message = "An adder is user:, group: or serviceAccount: and an email."
  }
}

variable "admiral" {
  description = "The Admiral's federation (admiral.tf, #84): the workload identity pool pool, and in it the provider provider for the fleet kernel's OIDC issuer issuer (https, one URL), admitting the subject (the Admiral's SPIFFE ID) alone. Null: none."
  type = object({
    pool     = string
    provider = string
    issuer   = string
    subject  = string
  })
  default = null
  validation {
    condition     = var.admiral == null ? true : (can(regex("^https://[a-z0-9.-]+$", var.admiral.issuer)) && can(regex("^spiffe://[a-z0-9.-]+(/[A-Za-z0-9._-]+)+$", var.admiral.subject)) && can(regex("^[a-z0-9-]{4,32}$", var.admiral.pool)) && can(regex("^[a-z0-9-]{4,32}$", var.admiral.provider)))
    error_message = "The Admiral's issuer is one https URL (a host, no pattern), its subject a SPIFFE ID, and its pool and provider IDs 4 to 32 of a-z, 0-9 and -."
  }
}

variable "load_balancer" {
  description = "The global external proxy Network Load Balancer (TCP proxy) on the address gateway (load-balancer.tf, #21): by listener name, its port on the address, the name of the standalone zonal NEG its connections go to (in the cluster's zone), the port of that NEG's endpoints (the pods'), and whether the NEG exists yet (false: no backend)."
  type = map(object({
    port          = number
    neg           = string
    endpoint_port = number
    ready         = bool
  }))
  default = {}
  validation {
    condition     = alltrue([for k, l in var.load_balancer : can(regex("^[a-z]([-a-z0-9]{0,40}[a-z0-9])?$", k)) && can(regex("^[a-z]([-a-z0-9]{0,61}[a-z0-9])?$", l.neg)) && l.port >= 1 && l.port <= 65535 && l.endpoint_port >= 1 && l.endpoint_port <= 65535])
    error_message = "A listener's name or its NEG's is not a GCE name, or a port is not 1 to 65535."
  }
  validation {
    condition     = length(distinct([for l in values(var.load_balancer) : l.port])) == length(var.load_balancer) && length(distinct([for l in values(var.load_balancer) : l.neg])) == length(var.load_balancer)
    error_message = "Two listeners share a port of the address or a NEG: a TCP proxy does not route by SNI, so each port goes to one NEG."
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
  description = "The Go and Maven caches (package-caches.tf, #134): Artifact Registry remote repositories named go (of proxy.golang.org) and maven (of Maven Central) in the region, whose cached versions are deleted days after they were fetched, read by the pods of namespaces (Workload Identity for GKE, by namespace). Null: none, and the builds fetch from the internet, through the NAT."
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

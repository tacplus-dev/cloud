# Proposals: cloud

Written by loopers. Each proposal: what, why, links. Jody promotes accepted ones into ROADMAP.md (via an agent);
the looper then marks it `promoted` or `declined` here with the date.

- **The bootstrap's own resources under the pipeline** (looper, #1, 2026-11-03). What: `import` blocks bringing the
  folder `bootstrap`, `tacplus-bootstrap`, the state bucket, `cloud-admin-pipeline`, its WIF pool and provider and its
  rights into a stack. Why: today the nightly drift does not see them, so a hand change to the pipeline's own identity
  would go unnoticed; the bootstrap script stays the way they are first made.
- **Pin the dev cluster's GKE version** (looper, #1). What: an explicit `min_master_version` and node version, or a
  maintenance exclusion, with upgrades as commits; and, once the version is known to be 1.36.4 or later, create the
  cluster without a default pool (`initial_node_count = 0`) instead of `remove_default_node_pool`, which google 8.x
  deprecates. Why: the release channel picks the version at creation and upgrades it unasked, which the
  deterministic-deployments rule does not allow for what we deploy on it.
- **Restart the runner manager when a token changes** (looper, #1). Moot since #113, which deleted the runner pools and their manager. What: the manager reads its pools' tokens from
  Secret Manager at boot only; a re-registered runner (the gitlab stack replaces the token's version) needs the
  manager's config re-rendered: a systemd timer comparing versions, or the gitlab stack resetting the VM. Why: otherwise
  a re-registration leaves the pool on a dead token until someone reboots it by hand.
- **Readers' accounts** (looper, #1; since #8, of the host's directory). What: accounts for Jody's daily use, the hub
  and the loopers in a directory the host organization's domain-restricted sharing admits, and their `readers` entries
  (`stacks/folder`). Why: the gmail accounts and jody1-328023's service accounts used today cannot be readers; until
  then nobody but the pipeline and break-glass sees the parent folder.
- **Remove the organization's default grants** (looper, #1): the host organization's job since #8 (README, What the
  host organization provides); nothing to do here.
- **Secret values out of plans and state** (looper, #1). What: the gitlab stack's variables and the runner tokens
  through write-only attributes or ephemeral resources, once both providers offer them for these resources. Why: today
  the values are in the saved plan (an artifact, members only) and the state (the bootstrap bucket).
- **Data Access audit logs on the parent folder** (looper, #1; the folder's since #8). What: a folder-level audit
  config (`google_folder_iam_audit_config` on the parent folder) for IAM and Secret Manager reads, in the folder stack,
  unless the host sets it above. Why: break-glass and the pipeline's secret reads are then traced beyond Admin
  Activity.
- **The stacks' baselined Trivy findings, for production** (Jody, #80, 2026-11-18). What: VPC flow logs on every
  subnet (GCP-0076, GCP-0029), CMEK on the buckets (GCP-0066), bucket usage logs (GCP-0077, once the host admits
  Google's log writer, or kept as Cloud Storage's Data Access audit logs) and a full audit config (GCP-0079, at the
  folder), for `prod`, and their `security-baseline.json` entries reviewed then (README, Security checks). Why: Jody
  baselined them in dev and ci for their cost with no current need, to revisit for production
  (tacplus-dev/roadmap:PRODUCTION.md).
- **Deterministic security checks in this pipeline** (nightly scan, 2026-11-03): done by #10 (the `security` job,
  `ci/security.sh`; the runners' default image is not scanned: the runners go with #11). What: a `security` job, run on every
  push and nightly, applying tacplus-dev/looper#49's floor to what this repository pins: `govulncheck -mode=binary` of
  the tools (`ci/tools.sh`), both providers (from the lock files), GitLab Runner and its fleeting plugin; Trivy on the CI
  image and the runners' default image; a checked-in `security-exceptions.yaml` with expiries; its JSON report as an
  artifact; and a "Security checks" section in the README. Why: cloud runs its own GitLab pipeline, not
  tacplus-dev/build's, so looper#49's checks never reach it; today only the nightly agent scan sees these, and it
  found 23 known vulnerabilities in the gitlab provider alone (#3).
- **Track and bump the pins with known vulnerabilities** (looper, #3, 2026-11-03). What: move each to the first
  upstream release that fixes its `security-exceptions.yaml` entries, and remove them: OpenTofu past 1.13.2 (x/net
  >= v0.62.0, grpc >= v1.83.2, x/mod >= v0.40.0, x/crypto past v0.58.0), tflint past
  0.66.0 with its ruleset past 0.41.0 (x/net >= v0.62.0 for the ruleset, x/crypto; tflint 0.66.0 and Trivy 0.76.2 have
  the x/net, #62), fleeting-plugin-googlecloud past v1.3.1 (x/net >= v0.60.0), gitleaks past v8.30.1 (github.com/ulikunitz/xz >= v0.5.15,
  GO-2025-3922, accepted until 2026-12-04, #10), and OpenTofu, Trivy past 0.76.2 and GitLab Runner to a release with
  klauspost/compress >= v1.20.2 (GO-2026-6865, accepted until 2026-12-06, #24), and the CI image to a build:2.6 digest
  whose `gh` has x/crypto past v0.58.0 (GO-2026-5932; its x/net is fixed in build:2.6.10, #43): `default.image` and
  `build.lock`; `ci/tools.sh` shas and sums, `ci/lock.sh`, `stacks/ci/main.tf`. GO-2026-5932's reason does not name
  the CI image's `gh` yet (found by #43's scan): add it when the entry is next renewed. Since #99 (2026-11-23): each of
  OpenTofu, tflint, its ruleset, OSV-Scanner, Trivy and the fleeting plugin to a release built with OpenTelemetry Go
  >= v1.47.0 (`go.opentelemetry.io/otel`, `/sdk`, `/sdk/log`, `/trace`; GHSA-q7gw-24fr-5p69, MODERATE, no Go vulndb id,
  accepted until 2026-12-23); GitLab Runner is past it (v19.6.0). None of the latest releases had it on 2026-11-23
  (OpenTofu 1.13.9, tflint 0.66.0, ruleset 0.41.0, OSV-Scanner v2.7.1, Trivy 0.76.2, plugin v1.3.1). Their go.mod at
  each tag shows it (`proxy.golang.org/<module>/@v/<tag>.mod`). When the entry expires with one still behind, a new
  decision on #99's option A (build it with otel v1.47.0, as OpenTofu with go-jose, #98) or another 30 days. Since
  #103 (2026-11-24): the same releases also fix GO-2026-6975 (otel < v1.47.0, W3C baggage, govulncheck's: OpenTofu,
  tflint, its ruleset and Trivy, scoped by `where`, accepted until 2026-12-08; OpenTofu 1.13.10 of 2026-11-23 still
  requires v1.45.0); GitLab Runner to a release requiring saracen/fastzip >= v0.2.1 (GO-2026-6984, scoped to
  `bin/scan/gitlab-runner`, accepted until 2026-12-08; v19.6.0 requires v0.2.0).
  Why: the exceptions expire on 2026-12-03 (Jody's decision on #3: 30 days); after that each needs a bump, a build
  from source like the gitlab provider's, or a new decision.
- **The fixed dependencies in the tools we now build** (looper, #39, 2026-11-11). What: OpenTofu, tflint, its google
  ruleset and Trivy are built from their module source since #39 (`srcbuild` in `ci/tools.sh`), so the same build can
  require the fixed x/net (v0.62.0), grpc (v1.83.2), x/mod (v0.40.0) and klauspost/compress (v1.20.2), as the providers'
  and gitleaks' builds do, and drop most of OpenTofu's, tflint's and Trivy's `security-exceptions.yaml` entries
  (GO-2026-6179 6180 6443 6603 6610 6611 6612 6617 6860 6865 6866) before they expire on 2026-12-03 and 2026-12-06.
  Also x/crypto v0.59.0 (2026-11-11, GO-2026-5932: it deletes `openpgp`) for OpenTofu, the ruleset and Trivy, which
  import no `openpgp`; tflint 0.66.0 imports it and waits for upstream (nightly scan, 2026-11-17; the google provider's
  build takes it since #76).
  Why: a release's dependencies we can fix in our own build need no exception.
- **Drop our builds of OpenTofu, tflint, its ruleset, Trivy and the google provider** (looper, #39). What: when each
  publishes a release built with go >= 1.27.4 (or >= 1.26.11), pin it by its release SHA-256 again (`ci/tools.sh`'s
  `fetch`; the google provider from the registry, removing `ci/google-provider.sh`, its calls and its entries in
  `ci/tofurc.sh` and `tests/providers_test.sh`, and running `ci/lock.sh`). Why: the builds cost every `tools` job, and
  upstream's signed release is the normal path.
- **gitleaks and OSV-Scanner on their releases' dependencies again** (looper, #24, 2026-11-07). What: drop the
  `klauspost_compress` and `brotli` requirements of their `gobuild` in `ci/tools.sh` when a gitleaks release past
  v8.30.1 requires klauspost/compress >= v1.20.2 and brotli >= v1.2.7, and an OSV-Scanner release past v2.7.0
  klauspost/compress >= v1.20.2. Meanwhile the same requirement could take gitleaks' xz to v0.5.15 and so drop
  GO-2025-3922's exception (#10) before it expires on 2026-12-04. Likewise OpenTofu's `go_jose` (`srcbuild`, #98:
  GHSA-mgcc-cww5-fp2q and two more) when an OpenTofu release requires go-jose >= v4.1.6 (v1.13.9, 2026-11-05, still
  requires v4.1.4). Why: a build with other dependencies than the release's is ours to keep current.
- **Drop the gitlab provider's build from source** (looper, #3). What: when gitlabhq/terraform-provider-gitlab
  releases a version built with go >= 1.26.10 and x/net >= v0.62.0, pin it from the registry again: remove
  `ci/gitlab-provider.sh` and `ci/tofurc.sh`, their calls (`ci/tools.sh`, `ci/lock.sh`, the scripts sourcing tofurc) and
  `tests/providers_test.sh`'s provider checks, and run `ci/lock.sh`. Why: the build costs every `tools` job a Go build
  and a fetch from gitlab.com, and it is ours to keep current; upstream's signed release is the normal path. Upstream
  has not been asked yet: its issues are on gitlab.com (gitlab-org/terraform-provider-gitlab; the GitHub mirror takes
  none), and this run had no gitlab.com account; the request is drafted on #3 for the hub to file.
- **Drop the kubernetes provider's build from source** (looper, #18, 2026-11-05; #23, 2026-11-07). What: when
  hashicorp/terraform-provider-kubernetes releases a version that compiles against github.com/getkin/kin-openapi
  >= v0.149.0, move `ci/kubernetes-provider.sh` to it and drop its kin-openapi override and `ci/kubernetes-provider.patch`
  (Jody's decision on #23); when it is also built with a fixed Go (>= go1.27.3, x/net >= v0.62.0), pin it from the
  registry again: remove `ci/kubernetes-provider.sh`, its patch, its calls (`ci/tools.sh`, `ci/lock.sh`), its entries in
  `ci/tofurc.sh` and `tests/providers_test.sh`, and run `ci/lock.sh`. Why: v3.4.0's kin-openapi v0.111.0 has nine
  advisories (#18, #23) and the fixed releases change its API, so we carry a port of its `manifest/openapi`
  (hashicorp/terraform-provider-kubernetes#2949 and #2741 are open upstream bumps, to v0.144.0 and v0.132.0, both short
  of v0.149.0); the build and the patch are ours to keep current.
- **Enforce the exceptions' expiry** (looper, #3): done by #10 (the `security` job, not `ci/checks.sh`). What: the security job of the deterministic checks above fails on
  an expired `security-exceptions.yaml` entry, as looper-scan does; today `tests/providers_test.sh` checks only its
  form. Why: an expiry nothing enforces is a note, and a date check in `ci/checks.sh` would make the same commit pass
  one day and fail the next, which the plan and apply gates should not.
- **The bake opens its bump; never delete the pinned image** (looper, #4, 2026-11-03): superseded 2026-11-03 by
  `decisions/builds-in-containers-2026-11-03.md` (no baked image: the pools boot pinned Container-Optimized OS).
- **No host Docker socket in the pools' jobs** (looper, #4, 2026-11-03): done by #5 (the socket is gone from every pool). What: drop
  `/var/run/docker.sock:/var/run/docker.sock` from `files/config.toml.tftpl`'s volumes once looper's build jobs replace
  `looper-docker` and the host-socket gates. Why: `decisions/builds-in-containers-2026-11-03.md` gives an agent
  container no container runtime and no host socket, and image builds run in rootless BuildKit; today every job of
  every pool can still drive the VM's Docker. Kept for now: the jobs that use it change first (the decision's
  follow-up issues), and the pools stay paused until the runners move.
- **Tell when the pinned COS has a newer build** (looper, #4). What: the nightly drift job also lists `cos-cloud`'s
  images of the pin's LTS family (`cos-arm64-<milestone>-lts`) and files an issue when a newer build than
  `cos_arm64_image` exists, naming it and its release notes. Why: COS's security fixes ship as new builds; with the pin
  by name (and updates off), the workers keep the old kernel and runtime until someone bumps it, and nothing says when.
- **Per-job disk limits** (looper, #5, 2026-11-03; option (b) on #5). Moot since #113, which deleted the runner pools and their manager. What: an XFS data disk for Docker's
  `/var/lib/docker`, mounted with `pquota` at boot (cloud-init on COS), and the readiness gate also checking the backing
  filesystem, so the runners' `storage_opt size` gives each job a disk limit. Why: today the disk is bounded per VM, so
  a job that fills it fails the jobs beside it; the decision on #5 kept the VM vanilla for now.
- **Reused VMs collect images** (looper, #5). Moot since #113, which deleted the runner pools and their manager. What: bound what a reused VM keeps: a large `max_use_count` on the shared
  pool (the VM replaced after N jobs), or a pruning step the manager runs between jobs. Why: the always-on VM is never
  replaced, so every image a job pulls stays on its disk until it fills; the 50 GB set aside for images is a guess.
- **Replace the always-on VM on a bump** (looper, #5): done by #29 (every pool's group has a PROACTIVE update policy,
  minimal action REPLACE, no surge: a template change replaces every VM on an old template, running or still creating).
  What: a COS bump (or a change to the pool's template) also
  replaces the shared pool's running VM: the instance group's update policy, or a step in the apply. Why: with VMs
  reused, a VM already up keeps the image it booted, so the bump does not reach the always-on VM until it goes.
- **The rest of the job containers' hardening** (looper, #5). Moot since #113, which deleted the runner pools and their manager. What: `cap_drop = ["ALL"]`, a non-root user and a
  read-only root where the jobs allow (`decisions/looper-job-per-issue-2026-11-03.md`: no capabilities, non-root,
  read-only root where possible), once the jobs' images are checked against them. Why: #5 removed the privileged mode
  and the host socket; Docker's default capabilities remain, which the decision asks to drop.
- **GitLab's own `cache:` in the build cache** (looper, #5). Moot since #113, which deleted the runner pools and their manager. What: a `[runners.cache]` on the GCS bucket, so a job's
  `cache:` keyword survives its VM's volumes being discarded. Why: with `disable_cache`, a job's `cache:` is lost
  when the job ends, as it was with one job per VM; it would need an identity of its own on the manager, which the
  rule that only the build identity holds a role on the cache does not allow: a decision.
- **The move of seatrials' certificates to tacplus-dev** (looper, #6, 2026-11-03). What: when seatrials moves off
  jody1-328023, its pipeline switches to `seatrials-deploy@tacplus-dev`; the interim secrets' current versions are
  copied into `tacplus-dev`'s (the hub grants the new identity `secretAccessor` on the interim secrets for the copy, a
  pipeline job copies, the grant goes); `_acme-challenge.tacplus.dev.`'s NS records move to the new zone's name
  servers; the interim secrets and zone are deleted. Why: a zone and a secret cannot move between projects, and a new
  order would spend Let's Encrypt's duplicate-certificate budget (tacplus-dev/fleet-seatrials#4); written as a runbook
  with the move, or the dev stack's apply printing the steps.
- **The challenge zone's delegation in a stack** (looper, #6): done by #13 (tacplus.dev's zone in the dev stack
  delegates both; until the registrar names it, the old zone's copies are the hub's: README, The tacplus.dev cutover). What: the NS records of `_acme-challenge.<domain>.` (and
  `dev.tacplus.dev.`'s) made by the pipeline, once tacplus.dev's zone is under the parent folder. Why: today they are hand
  steps in jody1-328023, which the nightly drift does not see.
- **DS records for the delegated zones** (looper, #6). What: the challenge zone's (and the dev zone's) DS record in its
  parent, from the zone's DNSSEC keys. Why: both zones sign, but with NS records only the delegation is insecure, so
  resolvers do not validate their answers. Since #13 the parent is in the same stack, so the DS records can be
  `google_dns_record_set`s from each zone's keys (`google_dns_keys`); they matter once tacplus.dev itself is signed at
  the registry (below, Sign tacplus.dev).
- **The 2026-11-03 network and node-pool rules in the stacks, and plan checks that refuse violations** (looper, #7,
  2026-11-03). What: the org policy `compute.vmExternalIpAccess` denied to all (since #8, the host organization's to
  set: README, What the host organization provides, lists it once it does); the IAP SSH rule removed from `ci` (the
  manager-to-workers rule: Jody's call, #7 Q1); the runner pools' templates on spot; in `dev`, the `arm64` pool
  replaced by `normal` (3 x c4a-standard-2, on-demand) and `spot` (spot, from 0, labelled and tainted `spot`), both
  `COS_CONTAINERD`; and `ci/policy.sh plan` refusing any instance or template with an access config, any 0.0.0.0/0
  ingress, any rule allowing port 22 and any cluster or pool without private nodes, with fixtures and stack tests. A
  tofu drift plan sees only what is in state, so hand-made additions need folder firewall policies or a live audit in
  the drift job (#7 Q7). Why: `decisions/network-exposure-2026-11-03.md` and `cluster-node-pools-2026-11-03.md` were
  applied by hand in jody1-328023; the pipeline must be the only agent of change, and `ci` and `dev` are built fresh.
  Links: #7 (design and Jody's seven questions on the issue). **Promoted** (ROADMAP, 2026-11-04) and done by #7: the
  runner pools stay on demand and the internal SSH rule stays, admitted by name, until #11 removes the runner VMs.
- **Folder firewall policies on `ci` and `dev`** (looper, #7, 2026-11-04; Jody's Q7 (a), "later"). What: a hierarchical
  firewall policy on each folder denying tcp:22 from anywhere and ingress from outside the networks' private ranges and
  Google's LB and health-check ranges (`130.211.0.0/22`, `35.191.0.0/16`), in the folder stack. Why: the plan checks
  stop only the pipeline and the live audit only reports; a folder policy would enforce the rules against a rule made by
  hand. Its first apply needs a host's grant that may set one (`roles/compute.orgSecurityPolicyAdmin` on the parent
  folder: since #78 the pipeline holds no owner there, README, What the host organization provides), and must check
  that GKE's own rules still work under it.
- **No regional external address in the stacks** (looper, #7, 2026-11-04): done by #13 (with any external address but
  `gateway`, and any external forwarding rule, in a plan and in the live audit). What: `ci/policy.sh plan` refuses a
  `google_compute_address` whose `address_type` is `EXTERNAL` (the default): a proxy-based load balancer takes a global
  address (#13), and Cloud NAT allocates its own (`AUTO_ONLY`). Why: a regional external address is for a VM or a
  passthrough load balancer, both of which the rules exclude; today only `compute.vmExternalIpAccess` and the access-config
  check stand in the way, and they do not see a passthrough LB's forwarding rule.
- **Drop the runners' SSH exception with the runner VMs** (looper, #7, 2026-11-04). Moot since #113, which deleted the runner pools and their manager. What: when #11 removes the runner
  VMs, remove `runner_ssh` from `ci/policy.sh` and its fixture case, and the README's exception. Why: it is admitted by
  name only while those VMs exist.
- **`GCP_PARENT_FOLDER` adopted by the gitlab stack** (looper, #8, 2026-11-03). What: the gitlab stack manages the
  protected variable `GCP_PARENT_FOLDER` (from its own `parent_folder`, with an import block, as `GCP_WIF_PROVIDER`).
  Why: today the hub sets it by hand (README, Before the first pipeline) and the nightly drift does not see it.
- **The host's org policies checked, not only relied on** (looper, #8, 2026-11-03). What: the drift job reads the
  effective policies on the parent folder (`gcloud resource-manager org-policies describe --effective --folder`; with
  `orgpolicy.policyViewer` on it, a host's grant: since #78 the pipeline's grants there are the README's least set) and reports any
  that is not the README's set, without setting one. Why: since #8 the guardrails are the host organization's
  (decided: option B), so a change there would reach these projects unseen; the host's own drift check covers its side
  only.
- **Trivy on each platform of the CI image** (looper, #10). What: `ci/security.sh` scans the CI image's index for the
  runner's platform only (Trivy's default); scan each platform the index holds (`--platform linux/arm64`, then
  `linux/amd64`). Why: the jobs run on one platform today (arm64), but the image is multi-platform, and a job moved to
  the other would run in an image never scanned.
- **A Trivy timeout to fit the CI image** (looper, #22). What: `ci/security.sh` runs `trivy image` with Trivy's default
  `--timeout` of 5m; give it one sized for the image (`--timeout 15m`, say), and `tests/security_test.sh`'s stub the flag.
  Why: the build image is large (Swift's embedded libraries among its layers): a scan of build:2.6.1 took 235 s in a
  4 GiB container, and on 2026-11-06 two of four runs (build:2.5 and 2.6.1) stopped at the deadline ("semaphore acquire:
  context deadline exceeded"), which the job counts as a tool that cannot run, so it fails.
- **One security job for the three apply pipelines** (looper, #10). What: cloud, cluster and fleet-seatrials each run the
  same floor (tacplus-dev/cluster#5, tacplus-dev/fleet-seatrials#36); one shared job file (a GitLab `include` of a
  pinned commit) or looper-scan itself pinned into each `ci/tools.sh`, instead of three copies of the policy. Why: the
  suggestion (`suggestions/2026-11-04-...`) asked for one shared job; `ci/security.sh` copies looper-scan's policy and
  exceptions reader, which can drift from it.
- **A better scan of the tree's dependencies** (looper, #10). What: OSV-Scanner reads no file of this tree (OpenTofu's
  lock files are not a format it knows): the providers are covered by govulncheck on their binaries instead. If a
  manifest it reads is ever added (a go.mod, a Dockerfile), it is scanned with no change. Why: so that nobody reads
  "OSV-Scanner: no finding" as "the providers are clean".
- **Sign tacplus.dev** (looper, #13, 2026-11-04). What: once the cutover is over (README, The tacplus.dev cutover), the
  new zone's DS record (`gcloud dns dns-keys list --zone=tacplus-dev --project=tacplus-dev`, the key-signing key's
  `ds_record`), given by the dev stack as an output, at the registrar: Jody's step, like the name servers. Why: the zone
  signs (DNSSEC on), but the registry has no DS for tacplus.dev (the old zone had none), so resolvers do not validate
  it; adding one during the cutover would break resolution through the old, unsigned zone.
- **Sign tac.plus and check it** (looper, #145, 2026-12-01). What: once the registrar names tac.plus's zone (README,
  The tac.plus zone), its DS record (`gcloud dns dns-keys list --zone=tac-plus --project=tacplus-dev`, the key-signing
  key's `ds_record`), given by the dev stack as an output, at GoDaddy (Jody's step, like the name servers); and the
  drift job's DNS check (`ci/dns.sh`, `ci_zone`) run on `tac-plus` too, beside `tacplus-dev`. Why: the zone signs, but
  without a DS resolvers do not validate it, and a DS given while `ns13/ns14.domaincontrol.com` still serve tac.plus
  would break its resolution; the DNS check on it before then reports its NS on every run.
- **IPv6 on the address** (looper, #13, 2026-11-04; revised by #21, 2026-11-06). What: a second global address
  `gateway-v6` (`ip_version = "IPV6"`, `prevent_destroy`), admitted by `ci/policy.sh` beside `gateway`, a forwarding rule
  per listener on it to the same TCP proxies (a global external proxy Network Load Balancer takes an IPv6 address), and
  the hostnames' AAAA records to it. Why: clients on IPv6 only reach tacplus.dev today through NAT64 or not at all. It is
  a second public IP, so it is Jody's call (the decision names one per load balancer).
- **The test IdP on its own port** (looper, #13, 2026-11-04; replaced by #21, 2026-11-06). What: tacplus-dev/fleet-seatrials'
  test IdP (its `test-idp/`, today a GKE Ingress with a load balancer of its own on the global address `test-idp`, whose
  A record its pipeline writes into the zone `tacplus-dev`) served by Keycloak's own TLS on 8443, its Service a
  `ClusterIP` with the NEG `seatrials-test-idp` (README, The public entry), its issuers
  `https://idp.test.tacplus.dev:8443/realms/<realm>`; `test-idp-deploy` loses its write on the zone; then `ready = true`
  for `test-idp` here. Why: the TCP proxy does not route by SNI, so the IdP cannot share 443 with the gateway; a second
  address is a second public IP, SNI routing would be the gateway's, and no L7 path is allowed (#21). A
  fleet-seatrials change, with its retarget to the new cluster.
- **`ready` when the NEGs exist** (looper, #21, 2026-11-06). What: a commit setting `ready = true` for `gateway` once
  tacplus-dev/operator#22 renders seatrials' gateway Service in the dev cluster and GKE has made `seatrials-gateway`
  (`test-idp`'s is set: #42). Why: the API refuses a backend naming a missing NEG, so the backends wait for
  the Services; until then the address answers nothing on those ports.
- **The client's address through the TCP proxy** (looper, #21, 2026-11-06). What: `proxy_header = "PROXY_V1"` on the
  gateway's target TCP proxy once the tacplus gateway reads the PROXY protocol (a tacplus-dev/gateway change first: with
  the header on and the gateway not reading it, every TLS handshake fails). Why: the gateway sees Google's proxies'
  addresses, not the client's, so per-client limits and logs see one of a few Google addresses.
- **A regional cluster's NEGs** (looper, #21, 2026-11-06). What: one backend per zone of the cluster, each the NEG of the
  same name in that zone, if the dev cluster becomes regional. Why: today it is zonal (`us-central1-a`), and the backend
  is that zone's NEG only.
- **The live audit of the load balancers** (looper, #21, 2026-11-06). What: `ci/audit.sh` also lists the projects'
  forwarding rules (global and regional), target proxies, URL maps, SSL policies and certificates (Compute's and
  Certificate Manager's) and runs the plan checks on them. Why: the plan checks refuse an L7 load balancer, a certificate
  or a forwarding rule off the address `gateway` from the pipeline, but one made by hand is in no state, and the audit
  lists only firewall rules, instances, templates, addresses and clusters today.
- **The DNS check against both zones during the cutover** (looper, #13, 2026-11-04). What: `ci/dns.sh` also lists the
  zone in jody1-328023, while it exists, and reports a record the two zones do not share. Why: until the registrar's
  change has propagated, resolvers may ask either zone; today the hub keeps them alike by hand, and a difference shows
  only once a resolver answers from the old one. The drift job's identity has no read on jody1-328023, so this needs
  that grant, or the check run by the hub.
- **The caller-counted APIs without a bootstrap run** (looper, #16, 2026-11-05). What: let the folder stack enable, in
  `tacplus-bootstrap`, the APIs `tests/apis_test.sh` classes as the caller's (`google_project_service`, which
  `cloud-admin-pipeline`'s `serviceUsageAdmin` on the parent folder allows, #78), or move to per-project quota: the google provider's
  `user_project_override`. Why: today a new caller-counted API needs Jody to run the bootstrap again before the
  pipeline can use it. `user_project_override` was not chosen for #16: with a provider-wide `billing_project` every call
  carries it, the project's own creation included, so a build from nothing would name a quota project that does not
  exist yet; without one, `google_project_service` sends the new project itself, whose Service Usage and IAM may not have
  reached it, before any gate can run. Either way it goes with **The bootstrap's own resources under the pipeline**.
- **Record the gitlab stack's fixture from gitlab.com** (looper, #17, 2026-11-05). What: a read-only script (the
  routes `tests/stubapi` logs, GETs only, with the gitlab stack's token, in a job with it) that rewrites
  `tests/fixtures/gitlab/api.json` from the real answers for tacplus-dev/cloud, its protected main and
  `GCP_WIF_PROVIDER`, keeping the IDs; and the same stub for the drift's plan of the stack's other first-apply
  surprises (a protected environment or a variable the hub made by hand, which a create would collide with). Why: #17's
  fixture is built from the API's documented answers, not recorded (the looper cannot read the project's settings), so
  an attribute the hub set differently (`raw`, `masked`, the description, `unprotect_access_levels`) still shows only
  at the first `plan:gitlab`.
- **tacplus-dev/cluster's README: steps 4 and 7 are the cloud pipeline's** (looper, #18, 2026-11-05). What: a pull
  request there saying that the ClusterRoleBinding of `cluster-admin-pipeline` and the secrets `gitlab-runner-build` and
  `gitlab-runner-control` are made by this pipeline's dev stack (README, The cluster pipeline), and that the hub only
  adds the tokens' versions, as the account of `GCP_RUNNER_TOKEN_ADDERS` (README, hosting note). Why: its README still
  lists both as the hub's, which since 2026-11-04 nobody can do by hand.
- **Refuse every role that can delete the cluster** (looper, #18, 2026-11-05; `roles/editor` done by #78, the
  pipeline's own owner and editor too). What: `ci/policy.sh`'s refusal of
  `roles/owner` and `roles/container.admin` to a service account widened to `roles/editor` and
  `roles/container.clusterAdmin`, which hold `container.clusters.delete` too. Why: #18 named the two; the others break
  the same rule, and no service account here holds them today.
- **The runners' token adders' account** (looper, #18, 2026-11-05). What: confirm on the first `apply:dev` that the
  host's `iam.allowedPolicyMemberDomains` admits the account of `GCP_RUNNER_TOKEN_ADDERS` (the dev stack's
  `runner_token_adders`), and that it is the account of **Readers' accounts**, above. Why: a write grant to a person,
  the one exception to only the pipelines changing things: narrow (add only, on two secrets) but unverified until the
  apply.
- **The importer role on each import job itself** (looper, #19, 2026-11-05). What: `roles/cloudkms.importer` bound on
  each import job once the google provider has import job IAM resources, instead of the key ring's binding conditioned
  on the import jobs' names (README, The GitHub Apps' keys). Why: #19 asks for it on each import job; google 8.9.0 has
  no `google_kms_key_ring_import_job_iam_*`, and a condition on `resource.name` grants the same, but only an apply shows
  that KMS evaluates it as expected (Jody's import is the test).
- **The reader's other signers moved** (looper, #19, 2026-11-05; #30, 2026-11-09). What: #30 imports the reader's key
  in tacplus-ci and moves this repository's drift job (its own pool's binding), and admits tacplus-dev/cluster's jobs
  (through the dev project's pool) and fleet-seatrials' (`fleet-seatrials-reader`), whose variables then change;
  tacplus-dev/kernel's prepare, if it still signs in jody1-328023 (its default branch names no reader key), exchanges its
  id_token for the provider `gitlab-com` of `gitlab-loopers` in `tacplus-ci`, or becomes a `projects` entry. tacplus-dev/build holds a key as a file variable, generated on the app: it
  becomes a signer here too, or that key is deleted on the app with the old one. Why: the old key is revoked on the app
  only once nothing signs with it (README, The GitHub Apps' keys), and jody1-328023 is closing.
- **One signing path for fleet-seatrials' reader token** (looper, #30, 2026-11-09). What: once a seatrials job has
  minted a token through `fleet-seatrials-reader@tacplus-ci`, fleet-seatrials drops its `.github-reader`'s first,
  direct, attempt (fleet-seatrials PROPOSALS, One signing path): the new key admits its federated principal only as
  that account, so the direct call is always refused, and logged. Why: one KMS call per job, and no refusal in every log.
- **tacplus-dev/looper's README: its keys and federation are in tacplus-ci** (looper, #19, 2026-11-05). What: a pull
  request there replacing "Only the manager writes main, Setting it up" steps 2 and 3 (the keys, the import jobs, the
  provider and the bindings in jody1-328023) with this repository's README, The GitHub Apps' keys, and the variables
  from the ci stack's `looper_variables` (location `us-central1`, not `us`). Why: jody1-328023 is closing (#15); its
  steps would build them there by hand.
- **A looper job without an environment cannot federate** (looper, #19, 2026-11-05). What: confirm with the probe
  that every looper job that exchanges its id_token has a GitLab environment, or map `attribute.role` with a default
  (`assertion.environment` may be absent). Why: the provider's mapping is the looper README's, and a mapping that
  reads a missing claim fails the exchange; the jobs that sign all name one today, by the README.
- **A cleanup policy for the deploy registry that keeps what is deployed** (looper, #20, 2026-11-07). What: delete the
  `seatrials` registry's versions that no deployed tag (`local`, say, or the `fp-` tags `fleet.lock` names) references,
  once fleet-seatrials says which tags mark what runs. Why: #20 gave it no cleanup policy, so nothing deployed is ever
  deleted (#20: a policy by age alone would delete a running fleet's images); every build's images stay until then.
- **Drop Cloud Build when builds move to the cluster** (looper, #20, 2026-11-07; Jody, 2026-11-06). What: once
  tacplus-dev/looper#84 lands, remove `images`' Cloud Build roles, the builds' account and the bucket (the bucket's
  `force_destroy` set first, or emptied), and the `cloudbuild` API; the registry stays, written by the build pool's
  identity. Why: Cloud Build is for now, by Jody's decision on #20.
- **cluster-admin-pipeline's clusterViewer conditioned on the cluster** (looper, #20, 2026-11-07). What: the same
  condition the deployments' get-credentials has (`resource.name ==
  "projects/tacplus-dev/zones/us-central1-a/clusters/dev"`, a zonal cluster's name, #71).
  Why: #20 says "as cluster-admin-pipeline has it", but its grant has no condition; with one cluster in the project it
  changes nothing today, and it would keep a second cluster out of its reach.
- **The test IdP's environment protected, in the federation** (looper, #20, 2026-11-07). What: join
  `assertion.environment_protected` into `attribute.project_environment`, so only a protected `test-idp` admits its jobs.
  Why: fleet-seatrials' docs make `test-idp` protected (deployable by Maintainers), but the federation trusts any job
  of protected main in an environment of that name; protected main already limits who pushes, the environment's
  protection would also limit who runs its manual job.
- **Rotate the build trigger with no commit** (looper, #26, 2026-11-07). What: today `BUILD_TRIGGER_TOKEN` rotates when
  a commit changes its `rotate_by` (the drift's expiry check asks for it 30 days before); a scheduled rotation job
  could make that commit itself (a date 90 days on, landed like any other change), or the stack could key the
  rotation on the plan's date, which would make a plan no longer the commit's alone. Why: the secrets-by-pipeline
  decision wants rotation on a schedule with no person; a renewal commit is still someone's (or a looper's) step.
- **tacplus-dev/looper's README on the build project's setup** (looper, #26, 2026-11-07). What: its Build pipeline and
  Credentials sections say the hub copies `ci/build.gitlab-ci.yml` by hand and that `BUILD_TRIGGER_TOKEN`'s trigger is
  owned by the build project's bot user; since #26 the cloud gitlab stack writes the file (from a pinned looper commit,
  `ci/build-ci.sh update`) and owns the trigger as the user of its `gitlab-token`, and the nightly is its one schedule (#67: the pipeline lists the
  pinned repositories itself, tacplus-dev/looper#164; no pin issue asks here).
  A looper issue to say so, and that a change of `ci/build.gitlab-ci.yml` reaches tacplus-dev/build through a bump
  here. Why: otherwise a hand copy there is reverted by this pipeline's next apply.
- **Pin issues stop asking here for a nightly schedule** (looper, #33, 2026-11-09). What: the pin issues of
  tacplus-dev/cluster and website (cluster#14, website#2) each filed an issue here (#33, #31) to add their repository
  to the hand list of nightly builds; since #67 there is no list here: tacplus-dev/build's one nightly builds every
  repository pinned (tacplus-dev/looper#164). Whatever in
  tacplus-dev/looper (its pin flow, or #26's wording copied into it) tells a pin issue to ask here should say that
  instead. Why: otherwise each new pin files a needless issue here.
- **The nightly builds' load** (looper, #33, 2026-11-09; #67, 2026-11-16). What: since #67 one schedule at 03:00 UTC
  starts every pinned repository's nightly at once (25 today, each a build and a security scan, CodeQL and Trivy, on
  the build runner), where #33 spread them over the day by their names' hashes. Watch the build runner's queue after
  the first one; if the burst delays the lands' builds past their waits, or the morning's lands queue behind it,
  move the hour or ask tacplus-dev/looper for a cap on the fan-out's concurrent children. Why: no measurement of a
  nightly's cost exists yet.
- **A per-project limit check for every GitLab resource with one** (looper, #65, 2026-11-16). What: #65 found
  gitlab.com's limit of 10 pipeline schedules a project only at apply; the module now refuses more than 10 schedules at
  plan, but other gitlab.com limits (https://docs.gitlab.com/administration/instance_limits/: triggers, variables,
  webhooks, deploy tokens) are equally invisible to the mock providers and the stub API. A table of the limits the
  stacks come near, checked in the plan, and the stub API answering 400 past them. Why: an apply that fails half-way
  leaves the stack red for every later pipeline, as #65's did.
- **Protected environments on gitlab.com Free** (looper, #28, 2026-11-09). What: check whether `apply:gitlab` can
  create this project's protected environments (`folder`, `ci`, `dev`, `gitlab`; #17) on tacplus-dev's tier, and if
  not, drop them or make the guard a protected branch alone, saying so in the README; the same for fleet-seatrials'
  `init-secrets` environment. Why: gitlab.com documents protected environments as Premium and Ultimate
  (https://docs.gitlab.com/ci/environments/protected_environments/), and tacplus-dev is on Free (#12, #28). Without them,
  any Maintainer who can run a job on protected `main` in `init-secrets` becomes `seatrials-init-secrets`; the
  environment scopes which jobs, not who runs them. Not checked against gitlab.com: the looper has no GitLab API token.
- **Version hygiene of the fleet secrets** (looper, #28, 2026-11-09). What: once fleet-seatrials#44 has run, decide
  whether `fleet-ca-<deployment>` and `fleet-crypto-<deployment>` get a version-destroy TTL or a rotation, and
  whether the drift job reports a secret with no version or more than one enabled. Why: the CA and crypto file are made
  once and never rotated today; a second version added by mistake would be read as `latest`.
- **GitLab Runner and its fleeting plugin built here, served from a private bucket** (looper, #40, 2026-11-11;
  Jody's follow-up A of #39): done by #40 (README, The manager's binaries; the helper image by digest, option (a),
  its build the entry below; the service set up by `gitlab-runner install` as upstream's package does, not a unit file
  kept here). Moot since #113, which deleted the runner pools and their manager. What: both built from source with go1.27.4 by `ci/tools.sh` (`srcbuild`, #39: arm64,
  CGO off, `-trimpath`, upstream's ldflags, x/net v0.62.0 and klauspost/compress v1.20.2), pinned by commit and
  SHA-256 in `stacks/ci/main.tf`; uploaded by the ci stack to a bucket in tacplus-ci only the manager's account
  reads, by content-addressed names; `manager-startup.sh` installs the binary and our own systemd unit from there by
  SHA-256, with no deb and no apt at boot; the helper image pinned by digest, its own build a follow-up; then the
  `GO-2026-6859` entry and the runner's and plugin's x/net and klauspost/compress entries go. Two lands: build and
  bucket, then the switch. Why: upstream's v19.5.2 and v1.3.1 are built with go1.26.10 (GO-2026-6859), whose
  exception expires 2026-11-25, and Jody's rule on #39: nothing the VMs run comes from upstream at boot.
- **The jobs' helper image built here** (looper, #40, 2026-11-11; option (b) of #40's design). Moot since #113, which deleted the runner pools and their manager. What: build
  `gitlab-runner-helper` from the runner's pinned commit with the Go `ci/runner.sh` uses, its image from upstream's
  Dockerfile on a pinned base, pushed by digest to an Artifact Registry repository in tacplus-ci that only the pools'
  accounts read (the `no-account` pools would need one, or the repository a public-access rule this repository refuses
  today), and `runner.helper_image` that digest; `bin/scan/` scans the helper too. Why: #40 keeps upstream's helper
  (go1.26.10, GO-2026-6859), pulled by digest from registry.gitlab.com at each job's start: nothing from upstream at the
  manager's boot, but the job containers still run upstream's Go. It needs an image build in this pipeline (Cloud
  Build, or the cluster's builds, #20). Since #44 (2026-11-12): tacplus-dev/cluster#21 builds the v19.5.3 helper (the
  hub's decision, its `runner-images` job, into `ci-images` in tacplus-dev); once it is published, `runner.helper_image`
  is its digest, and this entry is that move.
- **Drop the runner's and the plugin's Go and module bumps** (looper, #40, 2026-11-11). Moot since #113, which deleted the runner pools and their manager. What: when a GitLab Runner and
  a fleeting-plugin-googlecloud release are built with a fixed Go and require x/net >= v0.62.0 and klauspost/compress
  >= v1.20.2, move `stacks/ci/main.tf`'s `runner` pins to them and drop `ci/runner.sh`'s `go get`s (keep building them
  here: the manager still installs from the bucket). Why: our builds are upstream's source with newer dependencies than
  upstream tested.
- **fleet-seatrials' test IdP on what #32 makes** (looper, #32, 2026-11-09). What: fleet-seatrials#27's `test-idp/apply.sh`
  keeps its seeds in `test-idp-seeds` (`gcloud secrets versions access latest`, and `versions add` the first time),
  not as GitLab variables written with `TEST_IDP_GITLAB_TOKEN`; orders `idp.test.tacplus.dev` by DNS-01 in
  `acme-challenge-idp-test-tacplus-dev` into `tls-test-idp` (its ACME account key in `acme-account-test-idp`); and no
  longer writes the A record of `idp.test.tacplus.dev`, nor needs `dns.admin` on the zone `tacplus-dev`: this pipeline
  writes it (#13), and test-idp-deploy holds no role on that zone. `TEST_IDP_CLIENT_SEED`, which seatrials' own jobs read
  too, would need `secretAccessor` for seatrials-deploy on a secret of its own: not in #32. Why: the issue names these
  as the dev stack's, and the job is fleet-seatrials'; the names are the dev stack's output `deployments`.
- **Jody's Console view of the Google sign-in secret** (looper, #37, 2026-11-11). What: once Jody has added the first
  version of `google-signin-seatrials`, see whether the Console's Secret Manager page opened as
  `GCP_GOOGLE_SIGNIN_ADDERS`' account, which holds only `secretVersionAdder` on the secret, lets it add a version; if
  it does not, give the adders `roles/secretmanager.viewer` on that secret too (metadata, never a value), as the
  init-secrets account's, or say gcloud is the way in the README. Why: #37 asked for `secretVersionAdder` alone, which
  has no `secrets.get`, and the Console may need it to show the page; gcloud's `versions add` does not.
- **seatrials' pipeline reads the anthropic stack's output** (looper, #34, 2026-11-11). What: fleet-seatrials' deploy
  takes `llmproxy`'s IDs (rule, account, workspace, organization) from this pipeline's output (`stacks/anthropic`,
  `llmproxy`) instead of the copy in `deploy/bootstrap/services/llmproxy.yaml`. Why: one source for the IDs; a second
  deployment's llmproxy then needs no hand-copied IDs either.
- **The anthropic provider's next releases** (looper, #34). What: ippontech/anthropic releases nearly daily; bump
  `ci/anthropic-provider.sh` (version, commit, SHA-256s) and `ci/lock.sh` when a release fixes something we use or the
  security job finds a vulnerability. Why: a pin left alone ages; a bump is a reviewed commit like any other.
- **The seatrials issuer's JWKS** (looper, #34). What: the issuer `seatrials` shows Failing until the deployment serves
  its discovery document; once it does, set `jwks_polling_disabled = false` on the llmproxy issuers so that a paused
  poller is re-enabled by the next apply. Why: Anthropic pauses polling after repeated failures, and today nothing
  turns it back on.
- **Drain the old runner manager before it goes** (looper, #46, 2026-11-12). Moot since #113, which deleted the runner pools and their manager. What: on a new build, the old manager
  stops taking jobs and finishes its running ones before it is deleted: a shutdown that sends gitlab-runner SIGQUIT
  (graceful) rather than SIGTERM (which aborts its jobs), or a step between the create and the delete (a
  `terraform_data` the old instance's destroy depends on, waiting until it has no job). Why: `create_before_destroy`
  keeps the fleet up, but the jobs on the old manager are still lost, `apply:ci`'s own among them, which can leave
  the state locked (README, Never without a manager). Done by #48 (2026-11-12): the stack forgets the old manager,
  which drains on SIGQUIT and deletes itself.
- **Two managers on the same groups, briefly** (looper, #46). Moot since #113, which deleted the runner pools and their manager. What: check how the new manager's autoscaler treats
  the VMs the old one made in the same managed instance groups during the overlap (adopted, or removed as unknown),
  and if it removes busy ones, give a new build its own groups or pause the old runners first. Why: the overlap is
  a minute or two, but it is new with #46. Answered by #48 (2026-11-12): it removes them, busy or not (it cannot
  resume another's jobs); the new manager now starts only once the old one has gone.
- **A shorter handoff between managers** (looper, #48, 2026-11-12). Moot since #113, which deleted the runner pools and their manager. What: while the old manager drains, no new job
  starts anywhere (the new one waits on its groups). With quota for two fleets, a new build could get groups of its
  own (named by the build, forgotten with its manager, which deletes them once drained) and take jobs at once. Why:
  the queue waits for the old manager's longest job, up to a looper's four hours; today CPUS_ALL_REGIONS (32) holds
  one fleet only. #51 (2026-11-13) caps that wait at 30 minutes by cutting the jobs still running then; this would end
  it, and the cut with it.
- **Retry a looper job cut by a manager handoff at once** (looper, #51, 2026-11-13). Moot since #113, which deleted the runner pools and their manager. What: add `runner_interrupted`
  to the `retry: when:` of tacplus-dev/looper's jobs (`ci/looper.gitlab-ci.yml`, `ci/tacplus-dev.gitlab-ci.yml`, now
  `[runner_system_failure, scheduler_failure, unknown_failure]`). Why: at the handoff's cap the old manager's
  gitlab-runner (19.5.3) aborts its jobs as `runner_interrupted`, not `runner_system_failure` (`common/build.go`), a
  reason GitLab accepts in `retry: when:`; today the kicker starts them again on its next pass, which works, but a
  retry keeps the job's place and its pipeline. A change in tacplus-dev/looper: a feature there, for Jody. Since #54
  (2026-11-13) the cloud pipeline's handoff job runs them again 35 minutes after `apply:ci`, as the gitlab stack's
  token's user (`ci/handoff.sh`); their own retry would do it within seconds of the cut, as their own user, and the
  handoff job would find them already run again.
- **The handoff job's token of its own** (looper, #54, 2026-11-13). Moot since #113, which deleted the runner pools and their manager. What: give `ci/handoff.sh` a GitLab token of its
  own (Maintainer of tacplus-dev, `api`: what listing a runner's jobs, a force-cancel and a retry need), in Secret
  Manager, made and rotated by the pipeline, instead of the gitlab stack's Owner token. Why: the handoff job reads
  and acts on jobs only, and needs no Owner rights; and the jobs it runs again run as that token's user, which a
  token of its own would name plainly in their logs. Needs the token made (decisions/secrets-by-pipeline-2026-11-05.md).
- **Drop the `removed` block of `terraform_data.manager_config`** (looper, #47, 2026-11-12). Moot since #113, which deleted the runner pools and their manager. What: once an `apply:ci`
  of it has succeeded (the state no longer holds the resource), delete the block in `modules/projects/ci/runners.tf`
  and the half of `tests/ci_plan_test.sh` that needs it. Why: it is a no-op after that apply, kept only until the one
  state that holds the resource has forgotten it.
- **A plan test from the live state's shape, for every removal** (looper, #47). What: when a change removes a
  resource that others depend on (a `replace_triggered_by`, a `depends_on`), plan it from a state that still holds the
  old dependencies, as `tests/ci_plan_test.sh` does for the manager: `removed` (forget) for what has no remote object.
  Why: the stacks' tests plan from an empty state, where a removed resource's destroy is no node, and #46's removal
  reached main and failed only on `plan:ci` against the real state.
- **Spread the shared pool over the region's zones too** (looper, #49, 2026-11-12). Moot since #113, which deleted the runner pools and their manager. What: `zones` on `shared` (and
  `deploy`, `cluster`), as on `build`. Why: on-demand t2a in us-central1-b ran out the same day (the shared pool came
  back about 18:05Z); #49 spread only the build pool, as asked. A regional group's VMs are in other zones than the
  manager's, which changes nothing for the runners (one regional subnet, NAT and firewall by tag), but replaces the
  always-on VMs once, so it wants its own apply window.
- **Another arm64 shape for the build pool** (looper, #49). Moot since #113, which deleted the runner pools and their manager. What: the regional group's instance flexibility (t2a and
  c4a, both arm64, the same COS image), so a stockout of one series still makes a VM. Why: all three zones can run out
  of spot t2a at once. c4a takes Hyperdisk only, not pd-standard: the template's disk changes with it, and the quota.
- **A creation timeout in fleeting upstream** (looper, #49). Moot since #113, which deleted the runner pools and their manager. What: propose to gitlab-org/fleeting that an instance
  creating longer than a set time be removed (the provisioner keeps it forever today), and drop `runner-reap` once our
  build has it. Why: every googlecloud (and other) plugin user meets a VM stuck on a stockout; the reaper does it from
  outside the runner, by polling.
- **The tacplus full gates off spot, or split** (looper, #53, 2026-11-13; Jody's yes with numbers; (b) done by #55,
  Jody 2026-11-13: the build pool on demand; (c) still open). What:
  one of (a) a `build-long` pool: one on-demand t2a-standard-8 from zero (`idle_count = 0`, `max_instances = 1`,
  `idle_time = "15m"`, 450 GB pd-standard, tags `arm64`, `build-long`), for the tacplus full-gates job alone, which
  tacplus-dev/looper's `ci/build.gitlab-ci.yml` would tag `build-long`; about $0.31/h while it runs (spot is about a
  third of that), so about $1.00 a 3 h 15 m run instead of about $0.30, and $0 while none runs (its VM and disk go); 8 more
  CPUs, which needs CPUS_ALL_REGIONS raised from 32 to 40 at least (#55: the pools use all 32), and `ci_cpus.quota`
  with it; (b) the whole build
  pool on demand: about 3x its cost while it builds, the same 16 CPUs, and on-demand t2a runs out too (us-central1-b,
  2026-11-12); (c) no capacity change: the full gates split (tacplus-dev/tacplus, tacplus-dev/looper) into jobs of
  under an hour each, so a reclaim costs one part; the looper's retry then reruns the part. Recommended: (c) for
  good, with (a) until it lands. Why: a spot VM is reclaimed at any time, and a 3-hour job on one rarely finishes
  (job 17995954848 lost its VM 3 h 12 m into a 3 h 15 m run); the 11-hour timeout (tacplus-dev/looper#140) does not
  help.
- **The CPU quota under the pools' peak** (looper, #53, 2026-11-13; done by #55: the pools sized under 32, and a
  test refusing pools over it). What: CPUS_ALL_REGIONS raised from 32 (read by the hub on 2026-11-13; the settings
  said 48) to 64, or the pools sized under 32. Why: the pools as configured needed 45 to 46 CPUs (shared 3x8, build
  2x8, cluster 4, the managers 1 to 2, deploy 4 more while one runs); at 15:48Z 30 were in use and the second build VM
  sat `CREATING` on `QUOTA_EXCEEDED`; the drift's pool check (`ci/pools.sh`) reports the quota once it is 80% used.
- **The pool check more often than nightly** (looper, #53). What: a schedule of its own (hourly) running only
  `ci/pools.sh`, without the tools job's builds, filing its own issue while a pool cannot make a VM. Why: the drift is
  nightly; a stall like #53's is seen the next night unless someone runs the schedule.
- **A CI image without the C toolchain, or Debian's kernel headers accepted by rule** (looper, #59, 2026-11-14). What:
  the CI image need not carry `linux-libc-dev`: nothing built here needs it (every Go build in `ci/` is
  `CGO_ENABLED=0`; no C is compiled), and no kernel from it runs (the jobs run on the runner VM's COS kernel). But
  tacplus's build image cannot drop it: it comes by `libc6-dev` and `build-essential` (tacplus `images/base.packages`),
  which the image's own C, Rust and Swift builds need. So the choice is (a) a CI image of this repository's own, from
  `debian:trixie-slim` with only what the gates and the plan/apply jobs use (OpenTofu and the tools are fetched by
  `ci/tools.sh` anyway), built and pinned by digest as `build.lock` pins tacplus's today, or (b) keep tacplus's image and
  take each kernel advisory batch as a re-pin once tacplus rebuilds (tacplus-dev/tacplus#711, as #554). Recommended:
  (a), if this repository may build an image (it needs an image build in this pipeline, as the helper image's proposal
  above). Why: Debian's kernel advisories come every few weeks, and each one turns the security job red on main, which
  skips every plan and apply (#59: six HIGH CVEs in `linux-libc-dev` 6.12.116-1, fixed in 6.12.117-1, DSA-6628-1),
  until tacplus rebuilds and this repository moves its digest. (b) is what #59 did: tacplus#711 rebuilt every line
  within two hours of the red job, and the pin moved to build:2.6.12 the same morning; the job was red, and every
  plan and apply skipped, for the hours between. This changes nothing in the scan's policy.
- **The pool VMs' and the manager's journals in Cloud Logging** (looper, #61, 2026-11-15). Moot since #113, which deleted the runner pools and their manager. What: a logging account
  for the pools' VMs (`logging.logWriter` only, no other right: today `service_account = false` on most pools) or COS's
  `google-logging-enabled`, and the Ops Agent (or journald forwarding) on the runner manager. Why: a pool VM is deleted
  after `idle_time` and the manager's gitlab-runner journal stays on it, so #61's two failed helper pulls left only the
  job trace; the cause could not be shown from the VM's own evidence, and the hub logs in to no VM.
- **The SSD quota raised, the build pool on pd-balanced, the shared share back to 12 GB** (looper, #63, 2026-11-15).
  Moot since #113, which deleted the runner pools and their manager. What: `SSD_TOTAL_GB` in us-central1 raised from 500 to 1500 or so (a request to Google, Jody's; then
  `ci_disks.ssd_quota_gb`), then the build pool's 450 GB disk pd-balanced like the shared pool's (four builds share
  it: 337 read and 675 write IOPS, 54 MiB/s today, against 3000 IOPS and 140 MiB/s), and the shared pool's job share
  back to 12 GB (8 since #63, to fit two 154 GB disks, deploy, cluster and two managers in 498 of 500). Why: #63's
  cause was a pd-standard disk shared by a VM's jobs and its Docker, and the build pool is the same shape; the shared
  pool fits the quota only with 2 GB to spare, which the drift's quota check reports from 80% used.
- **The pool check reads the VMs' load** (looper, #63). Moot since #113, which deleted the runner pools and their manager. What: `ci/pools.sh` also reads, for each pool VM, Cloud
  Monitoring's `compute.googleapis.com/instance/disk/throttled_write_ops_count` and `throttled_read_ops_count`
  against `write_ops_count` and `read_ops_count`, and `instance/cpu/utilization`, over the last 24 hours (the
  Monitoring API, `gcloud auth print-access-token`, curl and jq; a stub for `tests/pools_test.sh`), and reports a VM
  whose disk was throttled, say, a tenth of an hour or more. Why: on #63 nobody but the pipeline and the hub could
  read the VM, and the looper named the cause from `/proc` inside a job container on it; a reported throttled disk
  would have named it the morning before. Memory needs an agent COS does not run: a job's own `/proc/meminfo` is the
  only memory reading, and the looper's recap could log it.
- **What writes a terabyte a day on the shared VM** (looper, #63). Moot since #113, which deleted the runner pools and their manager. What: find what the shared VM writes (1.18 TB in
  its first 30 hours on 2026-11-15, about 11 MB/s sustained, 37 MB/s in a 120 s sample with 16 jobs: Docker's
  json-file logs of the jobs' output, the loopers' checkpoints and transcripts, the tools' caches, or the overlay's
  copy-up), and cut what need not be written (a `tmpfs` for a cache, a `log-opts` size, fewer checkpoints). Why: the
  writes are what filled the pd-standard disk's queue on #63; pd-balanced serves five times the bytes, and the same
  writes would fill it at about 70 jobs; less written is a cheaper disk and a faster job.
- **build and control registered by the gitlab stack too; the hand adders dropped** (looper, #64, 2026-11-16). What:
  the gitlab stack registers tacplus-dev/cluster's `build` and `control` runners as it registers `infra` (#64: a group
  runner each, tags from their files, `control` and `build` unprotected, paused until cluster's `apply` has them), and
  writes each token's version as it writes `infra`'s; then the dev stack's `secretVersionAdder` binding and
  `GCP_RUNNER_TOKEN_ADDERS` go (`runner_token_adders` empty, the variable unset), and the hub's step 7 in cluster's
  README is this pipeline's. The hub's two registrations of 2026-11-05 (GitLab's 58541760 and 58541761) are adopted
  by `import` blocks, as the cluster pool's enablement is, or replaced by new ones with a pull request in cluster
  moving each `tacplus.token` to version 2. Why: the hub does not hand-copy runner tokens (Jody, 2026-11-16, #64); today
  `build`'s and `control`'s were typed once, and the adders' role is the one write grant to a person this pipeline makes
  (**The runners' token adders' account**, above). `infra` already shows the pattern.
- **apply:gitlab after the secrets it writes to** (looper, #81, 2026-11-19). What: `apply:gitlab` writes a version
  to a secret the dev stack makes (`gitlab-runner-infra`, #64; `gitlab-runner-kick`, #81; `gitlab-runner-build-report`, #93; `gitlab-runner-build-light`, #100; `gitlab-runner-manager`, #106; `gitlab-runner-nightly`, #116), but `plan:gitlab` needs
  `apply:ci` alone, so on the pipeline that adds a runner and its secret together it may reach the version before
  `apply:dev` has made the secret, and fail after registering the runner (a retry writes it). Either the secrets move
  to a stack `apply:gitlab` already follows, or the gitlab stack makes its own runners' secrets (its rights on dev are
  the folder's `secretmanager.admin`), with `cluster-admin-pipeline`'s binding. Not a `needs: [apply:dev]`: the
  break-glass (README, The cluster pipeline) runs `apply:gitlab` when `apply:dev` cannot reach the control plane. Why:
  a red `apply:gitlab` on a land that is right, and a hand retry.
- **The switch-over to `infra` is a commit** (looper, #64, 2026-11-16; built by #66, 2026-11-16: `stacks/gitlab/main.tf`
  unpauses `infra` and pauses the `cluster` and `deploy` pools, `contains(["cluster", "deploy"], k)`; README, The cluster
  pipeline, says why, and the break-glass if `infra` takes no job). Left: one cloud and one cluster pipeline green on
  `infra` (the hub, on #66), then #11 removes the pools' runners and VMs.
- **A guard against a pipeline replacing the cluster it runs in** (looper, #66, 2026-11-16; Jody's question 4 of #66's
  design, unanswered). What: `ci/policy.sh` refuses a plan of `dev` that replaces or deletes the cluster, its normal
  pool or the `ci` namespace, unless the hub opts in for that pipeline (a protected variable, say). Why: since #66 the
  `cloud` and `cluster` jobs run on `infra`, in that pool: such a plan stops its own job mid-apply, and with `infra`
  gone no job takes the fix (README, The cluster pipeline, the break-glass). Not built: a feature, needing design.
- **The seatrials jobs' first KMS sign as themselves** (looper, #68, 2026-11-16). What: decide whether fleet-seatrials'
  jobs sign the `tacplus-reader` JWT as their own federated identity (then the dev project enables `cloudkms.googleapis.com`
  as a consumer and the stack grants it on the key, modules/projects/ci/github-apps.tf) or always as the reader's service
  account (then fleet-seatrials' cert job stops trying as itself first). Why: today every such job logs `KMS API has not
  been used in project` before it falls back to the reader's account, which works (fleet-seatrials#48's first deploy).
- **The latest audit report at a stable address** (looper, #77, 2026-11-17). What: the `audit` job also writes
  `audit.json` and `audit.md` where the latest is always found, red or green, whatever ran on `main` since: a GitLab
  generic package version `latest` of this project, say, or an object in a bucket of `tacplus-ci` the hub reads. Why:
  `jobs/artifacts/main/download?job=audit`, the address the issue gave the hub, answers from `main`'s latest
  successful pipeline only, so a red audit's report, and the hour after a push's or the drift's pipeline succeeds (no
  `audit` job in it), are read by the job's ID instead (README, The hub's audit), two calls rather than one.
- **The hub's audit files what it finds** (looper, #77). What: on an exposure finding, the `audit` job also files (or
  comments on) an issue here, as the drift job does (`ci/drift.sh`, tacplus-reader), once per finding. Why: today a red
  hourly job is seen only by whoever reads the pipeline or the hub's report.
- **The pipeline's owner of the projects it created** (looper, #78, 2026-11-18). What: read `tacplus-ci`'s and
  `tacplus-dev`'s IAM policies for `roles/owner` to `cloud-admin-pipeline` (Resource Manager makes a project's creator
  its owner: `roles/resourcemanager.projectCreator`'s own description), and, once the host's least set (README, What
  the host organization provides) is granted and an apply of each stack has passed on it alone, remove it: an
  authoritative `google_project_iam_binding` of `roles/owner` to nobody but the people the projects name, or a drift
  finding on any service account holding owner or editor in either project (`ci/audit.sh`). Why: #78 took owner off the
  folders and out of every plan, but a project-level owner from its creation would still give the pipeline everything
  in its two projects, unseen by the plan check; removed before the folder grants are live, it would lock the pipeline
  out of them.
- **The host's grants narrowed further** (looper, #78). What: once an apply of each stack has passed on the least set
  alone, try `roles/resourcemanager.folderCreator` with `roles/resourcemanager.folderIamAdmin` for `folderAdmin`, and
  the compute roles the stacks use (`instanceAdmin.v1`, `networkAdmin`, `securityAdmin`, `loadBalancerAdmin`) for
  `compute.admin`, each confirmed by a plan and apply before the host drops the wider one. Why: #78 chose predefined
  roles that cover each stack's resources with certainty, since no apply could be run to prove a narrower one.
- **A break-glass to the dev control plane that opens nothing** (looper, #79, 2026-11-18). What: GKE's DNS-based
  control-plane endpoint (`control_plane_endpoints_config.dns_endpoint_config`), IAM-gated, as the hub's way in when
  the `infra` runner is down, or the runner VMs' pipelines go through a Connect Gateway, instead of opening the IP
  endpoint to the runners' NAT address by hand (README, The cluster pipeline, the break-glass). Why: since #79 only the
  cluster's own nodes and pods reach the control plane, so repairing `infra` from outside needs a hand change that is
  public while it lasts. A decision for Jody (the DNS endpoint answers from the internet, behind IAM).
- **The cluster autoscaler's events in the audit job** (looper, #85, 2026-11-20; waits on a decision there). What:
  `ci/hub-audit.sh` reads the last hours of `container.googleapis.com/cluster-autoscaler-visibility` (each
  `noDecisionStatus.noScaleUp`: the pool, zone and reason per rejected or skipped node pool; each `resultInfo` scale-up
  error, joined to its decision's pools) into `audit.json` and `audit.md`. Recommended read: a log view
  `hub-audit-autoscaler` on each project's `_Default` bucket, filter
  `LOG_ID("container.googleapis.com/cluster-autoscaler-visibility")`, and `roles/logging.viewAccessor` to hub-audit
  conditioned on that view alone, `ci/policy.sh` refusing it any other log grant or a wider filter; it needs a new
  host grant to cloud-admin-pipeline (`roles/logging.configWriter`, for the views) before its apply. The other way,
  `roles/logging.viewer` to hub-audit, needs no host grant but lets it read every job pod's output, unmasked, where a
  secret can be. Why: on 2026-11-20 the spot pool's no-scale-up reason was inferred, not read (#85).
- **The Admiral's credentials** (looper, #84, 2026-11-20; tacplus-dev/admiral#5, Jody's option A): `promoted`
  2026-11-20 (ROADMAP.md, Next) and built in #84 (README, The Admiral's credentials). What: a workload identity provider
  for the Admiral's fleet kernel's issuer, admitting only its SPIFFE ID; a service account `admiral` only that subject
  becomes; the `tacplus-admiral` App's import-only KMS key, `admiral` its only signer; a secret `admiral-triage-gitlab`
  with no version, `admiral` its only reader, Jody adding the triage project's access token; outputs naming them for
  the Admiral's Config. Why: the Admiral files issues holding no long-lived secret in its config.
- **The cluster autoscaler's events in the audit job, switched on** (looper, #85, 2026-11-20). What: once the host
  organization grants `cloud-admin-pipeline` `roles/logging.configWriter` on the parent folder (Jody's step as host;
  README, What the host organization provides), a commit of its own sets `modules/settings`' `autoscaler_log` to `true`:
  `apply:ci` then makes the view `hub-audit-autoscaler` on each project's `_Default` bucket and hub-audit's
  `roles/logging.viewAccessor` conditioned on it alone, and the next `audit` reads the autoscaler's events. Then check
  that a run's `autoscaler.read` is `true` with no error (the conditional grant suffices for `entries.list` on the
  view, which no test here can prove). Why: #85 landed the view, the grant and the audit's reading gated off, so that
  no `apply:ci` fails before the grant (Jody's decision, option A: never `roles/logging.viewer`, as a job's output may
  hold a secret).
- **The audit's C4A CPU quota, from Cloud Quotas** (looper, #85, 2026-11-21): done by #88 (the audit's Quotas table reads
  `CPUS_PER_VM_FAMILY` C4A and `HDB_TOTAL_GB` from Cloud Quotas, as hub-audit with `roles/cloudquotas.viewer`). What: `ci/hub-audit.sh` reports
  `C4A_CPUS` as `-` because the region's Compute Engine quotas (`regions.get`'s `quotas`) list no such metric; read the
  per-series CPU limit and usage for the region from the Cloud Quotas API (`cloudquotas.googleapis.com`, the
  `compute.googleapis.com` service's quota infos) instead, if hub-audit's roles reach it, or say in `audit.md` that
  the region lists none. Why: on 2026-11-21 the spot pool stayed at 2 of 5 nodes with a gates pod Pending across every
  C4A zone, and the hub could not rule out a C4A quota from the artifact (#85).
- **tacplus-ci's quotas as preferences too** (looper, #88, 2026-11-21). What: ask `CPUS_ALL_REGIONS` and
  `SSD_TOTAL_GB` in us-central1 of `tacplus-ci` as Cloud Quotas preferences computed from the runner pools (as the dev
  stack does for its node pools, README, The node pools' quotas), in place of `modules/settings`' typed `ci_cpus.quota`
  (32) and `ci_disks.ssd_quota_gb` (500), which the ci stack's test keeps the pools under. Why: today a pool that needs
  more is a request to Google by hand and then a commit; a preference makes the raise the same commit as the pool's,
  and the build pool's pd-balanced (PROPOSALS above) waits only on that.
- **The quota preferences' IDs confirmed by their first apply** (looper, #88, 2026-11-21). What: once `apply:dev` has
  made them, check that `HDB-TOTAL-GB-per-project-region` is the Cloud Quotas ID of `HDB_TOTAL_GB` (Compute's IDs
  follow `<METRIC>-per-project-region`; `CPUS-PER-VM-FAMILY-per-project-region` with `vm_family` `C4A` is Google's
  documented one) and that the audit's Quotas table reads both, with the granted value. Why: no credentials here could
  list the service's quota infos before landing; a wrong ID fails `apply:dev` on that preference alone.
- **The audit checks the Admiral's GitLab user belongs to nothing else** (looper, #89, 2026-11-21; Jody's decision).
  What: the nightly drift (or the hourly `audit`) lists the GitLab.com user `tacplus-admiral`'s memberships (projects
  and groups, through the API, as a reader) and reports any but Reporter of the triage project (README, The Admiral's
  credentials, step 2). Why: its membership is a manual invite, not a pipeline (#89), so nothing else would notice the
  user being added somewhere else, where its `api` token would reach too.
- **The security job sees advisories the Go vulndb lacks** (nightly scan, #98, #99, 2026-11-23). What: besides
  `govulncheck -mode=binary`, `ci/security.sh` runs OSV-Scanner over every pinned Go binary's module list (each binary's
  `go version -m` build info, or OSV-Scanner's Go-binary extraction of `bin/`), so the job also reports GHSA-only
  advisories, those with no `GO-` id yet. They are module-level, with no symbol filter, so they are listed, and fail only
  by the policy (HIGH or CRITICAL with a fix). Why: govulncheck reads only vuln.go.dev. GHSA-mgcc-cww5-fp2q (HIGH,
  go-jose v4.1.4 in OpenTofu 1.13.2, #98) and GHSA-q7gw-24fr-5p69 (otel, seven binaries, #99) were published weeks
  ago with fixes and have no `GO-` id. The job passed with them, and only the nightly agent scan found them.
- **Exceptions scoped by `where`** (looper, #99, 2026-11-23). What: looper-scan now reads a `where` on an exception
  and warns on each entry without one ("it accepts <id> in every file"). Since #103 `ci/security.sh` and
  `tests/providers_test.sh` accept it too (looper-scan's path glob, on the finding's binary or file), and #103's
  GO-2026-6975 and GO-2026-6984 entries use it; left: scope each older entry to the binaries it names (one entry a
  binary: GHSA-q7gw-24fr-5p69's six pins, `bin/tofu` for OpenTofu's x/mod, grpc and x/net ones, and so on). Why: #99's
  decision asks for an exception "for that pin only", which today only its reason can say: the entry would accept the
  same id in any other pin, the runner's included.
- **GitLab Runner built with saracen/fastzip v0.2.1** (looper, #103, 2026-11-24). Moot since #113, which deleted the runner pools and their manager. What: add
  `github.com/saracen/fastzip@v0.2.1` to `ci/runner.sh`'s `deps` (GO-2026-6984: its Extractor follows an existing
  symbolic link out of its chroot), with the new `runner_sha256` in `stacks/ci/main.tf` and its plan test (and so a
  new manager name), in one release with tacplus-dev/cluster's runner and helper images (its `gitlab-runner/pin.yaml`
  build:, which `gitlab-runner/fetch.sh` requires to have cloud main's runner SHA-256), and drop the exception. Why:
  #103 accepted it 14 days (until 2026-12-08) rather than move the runner's SHA-256 alone, which would turn cluster's
  gates red while seatrials waited on its apply; the helper image, which does the extracting, carries v0.2.0 too.
- **What the ci stack deploys, scanned as shipped** (looper, #101, 2026-11-24; tacplus-dev/looper#225). Moot since #113, which deleted the runner pools and their manager. What: since
  #101 every pin of `ci/security.sh` is `tooling` (reported, never failing), as #101 and Jody's direction on #103 have
  it, GitLab Runner and its fleeting plugin (`bin/scan/`) among them; give those two, and the runners' default and
  helper images (deployed by digest, today not scanned here), the scope `shipped`. Why: they are not CI tools here but
  the service cloud deploys (`ci/runner.sh`, the manager), holding the runner tokens and running every tacplus-dev job;
  the decision's "shipped" includes "the images it publishes or deploys". Needs Jody's decision.
- **The tooling-only exceptions dropped** (looper, #101, 2026-11-24). What: remove the `security-exceptions.yaml`
  entries that accept only tooling findings (today all of them), leaving those findings reported, unexcepted, under
  "CI tooling (reported, never failing)". Why: since #101 they no longer gate a land, but an expired one still fails the
  job (2026-12-03, 12-04, 12-06, 12-08, 12-23), so each would stop the applies again unless the nightly fixer renews it
  (decision item 3).
- **The CI image pinned at a dated build tag, a floating one refused** (looper, #102, 2026-11-23; looper#226): `promoted`
  2026-11-26 (ROADMAP.md) and built in #102 (README, How a change flows; the pin moved to build:20261126-57a6521). What:
  `tests/ci_test.sh` requires `default.image` (and `build.lock`, the same ref) at a tacplus line's dated build tag,
  `build:<YYYYMMDD>-<commit>@sha256:…`, and fails a floating `build:X.Y` one, which its `[0-9.]+` accepts today; in the
  same commit both pins move off `build:2.6@sha256:8cf5ff08…` to the 2.6 line's newest dated tag at its digest
  (`20261123-ef62327`'s, the same digest if it still resolves to it). Why: looper#226's nightly re-pin writes a dated tag,
  which the test refuses, so every such land here would come back red; and `2.6` moves on every rebuild, so the label
  stops naming what runs (cluster#54).
- **The GitHub gates' container at the CI image's dated tag** (looper, #102, 2026-11-26). What:
  `.github/workflows/gates.yml`'s `container.image` still names `build:2.6@sha256:72fcd044…` (build:20261123-57a6521's
  digest) while `build.lock` and `default.image` moved to `build:20261126-57a6521@sha256:cd01058d…` in #102 and to the 2.8
  line's `build:20261202-7b5a97d@sha256:94122edc…` in #152 (whose issue lacks `looper:workflows`); a person
  (or a credential with the workflows permission) moves it to the same ref, and `tests/ci_test.sh` could check it
  matches `build.lock` too. Why: the looper's credential may not push under `.github/workflows/`, so #102 left it, and
  looper#226's nightly re-pin, which moves every file naming the ref, hits the same refusal here.
- **The looper pool to 4** (looper, #107, 2026-11-24): `promoted` 2026-11-24 (tacplus-dev/roadmap ROADMAP.md) and
  built in #107 (README, The node pools; the module test's fixtures stay at 2). What: `stacks/dev/main.tf`'s `looper` `max_nodes` 2 -> 4
  (c4a-standard-2, on demand, from 0), with a comment line recording Jody's yes of 2026-11-24. The quota preferences
  already follow from the pools (#88): C4A CPUs 46 -> 50 (asked 56), Hyperdisk Balanced 1400 -> 1600 GB (asked 2000).
  The work is in the stack test's quota assertion and the README's pool and quota paragraphs. Open (#107's design): the
  new monthly ceiling (about $260 at most, against #95's $130), whether the module test's fixture moves too, and
  whether tacplus-dev/cluster's `gitlab-runner/pool.yaml` mirror waits for Google to grant the quotas and not only for
  cloud's apply. Why: on 2026-11-24 at 19:59Z the control runner was at its 17 (cluster#53) with 18 jobs pending, 5 of
  them managers; the pool's maximum of 2 is the bound.
- **The reserved machines' own apps** (looper, #111, 2026-11-26; 2026-11-27). What: when Jody chooses to, Jody creates
  the GitHub Apps `tacplus-check` and `tacplus-merger` (their permissions as tacplus-dev/looper#249 and #251 state
  them; the merger as the bypass actor of main's ruleset in place of `tacplus-manager` once the managers retire).
  Their IDs go into `github_apps`, with `import` true, their keys are imported as #19's were, and `reserved_vms`'
  `key` moves to them: the checks' login (`LOOPER_CHECK_LOGIN`, the merger's gate) follows. Why: a tightening, not a
  blocker (the hub, for Jody, 2026-11-25): until then all three machines sign as `tacplus-manager`, beside the
  managers' jobs and no looper VM. That app then needs **Commit statuses** and **Pull requests** (read and write) as
  well as its Contents and Issues, for the check's token (tacplus-dev/looper README, the apps): a setting on the app,
  its owner's. Until it holds them, GitHub refuses the check's token, so a check machine the merger's machine starts
  fails, stops after its fifth failure, and is started again only after a backoff (15 minutes, doubled, to 6 hours):
  no check runs, and the merger's gate stays closed.
- **Right-size the reserved machines from the measured peaks** (looper, #111, 2026-11-27). What: once the rolling
  check has run the full gates on `check-tacplus` (8 CPUs, 100 GB) and `check-tacplus-dev`, size them from the peaks
  tacplus-dev/looper#249 posts: more CPUs for tacplus's only if its gate groups need them (a quota raise or fewer
  looper VM CPUs then: C4A is at 24 of 24), and the disks from the cache's use. Why: the sizes are what the quotas
  admit today, not a measurement.
- **The orchestrator's question without a clone per check** (looper, #111, 2026-11-27). What: `looper-check needed`
  fetches main into the merger's cache (`needed/`) to read its build pin; a forge-only form (main's head and its
  `build.lock` through the API) would keep the merger's 30 GB disk from holding every repository's clone. Why: the
  merger's machine runs it every minute for each check machine at rest; tacplus's clone is the large one.
- **The model's own containers cut off from the metadata server too** (looper, #111, 2026-11-26). What: on a looper
  VM, run the report's model (today in the main container, on the host's network) behind the same refusal as the
  build containers. That means its own network namespace, or a metadata proxy that serves only what the looper's
  parent needs (the model token's read and the App key's signing). Why: #111 cuts off only the containers started
  through the socket (the panel's finding 5, as asked). Model-written code that the model runs directly in the main
  container can still mint the VM account's tokens, which read `looper-model-token` and sign with `tacplus-looper`.
- **tacplus's registry and its publish identity as code** (looper, #112, 2026-11-26). Moot since #148: the tag releases
  publish to tacplus-ci's `releases` through `tacplus-dev-build-tags`, both code here, and the build image's path stays
  ghcr.io's, so no `tacplus.lock` moves. What: a stack here holding the
  registry `tacplus` the releases publish to, its Workload Identity pool and provider and the `artifactregistry.writer`
  binding (tacplus-dev/tacplus#223's, made by hand in jody1-328023; #112 has the hub widen the provider by hand to admit the
  build project's protected `main` in the protected environment `registry`), so the drift job sees them and a change
  to them is a commit. Why: today the README's commands are their only record. It belongs to moving off jody1-328023
  (ROADMAP.md, Later), and it changes the published image path that every `tacplus.lock` pins, so it needs its own
  design.
- **Retire tacplus-ci's runner pools and their manager** (looper, #113, 2026-11-26): built by #113 (README, What runs
  where), its design approved (the hub, for Jody, 2026-11-26). Two changes from the design: one land, not two applies
  in order (a token version whose secret is gone is a 404, which the google provider takes as gone, so either order
  holds), and the manager goes by a `removed` block with `destroy = true`, not a plain destroy: its `destroy = false`
  is in its state, so a resource block taken away would have forgotten it (tests/ci_plan_test.sh). The confirmation
  runs in `plan:ci` (`ci/idle-runners.sh`), with the pipeline's GitLab token, which the looper has not. The build pool
  went too (Jody: "all the dead stuff"): `build-docker` runs nowhere (below). It lands after tacplus-dev/cluster#65,
  which drops cluster's check against the ci stack's `runner` block.
- **Drop the manager's removed block and the idle check** (looper, #113, 2026-11-26). What: once an `apply:ci` has
  destroyed the manager and an `apply:gitlab` has deleted the pools' registrations, remove the `removed` block of
  `google_compute_instance.manager` (`modules/projects/ci/main.tf`), `ci/idle-runners.sh`, its test and stub, and
  `plan:ci`'s step and GitLab token, and the `tests/ci_plan_test.sh` fixture with it (`tests/fixtures/ci/`). Why:
  both are no-ops once nothing is left (no state holds the manager, no pool runner is registered), and `plan:ci` then
  needs no GitLab token.
- **The network `runners` renamed** (looper, #113, 2026-11-26). What: `looper-vms` (or `ci`) for the network, its
  subnet, router and NAT, when the looper VMs and the reserved machines are next replaced anyway. Why: the name is
  the retired pools'; a rename replaces every VM on it, so it waits for a replacement that happens for its own reason.
- **jody1-328023's runner manager** (looper, #113, 2026-11-26; Jody's, outside this repository). What: check whether
  `gitlab-runner-mgr` and the runner VMs of runners 57939705 and 58307468 (paused) still exist in jody1-328023, and
  delete them and unregister the runners. Why: this pipeline neither manages nor audits that project; if they exist,
  they bill (ROADMAP.md, Later: jody1-328023 drained).
- **The dev cluster as one fixed pool of 3 small nodes, deployments only** (looper, #114, 2026-11-26;
  tacplus-dev/roadmap `decisions/looper-build-vms-2026-11-24.md` point 8). What, in four steps: (1) drop the `looper`
  pool, its `cluster.looper` field and `looper_*` outputs, after tacplus-dev/cluster drops `pool.yaml`'s `looper`
  block and control's toleration (else control's `concurrent` overcommits the normal pool); (2) when the merge train
  retires (tacplus-dev/looper#249, #251), drop the `spot` pool, its zone lookup and `spot_*` outputs, and the build,
  build-light, build-report, manager and nightly (#116) runners and their token secrets, keeping `google_container_node_pool.pool` a
  one-entry `for_each`; (3) move `kick` and `infra` off the cluster to an on-demand runner VM in `tacplus-ci` reaching
  the private control plane by peering and one more authorized network (if peering reaches it), then namespace `ci`
  goes; (4) size the 3 nodes from the deployments' measured peak requests (likely c4a-standard-2 stays), then lower
  the quota preferences. Why: the cluster's only job left is testing our deployments; the other pools and runners
  are the retiring train's and old loopers', and cost quota, money and surface. Open (#114's design): control's fate,
  where tacplus-dev/build's `build`-tagged release builds (#112) run once the spot pool goes, where infra runs
  (peered VM, a VM in dev's node subnet, or kept in-cluster), the node size floor and a roll's outage, and when the
  quota preferences come down.
- **The release registry's follow-ups** (looper, #115, 2026-11-26; built as design B: README, The release registry).
  What is left of the design: (1) the audit flags a member of `releases` that `modules/settings`' `releases.readers`
  does not name (today it lists every binding, and fails only on a public one; the policy check and the authoritative
  bindings refuse the rest in a plan, and the drift sees a hand-made binding of their roles, not one of another role);
  (2) the provider also requires `assertion.environment_protected == 'true'` once `registry` is a protected
  environment of tacplus-dev/build (#112's open question 3): today it admits any `registry` job on build's protected
  `main`; (3) retention: none today (every release kept); later, keep the last N per repository plus anything a
  record names; (4) which account copies: seatrials-deploy reads `releases` (Jody's decision) but only reads its own
  registry `seatrials`, whose one writer is `seatrials-build` (Cloud Build): fleet-seatrials#82's copy either runs
  on Cloud Build as `seatrials-build` (which then needs the read too: one more reader here) or needs
  `artifactregistry.writer` on `seatrials` for `seatrials-deploy` (`deploy.tf`'s `registry_roles`); (5) since #148
  (2026-12-02) the tags' `<repo>:X.Y.Z` too: `immutable_tags` on `releases`, so the registry, not only looper's
  publish, refuses a tag pushed again over another digest (harmless to the branches', unique by commit; it changes
  the existing repository, so its own commit, #148's question 3). Why: the design's rest, and the copy's write side,
  which the issue left to fleet-seatrials.
- **The in-cluster nightly runner and its token secret** (looper, #116, 2026-11-26; tacplus-dev/cluster#46, option A,
  hub's decision on Jody's standing authority): `promoted` 2026-11-26 (ROADMAP.md) and built in #116 (README, The `nightly` runner). What: a dev-stack secret `gitlab-runner-nightly` (`runner_tokens`,
  read by `cluster-admin-pipeline` alone, the same bindings as the others) and a gitlab-stack group runner of
  tacplus-dev, `nightly`: tags `arm64, build-nightly` (not `build`: GitLab gives a runner every job whose tags are a
  subset of its own), untagged off, any ref, unpaused, its token written as the secret's version 1 by this pipeline,
  with the plan tests, README, STATE and HISTORY, as `build-report`'s (#93). Then the hub re-pins cluster to
  cluster#46 (whose `apply` needs the version), then tacplus-dev/looper#220 sets `BUILD_NIGHTLY_TAGS`. Why: on
  2026-11-21/22 the nightly's CodeQL jobs (3500m / 12Gi, looper#189) for 10 of 31 repositories waited Pending behind
  the report builds on the spot pool and published nothing. Its own entry, at cluster's PriorityClass `build-nightly`
  (0, preempting: above reports, below lands), lets it preempt a report instead. Interim: it goes with the spot pool
  in #114's step 2, whose list names it.
- **fleet-seatrials reads tacplus-dev/build's release records, and build starts its pipeline** (looper, #117,
  2026-11-26; tacplus-dev/looper#262, approved, tacplus-dev/fleet-seatrials#82). What: in `modules/gitlab`'s `build`,
  `job_token_readers` (one `gitlab_project_job_token_scope` per path, not authoritative, today fleet-seatrials) and
  `downstream_triggers` (a `gitlab_pipeline_trigger` of fleet-seatrials, owned by the `gitlab-token` group bot, rotated by
  `rotate_by` like `build.trigger`, its token build's protected, masked `BUILD_SEATRIALS_TRIGGER_TOKEN` with
  `environment_scope = "seatrials-trigger"`, the module refusing `*`). A `members` Reporter entry on build for
  fleet-seatrials' schedule owner is added only if that user is not already a group member (inherited access). Plan-test
  assertions, README, STATE and HISTORY go with it. The allowlist (and the member, if any) lands now; the trigger once
  fleet-seatrials#82 is live. Why: fleet-seatrials' `JOB-TOKEN` reads `release-<repo>/main/record` only if build's
  allowlist admits it and its user can read build; `release-report` starts seatrials only with a token, which a
  pipeline makes and nobody sees (decisions/secrets-by-pipeline-2026-11-05.md); the scope keeps the token from the gates
  job, which runs a repository's code. Decided (the hub, 2026-11-26): as designed, `seatrials-trigger` a protected
  environment, two commits. The first is landed: the allowlist entry and the module's `downstream_triggers` (with the
  protected environment), the stack's map empty; no `members` entry, as the triggered pipelines' user, the group bot,
  inherits Reporter. The second, the stack's `seatrials` entry (its `rotate_by` 2027-03-10, 90 days from its land on 2026-12-10),
  went in without waiting for fleet-seatrials#82 (the hub, 2026-12-02, under the release cycle: a triggered pipeline
  deploys from source until it is live). Left: the hub makes fleet-seatrials' daily schedule as a member of tacplus-dev, or a
  `members` entry here for its owner.
- **An authoritative job token allowlist of tacplus-dev/build** (looper, #117, 2026-11-26). What: once the hub has
  listed build's allowlist (`GET /projects/88268985/job_token_scope/allowlist`), `gitlab_project_job_token_scopes` with
  the whole list in place of one `gitlab_project_job_token_scope` per reader, and each hand entry adopted or removed.
  Why: an entry made by hand stays today, and the nightly drift never sees it.
- **The live audit of VMs outside GKE** (looper, #11, 2026-11-27). What: `ci/audit.sh` names each live instance,
  instance template and managed group that is neither GKE's (its node pools' groups and templates, `gke-*`, the
  `goog-gke-node` label) nor made by the ci module's `looper_vm` and `reserved_vm` groups (`looper-vm-*` and the
  reserved machines' names, created by those groups), as `live <project>: ... is a VM outside GKE`. Why: `ci/policy.sh`
  refuses a VM outside GKE by its address in a plan (#11), which a live VM has not, so the audit drops that finding
  today and names only the runner pools' `runner-*` leftovers; a VM made by hand in either project is in no state.
- **An admitted group runs an admitted template** (looper, #11, 2026-11-27). What: `ci/policy.sh plan` also refuses a
  `looper_vm` or `reserved_vm` instance group manager whose `version.instance_template` is not its own module's
  template of the same name (in the plan, or by reference when known only after apply). Why: the policy holds the
  admitted templates to COS, no external address and no SSH, but a group pointed at a template made outside the plan
  would boot that one instead.
- **tacplus-dev/build's CI copy with the nightly on `build-nightly`** (looper, #121, 2026-11-27). What: `ci/build-ci.sh
  update` to a tacplus-dev/looper commit with `BUILD_NIGHTLY_TAGS: "arm64, build-nightly"` (looper e381573, #220) and
  `BUILD_RELEASE_REGISTRY` at `us-central1-docker.pkg.dev/tacplus-ci/releases` (looper main still has `us-docker`,
  reported on looper#265), once the `nightly` runner (#116; cluster#46) is online, and STATE.md's "Not applied yet"
  for it updated. Why: the nightly's security jobs queue on `build`'s tags behind the reports, and 10 to 21 of 31
  repositories' nightlies published nothing (2026-11-21/22, 2026-11-26).
- **A runner's deletion ordered before build's CI copy** (looper, #124, 2026-11-28). What: OpenTofu deletes a removed
  instance after what depends on its resource is written, so `gitlab_repository_file.build_ci`'s `depends_on` (#124)
  puts the file after every create and change of the gitlab stack, but before its deletions. Either an apply in two
  steps for a retirement (the deletions targeted first), or `ci/policy.sh` refusing a plan that both deletes a runner
  and changes the file. Why: a deletion that fails for another reason than a lock (ci/unlock-runners.sh handles that)
  would still leave a new file live. Also: ci/unlock-runners.sh's GitLab answers are the documented ones, from the
  403 of pipeline 3126360884, not yet seen on a real retirement.
- **guard tries every caller's call, not only a land's** (looper, #125, 2026-11-28). What: `ci/build-ci.sh guard`
  also starts, on the scratch branch, a report's build (`report` true), the schedules' calls (a nightly, a verify, a
  branch release: the schedule's own inputs, by `POST /pipeline`) and the hub's merge request gate, each cancelled once
  created, as tacplus-dev/looper#279's test lists them. Why: today it tries the land call alone, the one b40b42b's copy
  refused; a copy whose rules refuse only the nightly or a report would still be applied (repo-looper retries a
  report's build without `report`, so a refused report would only lose its slot, but a refused nightly runs nothing).
- **Scope every security exception by `where`** (nightly scan, 2026-11-29). What: a `where` on each of the 16
  `security-exceptions.yaml` entries that have none (GO-2026-5932 6179 6180 6443 6603 6610 6611 6612 6617 6860 6865
  6866, GO-2025-3922, CVE-2026-95839, CVE-2026-97054, GHSA-q7gw-24fr-5p69), one entry per binary its reason names
  (`bin/tofu`, `bin/tflint`, `bin/tflint.d/**/tflint-ruleset-google`, `bin/trivy`, gitleaks' and OSV-Scanner's, the
  CI image's `gh`, docker CLI and buildx plugin), as #103 did for GO-2026-6975 (looper#182). Why: the build's security
  report of 894daf0 (tacplus-dev/build job 18460100778, 2026-11-29) warns of each that it accepts its id in every file:
  a provider or other shipped binary gaining the same advisory would be accepted unseen. The entries' renewal at their
  2026-12-03 to 2026-12-23 expiries is the moment to split them.
- **GitLab runners for every pipeline on multi-zone VMs in tacplus-ci** (looper, #130, 2026-11-29; step 6 of
  tacplus-dev/roadmap decisions/looper-build-vms-2026-11-24.md): `promoted` 2026-11-29 (ROADMAP.md, 01fe7d5), not
  built yet; the design's 7 questions on #130 are open. What: a runner-VM kind in the ci module (COS arm64, no SSH, a
  regional instance group over the zones that offer its machine, the docker executor, its token from Secret Manager,
  the metadata server blocked to jobs), in three classes by today's tag sets: `ci-infra` (`infra`, protected refs
  only), `ci-control` (`control`, `kick`, `build-light`) and `ci-build` (`build`, `build-report`, `nightly`, spot).
  The gitlab stack registers them paused, and each class is switched over in one commit that pauses the in-cluster
  runners with the same tags. Then the spot and looper pools and cluster's `gitlab-runner/` go, and `normal` is sized
  from the deployments' measured requests. Why: on 2026-11-29 a stockout in one zone of a cluster pool failed cloud's
  `security` job 6 times and seatrials' `tools` job, which blocked every apply, the pool's own fix (#129) included.
  Today the `cloud`, `cluster` and `deploy` jobs also run inside the cluster they apply.
- **NAT, after the ghcr.io cache: the rest, in the order the numbers say** (looper, #134, 2026-11-30; updated
  2026-12-01). Done or filed since: the Go and Maven caches (README, The Go and Maven caches; their users
  tacplus-dev/looper#340 and tacplus-dev/cluster#87), the crates.io proxy (#136), the runners' default job image
  (tacplus-dev/cluster#81) and the pipelines' own ghcr.io images (tacplus-dev/cluster#88: GKE's containerd mirror
  cannot authenticate to Artifact Registry, so the reference is rewritten in the pod instead). Left: the looper VMs'
  cache disk (below), and whatever the audit's Cloud NAT table shows after those. Why: #134's done-when is both
  gateways' daily bytes down by an order of magnitude and the bill's NAT line under $5 a day.
- **The looper VMs keep their cache disk** (looper, #134, 2026-12-01; Jody's item 5). What: the looper VMs' groups
  become manual standby groups as the check machines' (`reserved-vms.tf`): an idle VM is stopped (`stopInstances`),
  its boot disk, the cache, kept; the kicker starts it (`startInstances`); a re-pin is a `REFRESH` of a running VM, not
  a new one. Why: today an idle VM sizes its group to 0, which deletes the VM and its `auto_delete` boot disk, and the
  kicker's resize to 1 makes a new VM (a new name) on an empty disk, so every start is cold (35 VMs and 327.8 GiB in a
  day, the hub's baseline audit, 11-29/30); each re-pin replaces it too. Waits on tacplus-dev/looper#339: in manual
  mode a resize to 1 makes a second VM rather than start the stopped one (the Hyperdisk quota is 500 of 500), so the
  kicker must start a stopped VM first. Cost: the stopped VM's disks (2 x 200 GB Hyperdisk Balanced) are counted in the
  quota already; their storage is paid all month rather than while up.
- **The spot pool's churn, measured** (looper, #134, 2026-12-01; the hub's question 2). What: count the build pool's
  node starts and their ends (scale-down, preemption) per day in the audit, from the cluster autoscaler's visibility log
  (its `scaleDown` decisions) once `autoscaler_log` is true (the host's `logging.configWriter`). Why: ~96 spot nodes a
  day for ~1,000 jobs. GKE's autoscaler (profile `BALANCED`, unset here) removes a node unneeded for about 10 minutes,
  not configurable in GKE; the pool is 0 to 8, a gates job takes a whole c4a-standard-4, and pipelines come in bursts,
  so a node lives a burst. Keeping one warm (`total_min_node_count = 1`) costs a spot c4a-standard-4 all day (cents an
  hour, ~$1.5 a day) and saves at most its own cold starts' bytes; once images, modules, artifacts and crates come
  through the caches, a cold start crosses the NAT with next to nothing, so warmth would buy latency, not NAT. Not done
  for that reason; the measured churn says whether latency is worth it.
- **The crates.io proxy in the audit** (looper, #136, 2026-11-30). What: `ci/hub-audit.sh` (it runs in the cluster, on
  `tacplus-dev`'s network) fetches the dev proxy's `/index/config.json` and one crate, and reports the proxies' requests
  of the last 24 hours from their logs: how many from the bucket (`upstream=-`) and how many fetched from
  static.crates.io, by project. Why: a build falls back to crates.io when the proxy does not answer (the halves,
  tacplus-dev/looper#310 and tacplus-dev/cluster#83), so a broken proxy shows only as NAT bytes creeping back; the
  audit would say it in a day.
- **The crates.io proxy's index, cached** (looper, #136, 2026-11-30). What: if the proxies' logs show the index's
  requests dominate their time or Cloud Run's bill, an nginx `proxy_cache` of `/index/` for a minute, revalidated
  (`proxy_cache_revalidate`), on the instance's memory. Why: today each index file goes to index.crates.io on every
  build (Cargo revalidates by ETag, so mostly a 304); cheap, but a cache would cut latency. Not done: a stale index
  hides a crate published within that minute.
- **An upstream credential for private ghcr.io packages** (looper, #134, 2026-11-30). What: when a private tacplus-dev
  package must come through the ghcr.io caches, a Secret Manager secret (no version here; Jody adds it) holding a
  read-only token, a classic token with `read:packages` alone of a machine account, as the remote repositories'
  `upstream_credentials` (username and `password_secret_version`), with `secretAccessor` on it to each project's
  Artifact Registry service agent alone. Not the reader App's: its installation token lives an hour, and a remote
  repository keeps a static password. Why: the caches pull anonymously, which serves the public packages that fill the
  NAT (`looper`, `tacplus/build`); a private one fails through them today.
- **A budget alert on the billing account** (looper, #134, 2026-11-30). What: a Cloud Billing budget on the billing account,
  with an alert at the number Jody sets, by the host organization, which administers that account (this repository's
  pipeline has no right on it). Why: November's NAT line was seen on the bill, weeks after it began to
  double.
- **The README after jody1-328023** (looper, #140, 2026-12-01). What: README's Certificates (the interim by hand in
  jody1-328023), The tacplus.dev cutover ("until the registrar names it, the zone in jody1-328023 still answers") and
  Moving off jody1-328023 rewritten as history: tacplus.dev is on this repository's zone since 2026-11-07, and Jody
  shut jody1-328023 down on 2026-11-30 (Google deletes it around 2026-12-30; #15). Why: they still read as live steps
  for the hub; #140 fixed only STATE.md.
- **The check machines' logs readable by the loopers** (looper, #143, 2026-12-01). What: a log view in `tacplus-ci`
  holding the merger's `looper-vm: kick:` lines and the check machines' `looper-vm:` lines alone (no container output,
  which may hold a secret), read by the looper VMs' accounts through `roles/logging.viewAccessor` conditioned on that
  view, as hub-audit's autoscaler view (#85). Why: #143 could not read why check-tacplus did not start: those lines are
  in tacplus-ci's Cloud Logging alone, and a looper VM's account is refused every view, so each such diagnosis waits on a
  person.
- **A stopped check machine brought to its group's template before it starts** (looper, #143, 2026-12-01). What: kick
  compares the stopped VM's `version.instanceTemplate` (listManagedInstances) with the group's, and when it is older,
  has the group update it (`applyUpdatesToInstances`, REFRESH) before `startInstances`, or `looper-vm.sh run` on a check
  machine waits, bounded, for its group to have refreshed it before it reads `looper-image`. Why: a manual standby group
  updates its running VM alone, so a VM stopped across re-pins boots on its old template's image and cloud-init, and is
  refreshed only once it runs: its first check may run on the old image. Unverified live how a MIG refreshes a stopped
  VM (the docs say proactive updates start it, update it and stop it again).
- **Tag releases into `releases` through a tags provider** (looper, #148, 2026-12-02; its parent tacplus-dev/tacplus#223's
  approval does not carry over). What: a second provider in tacplus-ci's pool `gitlab-com` for tacplus-dev/build's
  protected tags (`*/v*`) in its protected environment `registry`, mapping `attribute.project_environment` as
  `tacplus-dev-build-release` does, so `release-publish`'s binding already admits it; tag releases publish
  `<repo>:X.Y.Z` to `releases` beside `<repo>:<branch>-<commit>`; build's `BUILD_REGISTRY`, `GCP_WIF_PROVIDER` and
  `GCP_PUBLISH_SA` set by the gitlab stack (the branch release reads its own `*_RELEASE_*` names). Alternatives: a
  separate tags registry, or widening the existing provider. Why: jody1-328023 is gone (#15) and `looper-build` has no
  default registry, so every tag release is refused; this is tacplus-dev/looper#265's cloud half for tags.
- **The dead code after the project machine's cut-over** (looper, #157, 2026-12-02). What: once the cut-over change has
  emptied `looper_vms` and removed `merger`, `check-tacplus` and `check-tacplus-dev` (README, The project machine),
  delete what only they used: `looper-vms.tf` but the model token, the `check` and `merger` roles and the kick in
  `files/looper-vm.sh` and its tests, `reserved_vm_check`, the resizer, console and operation roles, `ci/policy.sh`'s
  `looper_vm` and `reserved_vm_check` admitted names, the stack's `looper_vms` output (the kicker's), and the settings'
  and quota notes on them. Why: "make sure you have all the dead stuff cut" (Jody, 2026-11-25); the cut-over itself
  only removes the settings' entries, so it stays one small change that can be applied at once.
- **The project machine right-sized, and its own identity** (looper, #157, 2026-12-02). What: its machine type and data
  disk from measured use (the audit's utilization and the disk's use; the decision's "right-sized"), and, when the gate
  returns for the release, a GitHub App and KMS key of its own instead of `tacplus-merger`, with the merger key's
  one-machine rule restored. Why: c4a-standard-16 with 300 GB was sized by the quota the old machines free, not by
  use; and a machine that runs model-written code holding the bypass of main's ruleset is a decision for now only
  (Jody, 2026-12-02: "Reuse for now").
- **Docker on the data disk from the boot's start** (project looper's child, 2026-12-06). What: instead of switching
  Docker's data root from `looper-vm.sh` at every boot (COS's `/etc` is a tmpfs: a restart of Docker each boot, before
  any container), a cloud-init `write_files` drop-in `docker.service.d` with `RequiresMountsFor=/mnt/disks/looper-data`
  and the mount as a systemd `.mount` unit of the data disk, so Docker starts on it at once; and a live look, on the
  project machine's first boot with the change, that `systemctl restart --job-mode=ignore-dependencies docker.service`
  restarted Docker alone (the journal: `looper-vm.service` and `looper-hub.service` not restarted with it), and that
  the boot disk's use fell from 93%. Why: the restart is seconds, but each boot pays it, and the job mode's effect on
  the units that `Requires=docker.service` is read from systemd's documentation, not seen on COS.
- **A land's directory removed when its looper starts, not only when it ends** (project looper, #170, 2026-12-10).
  What: in tacplus-dev/looper's `looper-vm project` start, remove each `builds/<repo>-XXXXXX` that no running container
  uses (no build of the restarted container survives it; a sibling build container might). Why: `looper-vm build`
  removes its directory in its EXIT trap alone, so a land killed by SIGKILL (a VM replacement, the container's 25 s
  stop, a full disk) leaves it: 8 of them, 33+ GB, on 2026-12-10. `files/looper-vm.sh retain` (#170) is the backstop.
- **The project machine's stop gives the looper its own grace** (project looper, #170). What: `looper-vm.sh stop`'s
  `docker stop -t 25` and the unit's `TimeoutStopSec=30` sized for `looper-vm project`'s `LOOPER_VM_STOP_GRACE` (60 s
  there), on the project role alone. Why: the parent's orderly stop (lands and children signalled, checkpoint written)
  is cut at 25 s by SIGKILL, which is how land directories are orphaned.
- **Activate and verify the billing export** (project looper, #171, 2026-12-11). What: after the datasets' apply, the billing
  owner enables the standard export (README, The billing export). Check the first rows, set `billing_export.view_ready`
  in its own commit and apply the view. Verify the unattended query's access, partition pruning, bytes scanned and
  late postings, then reconcile a comparable window with Billing Reports across the Denver and Pacific day boundaries.
  If the host admits the US multi-region, a first-export backfill requires a new dataset because location is fixed.
  Switching an active export to another dataset does not backfill the earlier records. Tighten `ci/policy.sh`'s view
  rule if needed. It checks the final `WHERE project.id IN` list, and the ci plan test pins the exact query.
  Why: only live export rows can confirm what the scheduled job reads and how its totals compare with Billing Reports.

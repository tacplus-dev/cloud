#!/bin/bash
# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# The looper VM's one script (#108; tacplus-dev/roadmap decisions/looper-build-vms-2026-11-24.md, point 10), the same
# for every project: files/looper-vm-cloud-init.yaml writes it and the unit looper-vm.service that runs it. It decides
# no work. What differs between projects is only the VM's metadata, which the ci stack writes from looper_vms:
# looper-repo (the tacplus-dev repository), or for an org's shared VM (decision point 12) looper-org and looper-except
# (the repositories with a VM of their own, NAME,...), looper-image (the looper-vm image, by digest; empty, nothing
# runs) and looper-group (the VM's own instance group, by resource name); and for a reserved machine (#111,
# reserved-vms.tf) looper-role: check, the rolling check of main (looper-vm check), or merger, the merger (looper-vm
# merger), which runs no project code and so gets no container socket, or project, the project's looper (looper-vm
# project, #157: the org's one long-lived parent and its sole committer, tacplus-dev/looper#373) and the hub beside it,
# whose cache is the machine's persistent data disk (looper-data, mounted at /mnt/disks/looper-data: its cache
# directory bind-mounted at the cache, its docker directory Docker's data root, off the 30 GB boot disk); looper-env, the settings its container is given
# (NAME=VALUE a line, LOOPER_* alone: its GitHub App's IDs, the check's login), and for the merger looper-checks, the
# check machines it starts (GROUP --repo NAME, or GROUP --org ORG [--except NAME,...], a line); and looper-ghcr-mirror
# (#134), the pull-through cache of ghcr.io (<region>-docker.pkg.dev/<project>/<repository>), where looper-image is
# already, and which the container is told (LOOPER_GHCR_MIRROR) for its builds' images; and the project's metadata
# looper-crates-mirror (#136), Cargo's registry URL of the crates.io proxy (sparse+https://<service>.run.app/index/),
# which the container is told (LOOPER_CRATES_MIRROR) for its builds' crates: the project's, as the URL is known only
# once the proxy is made, and an unknown in a template's metadata hides all of it from ci/policy.sh's plan check; and the
# project's looper-go-proxy and looper-maven-mirror (#134), the Go and Maven caches' URLs, and looper-package-reader, the
# account whose tokens read them, which the container is told (LOOPER_GOPROXY, LOOPER_MAVEN_MIRROR, LOOPER_PACKAGE_READER)
# for its builds' modules and artifacts: the project's too, so that adding them replaced no VM. No secret
# is in the metadata or here: the project machine reads its heartbeat URL at startup and the container fetches its own credentials
# as the VM's service account.
#
#   looper-vm.sh run    ExecStart: the cache directory, made usable or made again, never waited on (point 3; on the
#                       project machine, the data disk mounted and Docker's data root moved onto it first); the
#                       containers the main one starts through the socket (its builds, on Docker's bridge) cut off
#                       from the VM's metadata server, and so from the VM's account (#111), or nothing starts; the
#                       image pulled by its digest, bounded retries (from Artifact Registry, the ghcr.io cache, as the
#                       VM's account, #134); then the main container, with the project's name,
#                       the cache and the VM's container socket (point 5), in the foreground. Its exit is the unit's:
#                       non-zero, systemd starts it again (Restart=on-failure); 0, it found no work, and the VM is idle,
#                       a check machine's too (every check ended idle: Jody, 2026-11-25, builders run only while used);
#                       the merger's 0 is a failure, started again: it is the one always-on machine. The merger's
#                       machine is the check machines' orchestrator too: every LOOPER_VM_KICK seconds, a kick.
#   looper-vm.sh hub    ExecStart of looper-hub.service, on the project machine alone (#157; elsewhere it exits 0, and the
#                       unit with it): the hub (decisions/project-looper-2026-12-02.md, point 6), looper-vm hub in the
#                       same image, as run starts the project's looper, beside it: the same disk, socket and settings.
#                       Its sign-in is Jody's, kept on the data disk by the image, never by this pipeline. Never idle.
#   looper-vm.sh kick   The orchestrator's pass (the merger's machine): each check machine of looper-checks whose group
#                       runs no VM is started when its check is needed (`looper-check needed` of its repositories, in
#                       the looper image, as the merger's app): its stopped VM started, its cache disk with it, or its
#                       group sized to 1 when it has none, and what came of it said (#143). One that runs a VM is asked
#                       too, its answer logged, and left while it checks; when needed says its check is down, lost, or
#                       none started in LOOPER_VM_STALL, its VM is restarted (#153). What it cannot read, it says, and
#                       starts nothing.
#   looper-vm.sh retain The hourly pass on the project machine's data disk (#170): removes old, unused land directories
#                       and, while space is short, the oldest entries in the Go build cache.
#   looper-vm.sh stop   ExecStop: a stop asked of the unit (a spot preemption's shutdown, about 30 s): marks it, so
#                       that the container's exit is not taken for idle, and gives the container 25 s after its SIGTERM
#                       to push its checkpoints (TimeoutStopSec=30).
#   looper-vm.sh post   ExecStopPost: after an idle exit alone, resizes the VM's own group to 0 through the Compute
#                       API, with the VM's token (its account's one grant there, on that group alone): the group
#                       deletes the VM, and the project costs nothing until the kicker sizes it to 1 again. A check
#                       machine's group stops its VM instead (stopInstances): its boot disk, the cache, is kept for
#                       the next check, and nothing but the disk costs until the merger's machine starts it. If that
#                       call fails, it says so and powers the VM off: it never loops or waits on it.
#
# LOOPER_VM_ROOT, empty on the VM, is where tests/looper_vm_test.sh keeps the cache, the data disk's mount, Docker's
# settings and old root, and the run directory instead of /; LOOPER_VM_POLL, 10 on the VM, the seconds between a failed
# pull and the next (times the try), and between looks at a restarted Docker's root; LOOPER_VM_KICK, 60
# on the VM, the seconds between the orchestrator's kicks; LOOPER_VM_WATCH, 5 on the VM, the seconds between its looks
# at what came of a start; LOOPER_VM_STALL, 600 on the VM, the seconds a running check machine has to start its check
# (its boot and pull) before the kick restarts it, and at least between its restarts.
set -uo pipefail
root=${LOOPER_VM_ROOT:-} poll=${LOOPER_VM_POLL:-10} kick_every=${LOOPER_VM_KICK:-60} watch_every=${LOOPER_VM_WATCH:-5}
stall=${LOOPER_VM_STALL:-600}
md=http://metadata.google.internal/computeMetadata/v1
compute=https://compute.googleapis.com/compute/v1
cache=$root/var/lib/looper-cache
disk=$root/mnt/disks/looper-data
state=$root/run/looper-vm
log() { echo "looper-vm: $*"; }

# metadata KEY: an attribute of the VM, empty when it has none.
metadata() { curl -sf --max-time 10 --retry 3 -H 'Metadata-Flavor: Google' "$md/instance/attributes/$1" || true; }
# project_metadata KEY: an attribute of the VM's project, empty when it has none.
project_metadata() { curl -sf --max-time 10 --retry 3 -H 'Metadata-Flavor: Google' "$md/project/attributes/$1" || true; }

# The VM's account's access token, empty when the metadata server gives none.
vm_token() {
  curl -sf --max-time 10 --retry 3 -H 'Metadata-Flavor: Google' "$md/instance/service-accounts/default/token" |
    sed -n 's/.*"access_token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p'
}

# envs: looper-env's settings as docker's -e arguments, in env; a line that is no LOOPER_* setting is left out, said.
envs() {
  local line re='^LOOPER_[A-Z0-9_]+=[]A-Za-z0-9._/@:[-]*$'
  env=()
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    if [[ $line =~ $re ]]; then env+=(-e "$line"); else log "looper-env [$line] is no LOOPER_* setting: left out"; fi
  done <<< "$(metadata looper-env)"
}

# registry_auth IMAGE: an image of Artifact Registry (the ghcr.io cache, #134) is pulled as the VM's account: Docker
# asks COS's docker-credential-gcr, which reads the metadata server's token, for that host alone, in a config of this
# boot's own (DOCKER_CONFIG, exported: the orchestrator's kicks pull through it too). Any other image, nothing.
registry_auth() {
  local host=${1%%/*}
  [[ $host =~ ^[a-z0-9-]+-docker\.pkg\.dev$ ]] || return 0
  export DOCKER_CONFIG=$state/docker
  mkdir -p "$DOCKER_CONFIG" && printf '{"credHelpers":{"%s":"gcr"}}\n' "$host" > "$DOCKER_CONFIG/config.json"
}

# The cache is only a cache (point 3): a directory that is not one, or cannot be written, is removed and made again;
# if even that fails, the container starts without it, cold. Never repaired by hand, never waited on. The project
# machine's is its state too (#157): never removed; unusable, nothing starts (1).
cache_ready() {
  local probe=$cache/.looper-vm-probe
  if mkdir -p "$cache" 2>/dev/null && : > "$probe" 2>/dev/null && rm -f "$probe"; then cache_exec; return 0; fi
  if [ "$role" = project ]; then log "the cache $cache is unusable: it holds the project's state, so nothing starts"; return 1; fi
  log "the cache $cache is unusable: removed and made again"
  rm -rf "$cache" 2>/dev/null
  if mkdir -p "$cache" 2>/dev/null && : > "$probe" 2>/dev/null && rm -f "$probe"; then cache_exec; return 0; fi
  log "the cache $cache cannot be made: the container starts cold"
}

# The project machine's cache is its persistent data disk (#157, reserved-vms.tf), device looper-data, which outlives
# the VM: mounted at a directory of its own (disk, /mnt/disks/looper-data, where COS mounts disks) before anything uses
# it, and formatted only when blkid finds no filesystem on it (2), never when it cannot tell. It holds two directories:
# cache, bind-mounted at the cache (the looper container's), and docker, Docker's data root (docker_root), outside the
# cache the looper sees and tidies. The looper's unit and the hub's both ask, one at a time (a lock), so a new disk is
# formatted once and Docker switched once. No disk, no mount, or a layout it cannot make: 1, and nothing starts.
data_disk() {
  local dev=$root/dev/disk/by-id/google-looper-data rc
  mkdir -p "$state" && exec 9> "$state/data-disk.lock" && flock -w 300 9 || { log "the data disk's lock cannot be taken"; return 1; }
  if ! mountpoint -q "$cache"; then
    if ! mountpoint -q "$disk"; then
      if [ ! -e "$dev" ]; then log "no data disk ($dev): nothing starts"; exec 9>&-; return 1; fi
      blkid -p "$dev" >/dev/null 2>&1; rc=$?
      if [ "$rc" = 2 ]; then
        log "the data disk $dev has no filesystem: formatted"
        mkfs.ext4 -q -m 0 -L looper-data "$dev" || { log "the data disk $dev cannot be formatted"; exec 9>&-; return 1; }
      elif [ "$rc" != 0 ]; then
        log "blkid cannot read the data disk $dev ($rc): never formatted, nothing starts"; exec 9>&-; return 1
      fi
      mkdir -p "$disk" && mount -o discard,defaults "$dev" "$disk" || { log "the data disk $dev cannot be mounted at $disk"; exec 9>&-; return 1; }
    fi
    data_layout || { exec 9>&-; return 1; }
    mkdir -p "$cache" && mount --bind "$disk/cache" "$cache" || { log "the data disk's $disk/cache cannot be mounted at $cache"; exec 9>&-; return 1; }
  fi
  docker_root
  exec 9>&-
}

# data_layout: the data disk's cache and docker directories. Until 2026-12-06 the disk's root was the cache itself:
# when it has no cache directory, every entry of its root but lost+found (the filesystem's) is moved into one, by name
# (a rename on the same filesystem: nothing copied, nothing deleted). They go into cache.migrating first, renamed cache
# once all are in, so a boot cut short of that moves the rest at the next; a name already there is never overwritten,
# and nothing starts. A new disk gets an empty cache. docker is made only once cache is: before, a docker at the root
# is the old cache's.
data_layout() {
  local f stage=$disk/cache.migrating n=0
  if [ ! -d "$disk/cache" ]; then
    if [ -e "$disk/cache" ] || [ -L "$disk/cache" ]; then log "the data disk's $disk/cache is no directory: nothing starts"; return 1; fi
    mkdir -p "$stage" || { log "the data disk's $stage cannot be made: nothing starts"; return 1; }
    for f in "$disk"/* "$disk"/.[!.]* "$disk"/..?*; do
      [ -e "$f" ] || [ -L "$f" ] || continue
      case ${f##*/} in lost+found | cache.migrating) continue ;; esac
      if [ -e "$stage/${f##*/}" ] || [ -L "$stage/${f##*/}" ] || ! mv -T "$f" "$stage/${f##*/}"; then
        log "the data disk's $f cannot be moved into $stage: nothing starts"
        return 1
      fi
      n=$((n + 1))
    done
    mv -T "$stage" "$disk/cache" || { log "the data disk's $stage cannot be renamed $disk/cache: nothing starts"; return 1; }
    log "the data disk's root moved into $disk/cache: $n entries"
  elif [ -e "$stage" ]; then
    log "the data disk has both $disk/cache and $stage: $stage is left as it is"
  fi
  mkdir -p "$disk/docker" || { log "the data disk's $disk/docker cannot be made: nothing starts"; return 1; }
}

# docker_root: Docker's data root on the data disk's docker directory (the boot disk, 30 GB, filled with the builds'
# images). COS's docker.service reads DOCKER_OPTS from /etc/default/docker (EnvironmentFile; COS's own file sets only
# REGISTRY_MIRROR, kept; its daemon.json sets no data-root), and /etc is a tmpfs, so each boot's Docker
# starts on /var/lib/docker and is switched here, before any container: the option added to that file (what it held
# kept, restored on failure), Docker restarted alone (--job-mode=ignore-dependencies: the units that require it, this
# one too, are not restarted with it), and asked until it answers with the new root. Then the old root's contents, on
# the boot disk (pulled images, dead containers), are removed and what that freed is said. Tried once a boot (a restart
# of the unit must not restart Docker under the hub's container); a daemon.json that sets data-root itself is left
# (both would stop Docker). Whatever fails is said, and Docker stays on the boot disk: nothing starts worse than before.
docker_root() {
  local new=$disk/docker old=$root/var/lib/docker conf=$root/etc/default/docker json=$root/etc/docker/daemon.json
  local cur opts i
  cur=$(docker info --format '{{.DockerRootDir}}' 2>/dev/null)
  if [ "$cur" = "$new" ]; then docker_freed; return 0; fi
  [ ! -e "$state/docker-root-tried" ] || return 0
  : > "$state/docker-root-tried"
  if [ "$cur" != "$old" ]; then log "docker's data root is [$cur], not $old: left as it is"; return 0; fi
  if grep -q '"data-root"' "$json" 2>/dev/null; then log "$json sets docker's data-root: docker stays on $cur"; return 0; fi
  rm -f "$state/docker-default"
  [ ! -f "$conf" ] || cp -p "$conf" "$state/docker-default" || { log "$conf cannot be kept: docker stays on $cur"; return 0; }
  opts=$(sed -n 's/^DOCKER_OPTS=//p' "$conf" 2>/dev/null | tail -n 1)
  opts=${opts#[\"\']} opts=${opts%[\"\']}
  if ! { mkdir -p "${conf%/*}" && { grep -v '^DOCKER_OPTS=' "$conf" 2>/dev/null; echo "DOCKER_OPTS=\"${opts:+$opts }--data-root=$new\""; } > "$conf.looper-vm" &&
    mv -f "$conf.looper-vm" "$conf"; }; then
    log "$conf cannot be written: docker stays on $cur"
    docker_restore
    return 0
  fi
  echo "$old" > "$state/docker-root-old"
  log "docker's data root: $cur to $new, docker restarted"
  if systemctl restart --job-mode=ignore-dependencies docker.service; then
    for i in 1 2 3 4 5 6; do
      cur=$(docker info --format '{{.DockerRootDir}}' 2>/dev/null)
      [ "$cur" != "$new" ] || { docker_freed; return 0; }
      sleep "$poll"
    done
    log "docker restarted, but its data root is [$cur], not $new: back to $old"
  else
    log "docker could not be restarted on $new: back to $old"
  fi
  rm -f "$state/docker-root-old"
  docker_restore
  systemctl restart --job-mode=ignore-dependencies docker.service || log "docker could not be restarted on $old either"
}

# docker_restore: /etc/default/docker as it was before docker_root.
docker_restore() {
  local conf=$root/etc/default/docker
  if [ -f "$state/docker-default" ]; then cp -p "$state/docker-default" "$conf"; else rm -f "$conf"; fi
}

# docker_freed: once Docker answers with the data disk's root after docker_root switched it (docker-root-old, this
# boot's), the old root's contents removed (never crossing into a mount), and the space that freed said. The old root
# is /var/lib/docker on the boot disk, never the data disk. Its daemon.json is kept: COS's docker.service copies it to
# /etc/docker at each start, its one persistent setting.
docker_freed() {
  local old f before='' after=''
  old=$(cat "$state/docker-root-old" 2>/dev/null) || return 0
  rm -f "$state/docker-root-old"
  [ "$old" = "$root/var/lib/docker" ] && [ "$old" != "$disk/docker" ] && [ -d "$old" ] || return 0
  read -r _ _ _ before _ < <(df -Pk "$old" 2>/dev/null | tail -n 1)
  for f in "$old"/* "$old"/.[!.]* "$old"/..?*; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    [ "${f##*/}" != daemon.json ] || continue
    rm -rf --one-file-system "$f" 2>/dev/null || log "docker's old data root's $f could not all be removed"
  done
  read -r _ _ _ after _ < <(df -Pk "$old" 2>/dev/null | tail -n 1)
  log "docker's old data root $old emptied: $(((${after:-0} - ${before:-0}) / 1024)) MB freed on the boot disk"
}

# The build containers never reach the metadata server (#111; the panel's finding 5): it hands out the VM's account's
# tokens, which sign with its GitHub App's key and read its secrets. They run on Docker's bridge, so their packets
# to it are forwarded through DOCKER-USER, where one rule refuses every TCP port of it but DNS's (it is their
# resolver too); the main container, on the host's network, still reaches it. Made once a boot (a restart's run
# finds it); if it cannot be made, nothing starts.
metadata_cutoff() {
  local rule=(DOCKER-USER -d 169.254.169.254/32 -p tcp ! --dport 53 -j REJECT --reject-with tcp-reset)
  iptables -w -C "${rule[@]}" 2>/dev/null || iptables -w -I "${rule[@]}"
}

# COS mounts /var noexec, and the build containers run what they cache there (Go keeps each `go run` binary in its
# GOCACHE, looper#245): the cache is bind-mounted on itself, once a boot, and that mount remounted exec. If that
# fails it says so; the container still starts.
cache_exec() {
  if ! { mountpoint -q "$cache" || mount --bind "$cache" "$cache"; } || ! mount -o remount,bind,exec "$cache"; then
    log "the cache $cache could not be made exec: a build that runs a cached binary fails"
  fi
}

# package_caches: the Go and Maven caches (#134), the project's metadata, as docker's -e arguments added to env: each
# an Artifact Registry repository's URL of its format, and the one account whose tokens read them (package-reader,
# never the VM's: the builds are cut off from the VM's account). Anything else there is left out, said.
package_caches() {
  local v key name re
  for key in looper-go-proxy:LOOPER_GOPROXY:go looper-maven-mirror:LOOPER_MAVEN_MIRROR:maven looper-package-reader:LOOPER_PACKAGE_READER:; do
    IFS=: read -r key name re <<< "$key"
    v=$(project_metadata "$key")
    [ -n "$v" ] || continue
    if [ -n "$re" ] && [[ $v =~ ^https://[a-z0-9-]+-$re\.pkg\.dev/[a-z][a-z0-9-]*/[a-z][a-z0-9-]*$ ]]; then
      env+=(-e "$name=$v")
    elif [ -z "$re" ] && [[ $v =~ ^package-reader@[a-z][a-z0-9-]*\.iam\.gserviceaccount\.com$ ]]; then
      env+=(-e "$name=$v")
    else
      log "$key [$v] is no $([ -n "$re" ] && echo "Artifact Registry $re repository" || echo "package-reader account"): left out"
    fi
  done
}

# run [hub]: the unit's container, or with hub the hub's (the project machine's alone).
run() {
  local what=${1:-} name=looper-vm repo org except image role mirror crates try work env=() kicker='' socket=(-v /var/run/docker.sock:/var/run/docker.sock)
  role=$(metadata looper-role)
  if [ "$what" = hub ]; then
    [ "$role" = project ] || { log "the hub runs on the project machine alone"; return 0; }
    name=looper-hub
  else
    mkdir -p "$state" && rm -f "$state/stopping" "$state/idle"
  fi
  repo=$(metadata looper-repo) org=$(metadata looper-org) except=$(metadata looper-except) image=$(metadata looper-image)
  if [ -z "$image" ]; then
    log "no looper-image in the metadata: nothing to run (the group stays as the kicker sized it)"
    return 0
  fi
  if ! [[ $image =~ ^[^[:space:]@]+@sha256:[0-9a-f]{64}$ ]]; then
    log "looper-image [$image] is not an image by digest: nothing runs"
    return 0
  fi
  if [ -n "$org" ]; then
    if ! [[ $org =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || ! [[ $except =~ ^([a-z0-9][a-z0-9._-]*(,[a-z0-9][a-z0-9._-]*)*)?$ ]] || [ -n "$repo" ]; then
      log "looper-org [$org] with looper-except [$except] and looper-repo [$repo] is not an org's shared VM: nothing runs"
      return 0
    fi
    work=(--org "$org"); [ -z "$except" ] || work+=(--except "$except")
  elif [[ $repo =~ ^[a-z0-9][a-z0-9._-]*$ ]]; then
    work=(--repo "$repo")
  else
    log "looper-repo [$repo] is not a repository's name: nothing runs"
    return 0
  fi
  case $role in
    '') ;;
    check) work=(check "${work[@]}") ;;
    merger) work=(merger "${work[@]}") socket=() ;;
    project)
      [ -n "$org" ] || { log "a project machine works an org, not looper-repo [$repo]: nothing runs"; return 0; }
      work=(project "${work[@]}")
      [ "$what" != hub ] || work=(hub "${work[@]:1}") ;;
    *) log "looper-role [$role] is none of check, merger and project: nothing runs"; return 0 ;;
  esac
  [ -z "$role" ] || envs
  mirror=$(metadata looper-ghcr-mirror)
  if [[ $mirror =~ ^[a-z0-9-]+-docker\.pkg\.dev/[a-z][a-z0-9-]*/[a-z][a-z0-9-]*$ ]]; then
    env+=(-e "LOOPER_GHCR_MIRROR=$mirror")
  elif [ -n "$mirror" ]; then
    log "looper-ghcr-mirror [$mirror] is no Artifact Registry repository: left out"
  fi
  crates=$(project_metadata looper-crates-mirror)
  if [[ $crates =~ ^sparse\+https://[a-z0-9]([a-z0-9.-]*[a-z0-9])?\.run\.app/index/$ ]]; then
    env+=(-e "LOOPER_CRATES_MIRROR=$crates")
  elif [ -n "$crates" ]; then
    log "looper-crates-mirror [$crates] is no Cloud Run sparse registry: left out"
  fi
  package_caches
  registry_auth "$image"
  if [ "$role" = project ] && ! data_disk; then
    failed 1
    return
  fi
  if ! cache_ready; then
    failed 1
    return
  fi
  if ! metadata_cutoff; then
    log "the build containers could not be cut off from the metadata server: nothing starts, systemd tries again"
    failed 1
    return
  fi
  for try in 1 2 3 4 5; do
    timeout 600 docker pull "$image" && break
    [ "$try" = 5 ] && { log "cannot pull $image after $try tries: systemd tries again"; failed 1; return; }
    log "pull $try of $image failed: again in $((try * poll)) s"
    sleep $((try * poll))
  done
  docker rm -f "$name" >/dev/null 2>&1
  if [ "$role" = merger ] && [ -n "$(metadata looper-checks)" ]; then
    orchestrate &
    kicker=$!
  fi
  if [ "$role" = project ] && [ "$what" != hub ]; then
    local reply read_rc=0 LOOPER_HEARTBEAT_URL
    reply=$(curl -sf --max-time 10 --retry 3 -w '%{http_code}' -H "Authorization: Bearer $(vm_token)" \
      'https://secretmanager.googleapis.com/v1/projects/tacplus-ci/secrets/looper-heartbeat-url/versions/latest:access?fields=payload/data') || read_rc=$?
    if [ "$read_rc" = 22 ] && [ "$reply" = 404 ]; then
      log "looper-heartbeat-url: no version; starting with LOOPER_HEARTBEAT_URL unset"
    elif [ "$read_rc" = 0 ] && [[ $reply == *200 ]] && LOOPER_HEARTBEAT_URL=$(printf '%s' "${reply%200}" |
        sed -n 's/.*"data"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | base64 -d) && [ -n "$LOOPER_HEARTBEAT_URL" ]; then
      export LOOPER_HEARTBEAT_URL
      env+=(-e LOOPER_HEARTBEAT_URL)
    else
      log "looper-heartbeat-url: read failed; starting with LOOPER_HEARTBEAT_URL unset"
    fi
  fi
  log "starting $image for ${work[*]}"
  # A report's --land opens a merge request (looper#250), which the merger merges on the rolling check's gate: both
  # live since 2026-11-29 (the first rolling check green on tacplus 3b0e395; tacplus-dev/roadmap
  # decisions/agentic-dev-flow-2026-11-25.md).
  # Docker's gcplogs driver sends the container's output to Cloud Logging as it is written (the VM's account is a
  # logWriter): with --rm, a container that dies at once took its log with it before the agent read it.
  docker run --rm --name "$name" --network host --log-driver=gcplogs --log-opt gcp-log-cmd=false \
    "${socket[@]}" \
    -v "$cache:/var/lib/looper-cache" \
    -e LOOPER_CACHE=/var/lib/looper-cache -e LOOPER_CACHE_HOST="$cache" -e LOOPER_VM_REPO="${repo:-$org}" \
    "${env[@]}" \
    "$image" looper-vm "${work[@]}"
  local rc=$?
  [ -z "$kicker" ] || kill "$kicker" 2>/dev/null
  if [ "$rc" = 0 ] && [ "$what" = hub ]; then
    log "the hub exited 0: it is never idle, systemd starts it again"
    return 1
  elif [ "$rc" = 0 ] && { [ "$role" = merger ] || [ "$role" = project ]; } && [ ! -f "$state/stopping" ]; then
    log "the container exited 0: the $role's machine is never idle, systemd starts it again"
    return 1
  elif [ "$rc" = 0 ] && [ ! -f "$state/stopping" ]; then
    log "the container exited 0: idle"
    rm -f "$state/failures"
    : > "$state/idle"
  else
    log "the container exited $rc$([ -f "$state/stopping" ] && echo ', on a stop')"
    failed "$rc"
    return
  fi
  return "$rc"
}

# failed RC: run's failure, RC. A check machine's is counted, and its fifth in a row this boot is idle instead: it
# stops, rather than run on unused (its identity refused, its image gone), and the merger's machine starts it again,
# backing off, while its check is needed.
failed() {
  local n
  [ "$role" = check ] && [ ! -f "$state/stopping" ] || return "$1"
  n=$(($(cat "$state/failures" 2>/dev/null || echo 0) + 1))
  if [ "$n" -lt 5 ]; then
    echo "$n" > "$state/failures"
    return "$1"
  fi
  rm -f "$state/failures"
  log "a check machine that failed $n times in a row stops: the merger's machine starts it again while its check is needed"
  : > "$state/idle"
  return 0
}

stop() {
  mkdir -p "$state" && : > "$state/stopping"
  docker stop -t 25 looper-vm >/dev/null 2>&1
  return 0
}

post() {
  [ -f "$state/idle" ] || return 0
  rm -f "$state/idle"
  local group token name
  group=$(metadata looper-group)
  token=$(vm_token)
  if [ "$(metadata looper-role)" = check ]; then
    name=$(curl -sf --max-time 10 --retry 3 -H 'Metadata-Flavor: Google' "$md/instance/name" || true)
    if [[ $group =~ ^projects/[a-z0-9-]+/zones/[a-z0-9-]+/instanceGroupManagers/[a-z0-9-]+$ ]] && [[ $name =~ ^[a-z][a-z0-9-]*$ ]] &&
      [ -n "$token" ] && curl -sf --max-time 30 --retry 3 -X POST -H "Authorization: Bearer $token" -H 'Content-Type: application/json' \
        -d "{\"instances\":[\"$compute/${group%/instanceGroupManagers/*}/instances/$name\"]}" "$compute/$group/stopInstances" >/dev/null; then
      log "idle: $group stops this VM, its cache disk kept"
    else
      log "idle, but $group could not stop this VM: powering off"
      systemctl poweroff --no-block
    fi
    return 0
  fi
  if [[ $group =~ ^projects/[a-z0-9-]+/zones/[a-z0-9-]+/instanceGroupManagers/[a-z0-9-]+$ ]] && [ -n "$token" ] &&
    curl -sf --max-time 30 --retry 3 -X POST -H "Authorization: Bearer $token" -H 'Content-Length: 0' \
      "$compute/$group/resize?size=0" >/dev/null; then
    log "idle: $group resized to 0, which deletes this VM"
  else
    log "idle, but $group could not be resized to 0: powering off"
    systemctl poweroff --no-block
  fi
  return 0
}

# Run in the looper image by kick, as the merger's app: exit 0 when the check of one of the repositories (--repo NAME,
# or --org ORG [--except NAME,...]: its unarchived ones less those) is needed, 1 when none is, 2 when it cannot tell.
needed_script='set -u
GH_TOKEN=$(looper-token mint merger) || { echo "no token of the merger (looper-token mint merger)"; exit 2; }
export GH_TOKEN
if [ "$1" = --repo ]; then
  repos=$2
else
  export LOOPER_ORG=$2
  repos=$(gh repo list "$2" --no-archived --source --limit 1000 --json name --jq ".[].name") || { echo "the repositories of $2 cannot be listed"; exit 2; }
  for x in $(echo "${4:-}" | tr , " "); do repos=$(printf "%s\n" $repos | grep -vxF "$x"); done
fi
rc=1
for r in $repos; do
  looper-check needed --repo "$r"; c=$?
  [ "$c" = 0 ] && exit 0
  [ "$c" = 1 ] || rc=2
done
exit "$rc"'

# field NAME JSON: a whole-number field of Compute's answer, 0 when it has none.
field() { local v; v=$(sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\{0,1\}\([0-9]*\).*/\1/p" <<< "$2" | head -n 1); echo "${v:-0}"; }
# str NAME JSON: the first string field NAME of Compute's answer, empty when it has none.
str() { grep -oE "\"$1\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" <<< "$2" | head -n 1 | sed 's/.*"\([^"]*\)"$/\1/'; }
# errors KEY JSON: the errors under KEY of Compute's answer (an operation's error, a managed instance's lastAttempt),
# "CODE: message" each, joined by "; "; empty when it has none. An operation's warnings, after its error, are none.
errors() {
  local s line code='' out=''
  s=$(tr -d '\n' <<< "$2")
  [[ $s == *"\"$1\""* ]] || return 0
  s=${s#*\"$1\"} s=${s%%\"warnings\"*}
  while IFS= read -r line; do
    case $line in
      code\ *) code=${line#code } ;;
      message\ *) out+="${out:+; }$code: ${line#message }" ;;
    esac
  done < <(grep -oE '"(code|message)"[[:space:]]*:[[:space:]]*"([^"\\]|\\.)*"' <<< "$s" | sed -E 's/^"(code|message)"[[:space:]]*:[[:space:]]*"(.*)"$/\1 \2/')
  echo "$out"
}

# operation GROUP OK NO ANSWER: GROUP's call's operation (ANSWER) polled to DONE, as Compute accepts a call before it
# acts: 0 done; 1 its error said (NO: CODE: message, a quota or a resume refused); 2 not done or unreadable, said (OK,
# but ...). A look every LOOPER_VM_WATCH seconds, 24 at most. Uses kick's token.
operation() {
  local g=${1##*/} ok=$2 no=$3 op=$4 name err i t0=$SECONDS
  name=$(grep -oE '/operations/[A-Za-z0-9_-]+"' <<< "$op" | head -n 1 | sed 's|^/operations/||; s|"$||')
  for ((i = 1; ; i++)); do
    [ "$(str status "$op")" = DONE ] && break
    if [ "$i" -ge 24 ]; then log "kick: $g: $ok, but its operation ${name:-(unnamed)} is not done $((SECONDS - t0))s after"; return 2; fi
    sleep "$watch_every"
    if [ -z "$name" ] || ! op=$(curl -sf --max-time 30 --retry 3 -H "Authorization: Bearer $token" "$compute/${1%/instanceGroupManagers/*}/operations/$name"); then
      log "kick: $g: $ok, but its operation ${name:-(unnamed)} cannot be read"
      return 2
    fi
  done
  err=$(errors error "$op")
  if [ -n "$err" ]; then log "kick: $g: $no: $err"; return 1; fi
  return 0
}

# started GROUP OK NO ANSWER: what came of a start of GROUP's check machine (its startInstances or resize, whose
# ANSWER is its operation), said (#143): the operation polled to DONE (operation; its error, and 1: not started); then
# the group's VM until it runs or its last attempt failed (OK, and how its VM is), a look every LOOPER_VM_WATCH
# seconds, 36 at most; what is not done by then is said as it is. Uses kick's token.
started() {
  local g=${1##*/} ok=$2 m vm status action err i t0=$SECONDS
  operation "$@"
  case $? in 1) return 1 ;; 2) return 0 ;; esac
  for ((i = 1; ; i++)); do
    m=$(curl -sf --max-time 30 --retry 3 -X POST -H "Authorization: Bearer $token" -H 'Content-Length: 0' "$compute/$1/listManagedInstances") || m=''
    vm=$(str instance "$m") status=$(str instanceStatus "$m") action=$(str currentAction "$m") err=$(errors lastAttempt "$m")
    vm=${vm##*/}
    if [ "$status" = RUNNING ] && [ "${action:-NONE}" = NONE ]; then log "kick: $g: $ok: $vm is RUNNING"; return 0; fi
    if [ -n "$err" ]; then log "kick: $g: $ok, but ${vm:-its VM} is ${status:-not made} (${action:-NONE}): $err"; return 0; fi
    [ "$i" -lt 36 ] || break
    sleep "$watch_every"
  done
  if [ -n "$vm" ]; then
    log "kick: $g: $ok, but $vm is ${status:-of no state} (${action:-NONE}) $((SECONDS - t0))s after"
  else
    log "kick: $g: $ok, but it has no VM $((SECONDS - t0))s after"
  fi
  return 0
}

# stalled LINE: needed's LINE says the check running on its machine checks nothing (cloud#153; looper#365): it is down
# (none started in one gate's age) or lost (pending over two gates' age), or none started in LOOPER_VM_STALL of main's
# wait, past the machine's boot and pull.
stalled() {
  local re='waiting ([0-9]+)m since main-green [0-9a-f]+, none started'
  [[ $1 == *'the check is down'* || $1 == *'it is lost'* ]] && return 0
  [[ $1 =~ $re ]] && [ $((BASH_REMATCH[1] * 60)) -ge "$stall" ]
}

# restart GROUP LINE: GROUP's running VM, whose check needed's LINE says checks nothing (stalled), stopped
# (stopInstances, its operation polled to DONE) and started again (startInstances, its cache disk kept), what came of
# it said (started). At most once in LOOPER_VM_STALL of its last start (kick-<group>) or restart (restart-<group>, its
# time, recorded once its stop is accepted), so that a slow boot is no restart loop. Uses kick's token.
restart() {
  local g=${1##*/} f=$state/restart-${1##*/} last k now vm op
  now=$(date +%s)
  read -r last 2> /dev/null < "$f" || last=0
  read -r k _ 2> /dev/null < "$state/kick-$g" || k=0
  [ "${k:-0}" -le "${last:-0}" ] || last=$k
  if [ $((now - ${last:-0})) -lt "$stall" ]; then
    log "kick: $g: running, but it checks nothing ($2): started or restarted $(((now - last) / 60))m ago, again in $(((stall - now + last + 59) / 60))m at the earliest"
    return 0
  fi
  vm=$(curl -sf --max-time 30 --retry 3 -X POST -H "Authorization: Bearer $token" -H 'Content-Length: 0' "$compute/$1/listManagedInstances" |
    sed -n 's/.*"instance"[[:space:]]*:[[:space:]]*"\(https:[^"]*\)".*/\1/p' | head -n 1)
  if [ -z "$vm" ] || ! op=$(curl -sf --max-time 30 --retry 3 -X POST -H "Authorization: Bearer $token" -H 'Content-Type: application/json' \
    -d "{\"instances\":[\"$vm\"]}" "$compute/$1/stopInstances"); then
    log "kick: $g: running, but it checks nothing ($2): its VM could not be stopped"
    return 0
  fi
  echo "$now" > "$f"
  log "kick: $g: running, but it checks nothing ($2): restarted"
  operation "$1" "its VM ${vm##*/} stopped" "its VM ${vm##*/} could not be stopped" "$op" || return 0
  if ! op=$(curl -sf --max-time 30 --retry 3 -X POST -H "Authorization: Bearer $token" -H 'Content-Type: application/json' \
    -d "{\"instances\":[\"$vm\"]}" "$compute/$1/startInstances"); then
    log "kick: $g: its stopped VM ${vm##*/} could not be started: the next kick starts it while its check is needed"
    return 0
  fi
  started "$1" "its stopped VM started" "its stopped VM ${vm##*/} could not be started" "$op"
  return 0
}

# One pass of the orchestrator, on the merger's machine (#111; Jody, 2026-11-25: "If we need a manager then we run a
# very small orchestrator"): each check machine whose group runs no VM is asked for (looper-check needed) and, when
# needed, started: its stopped VM (startInstances), which keeps its cache disk, or a first one (resize to 1), and what
# came of it said (started). Its account's grants in Compute are that, on the check machines' groups alone, and the
# zone's operations' get. A machine that stopped within its backoff of its start (15 minutes, doubled each time, to 6
# hours) with its check still needed ended without a verdict (failed): it is started again only once that backoff has
# passed since it stopped. A start refused (the call, or its operation's error) is no start: the next kick tries again.
# Its record, $state/kick-<group> (started, fails, seen at 0), goes when a look finds its check not needed. One whose
# group runs a VM is asked too (#143), its answer logged as "running", its record not touched; when that answer says
# it checks nothing (stalled: the check down, lost, or none started in LOOPER_VM_STALL; a re-pin or an apply that left
# it idle, 2026-12-02), its VM is restarted (restart, #153). A stopped VM keeps the template it was made with (a manual standby group updates its running VM alone): its
# group refreshes it to the current one once it runs (reserved-vms.tf).
kick() {
  local image token group args g stopped vm env=() rc f last fails seen now gap running op line
  image=$(metadata looper-image)
  [[ $image =~ ^[^[:space:]@]+@sha256:[0-9a-f]{64}$ ]] || return 0
  envs
  mkdir -p "$state"
  while read -r group args; do
    [ -n "$group" ] || continue
    if ! [[ $group =~ ^projects/[a-z0-9-]+/zones/[a-z0-9-]+/instanceGroupManagers/[a-z0-9-]+$ ]] ||
      ! [[ $args =~ ^(--repo\ [a-z0-9][a-z0-9._-]*|--org\ [A-Za-z0-9][A-Za-z0-9._-]*(\ --except\ [a-z0-9][a-z0-9._-]*(,[a-z0-9][a-z0-9._-]*)*)?)$ ]]; then
      log "kick: looper-checks [$group $args] is no check machine: skipped"
      continue
    fi
    token=$(vm_token)
    if [ -z "$token" ] || ! g=$(curl -sf --max-time 30 --retry 3 -H "Authorization: Bearer $token" "$compute/$group"); then
      log "kick: $group cannot be read: not started"
      continue
    fi
    running=''
    [ "$(field targetSize "$g")" = 0 ] || running=': running'
    stopped=$(field targetStoppedSize "$g")
    # Named, its output in Cloud Logging as the merger's (#132): the machine's events tell its exits (1 is "no check is
    # needed") from the merger's container, looper-vm's, and its reasons ("no token of the merger") are kept. The
    # attached run still writes its output to needed.log, whose last line the kick logs.
    docker rm -f looper-vm-needed >/dev/null 2>&1
    # shellcheck disable=SC2086 # args: --repo NAME, or --org ORG [--except NAME,...], checked above
    docker run --rm --name looper-vm-needed --network host --log-driver=gcplogs --log-opt gcp-log-cmd=false \
      -v "$cache:/var/lib/looper-cache" -e LOOPER_VM=1 -e LOOPER_FORGE=github \
      -e LOOPER_CACHE=/var/lib/looper-cache -e LOOPER_CHECK_DIR=/var/lib/looper-cache/needed "${env[@]}" \
      "$image" bash -c "$needed_script" needed $args > "$state/needed.log" 2>&1
    rc=$?
    line=$(tail -n 1 "$state/needed.log")
    log "kick: ${group##*/}$running: ${line:0:300}"
    if [ -n "$running" ]; then
      [ "$rc" != 0 ] || ! stalled "$line" || restart "$group" "${line:0:300}"
      continue
    fi
    f=$state/kick-${group##*/}
    [ "$rc" = 1 ] && rm -f "$f"
    [ "$rc" = 0 ] || continue
    read -r last fails seen 2> /dev/null < "$f" || last=0 fails=0 seen=0
    now=$(date +%s)
    if [ "${last:-0}" != 0 ]; then
      gap=$((900 << fails)); [ "$gap" -le 21600 ] || gap=21600
      [ "${seen:-0}" != 0 ] || { seen=$now; echo "$last $fails $seen" > "$f"; }
      if [ $((seen - last)) -lt "$gap" ]; then
        if [ $((now - seen)) -lt "$gap" ]; then
          log "kick: ${group##*/}: stopped $(((seen - last) / 60))m after its start, its check still needed: started again in $(((gap - now + seen + 59) / 60))m"
          continue
        fi
        [ "$fails" -ge 5 ] || fails=$((fails + 1))
      else
        fails=0
      fi
    fi
    if [ "$stopped" != 0 ]; then
      vm=$(curl -sf --max-time 30 --retry 3 -X POST -H "Authorization: Bearer $token" -H 'Content-Length: 0' "$compute/$group/listManagedInstances" |
        sed -n 's/.*"instance"[[:space:]]*:[[:space:]]*"\(https:[^"]*\)".*/\1/p' | head -n 1)
      if [ -z "$vm" ] || ! op=$(curl -sf --max-time 30 --retry 3 -X POST -H "Authorization: Bearer $token" -H 'Content-Type: application/json' \
        -d "{\"instances\":[\"$vm\"]}" "$compute/$group/startInstances"); then
        log "kick: ${group##*/}: its stopped VM could not be started"
        continue
      fi
      started "$group" "its stopped VM started" "its stopped VM ${vm##*/} could not be started" "$op" || continue
    elif op=$(curl -sf --max-time 30 --retry 3 -X POST -H "Authorization: Bearer $token" -H 'Content-Length: 0' "$compute/$group/resize?size=1"); then
      started "$group" "sized to 1" "could not be sized to 1" "$op" || continue
    else
      log "kick: ${group##*/}: could not be sized to 1"
      continue
    fi
    echo "$now ${fails:-0} 0" > "$f"
  done <<< "$(metadata looper-checks)"
  return 0
}

# The orchestrator, beside the merger's container: a kick every LOOPER_VM_KICK seconds until the run ends it.
orchestrate() {
  local s
  trap 'kill "$s" 2>/dev/null; exit 0' TERM
  while :; do
    sleep "$kick_every" & s=$!
    wait "$s"
    kick
  done
}

# retain_proc_builds: the build names in use, one per line. Read the host's process table once for the whole pass:
# a path under the cache, or under the data disk's cache directory it is bind-mounted from (the same files).
# A process or an fd can vanish during the scan. Failure to list the process table itself keeps all builds.
retain_proc_builds() {
  local proc=$root/proc pids pid
  [[ -d $proc && -x $proc ]] || return 1
  pids=$(find -H "$proc" -mindepth 1 -maxdepth 1 -type d -name '[0-9]*' -printf '%f\n') || return 1
  while IFS= read -r pid; do
    [[ $pid =~ ^[0-9]+$ ]] || continue
    pid=$proc/$pid
    find "$pid/cwd" "$pid/root" "$pid/exe" "$pid/fd" -maxdepth 1 -type l -printf '%l\n' 2>/dev/null
    [ ! -r "$pid/maps" ] || awk '$6 ~ /^\// {print substr($0, index($0, "/"))}' "$pid/maps" 2>/dev/null
    [ ! -r "$pid/mountinfo" ] || awk '{print $5}' "$pid/mountinfo" 2>/dev/null
  done <<< "$pids" | awk -v builds="${cache#"$root"}/builds/" -v disk="${disk#"$root"}/cache/builds/" '
    index($0, builds) == 1 || index($0, disk) == 1 {
      name = index($0, builds) == 1 ? substr($0, length(builds) + 1) : substr($0, length(disk) + 1)
      sub(/\/.*/, "", name)
      if (!seen[name]++) print name
    }'
}

# retain_builds: only looper's mktemp directories, with nothing recently written and no process, mount or running
# container using them. The containers see the cache at its host path too, without the tests' scratch root.
retain_builds() (
  local min=${LOOPER_RETAIN_BUILD_MIN:-1440} re='^[A-Za-z0-9][A-Za-z0-9._-]*-[A-Za-z0-9]{6}$'
  local processes ids containers='' d name host_d disk_d recent reason kb total=0
  local -a running=()
  [ -d "$cache/builds" ] || return 0
  if ! cd -P "$cache/builds" || [ "$PWD" != "$cache/builds" ]; then log "retain: cannot enter builds at its own path: kept"; return 0; fi
  [[ $min =~ ^[0-9]+$ ]] || { log "retain: invalid LOOPER_RETAIN_BUILD_MIN [$min]: builds kept"; return 0; }
  processes=$(retain_proc_builds) || { log "retain: cannot list processes: builds kept"; return 0; }
  ids=$(docker ps -q) || { log "retain: docker ps failed: builds kept"; return 0; }
  if [ -n "$ids" ]; then
    mapfile -t running <<< "$ids"
    containers=$(docker inspect --format '{{.Config.WorkingDir}}{{range .Mounts}} {{.Source}}{{end}}' "${running[@]}") ||
      { log "retain: docker inspect failed: builds kept"; return 0; }
  fi
  containers=" ${containers//$'\n'/ } "
  for d in ./*; do
    [ -e "$d" ] || [ -L "$d" ] || continue
    name=${d##*/} host_d=${cache#"$root"}/builds/${d##*/} disk_d=${disk#"$root"}/cache/builds/${d##*/}
    if [ -L "$d" ] || [ ! -d "$d" ] || [[ ! $name =~ $re ]]; then reason="no land directory"
    elif grep -qxF -- "$name" <<< "$processes"; then reason="in use by a process or mount"
    elif [[ $containers == *" $host_d "* || $containers == *" $host_d/"* || $containers == *" $disk_d "* || $containers == *" $disk_d/"* ]]; then reason="in use by a container"
    elif ! recent=$(find "$d" -xdev -mmin "-$min" -print -quit); then reason="cannot check age"
    elif [ -n "$recent" ]; then reason="recently modified"
    elif ! kb=$(du -sxk -- "$d"); then reason="cannot read size"
    else
      kb=${kb%%[[:space:]]*}
      if rm -rf --one-file-system -- "$d"; then
        total=$((total + kb))
        log "retain: builds/$name removed: $((kb / 1024)) MB"
      else
        log "retain: builds/$name could not all be removed"
      fi
      continue
    fi
    log "retain: builds/$name kept: $reason"
  done
  log "retain: builds reclaimed $((total / 1024)) MB"
)

# Available KB on the cache's filesystem. An unreadable df gives no number to trim by.
retain_free() {
  df -Pk "$cache" | awk 'NR == 2 && $4 ~ /^[0-9]+$/ {print $4; ok=1} END {exit !ok}'
}

# retain_go: while the disk is short of space, trim the Go build cache one age at a time, checking df after each.
# Go bumps an entry's mtime on use and rebuilds on a miss. Its module downloads are kept.
retain_go() (
  local threshold=$1 free
  local gocache=$cache/deps/go/build days=${LOOPER_RETAIN_GO_DAYS-'4 3 2'} n minutes dir before
  local day='0*[1-9][0-9]*'
  local -a steps buckets=()
  free=$(retain_free) || { log "retain: cannot read df: Go trim skipped"; return 0; }
  [ "$((free / 1048576))" -lt "$threshold" ] || return 0
  if [[ ! $days =~ ^[[:blank:]]*$day([[:blank:]]+$day)*[[:blank:]]*$ ]]; then
    log "retain: invalid LOOPER_RETAIN_GO_DAYS [$days]: Go trim skipped"
    return 0
  fi
  read -ra steps <<< "$days"
  [ -d "$gocache" ] || return 0
  if ! cd -P "$gocache" || [ "$PWD" != "$gocache" ]; then log "retain: cannot enter GOCACHE at its own path: Go trim skipped"; return 0; fi
  for dir in ./[0-9a-f][0-9a-f]; do
    [ -d "$dir" ] && [ ! -L "$dir" ] && buckets+=("$dir")
  done
  [ "${#buckets[@]}" -gt 0 ] || return 0
  for n in "${steps[@]}"; do
    before=$free
    minutes=$(awk -v days="$n" 'BEGIN {printf "%.0f", days * 1440}')
    find "${buckets[@]}" -mindepth 1 -maxdepth 1 -type f -mmin "+$minutes" -delete || log "retain: Go entries older than $n days could not all be trimmed"
    free=$(retain_free) || { log "retain: cannot read df after $n days: Go trim stopped"; return 0; }
    log "retain: Go entries older than $n days: $(((free - before) / 1024)) MB freed, $((free / 1048576)) GB free"
    [ "$((free / 1048576))" -lt "$threshold" ] || break
  done
)

# retain: the project machine's hourly pass (#170), only on its mounted cache and one at a time.
retain() {
  local LC_ALL=C role free threshold=${LOOPER_RETAIN_FREE_GB:-40}
  role=$(metadata looper-role)
  [ "$role" = project ] || { log "retain: not the project machine: skipped"; return 0; }
  mountpoint -q "$cache" || { log "retain: cache is not mounted: skipped"; return 0; }
  if ! mkdir -p "$state" || ! exec 9> "$state/retain.lock" || ! flock -n 9; then log "retain: cannot take retain.lock: skipped"; return 0; fi
  if free=$(retain_free); then log "retain: before: $((free / 1048576)) GB free"; else log "retain: before: cannot read df"; fi
  retain_builds
  if [[ $threshold =~ ^[0-9]+$ ]]; then retain_go "$threshold"
  else log "retain: invalid LOOPER_RETAIN_FREE_GB [$threshold]: Go trim skipped"
  fi
  if free=$(retain_free); then
    log "retain: after: $((free / 1048576)) GB free"
    if [[ $threshold =~ ^[0-9]+$ ]] && [ "$((free / 1048576))" -lt "$threshold" ]; then
      log "retain: still under $threshold GB free: $((free / 1048576)) GB available"
    fi
  else
    log "retain: after: cannot read df"
  fi
  return 0
}

if [[ ${1:-} == retain && $# != 1 ]]; then echo "usage: looper-vm.sh retain" >&2; exit 2; fi
case ${1:-} in
  run) run ;;
  hub) run hub ;;
  stop) stop ;;
  post) post ;;
  kick) kick ;;
  retain) retain ;;
  *) echo "usage: looper-vm.sh run|hub|stop|post|kick|retain" >&2; exit 2 ;;
esac

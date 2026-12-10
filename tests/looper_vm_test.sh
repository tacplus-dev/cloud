#!/usr/bin/env bash
# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# Tests the looper VM's script (modules/projects/ci/files/looper-vm.sh, #108) against stubs (tests/stub/looper-vm: the
# metadata server and Compute's resize behind a stub curl, docker and systemctl), in a scratch root (LOOPER_VM_ROOT).
# With no image in the metadata, or one not by digest, nothing runs and the VM is not sized down. With one: the cache
# directory is made, or removed and made again when unusable; the image is pulled by its digest, retried a bounded
# number of times (all failed, the run fails, for systemd to start it again, and no container starts); the main
# container runs with the project's name, the cache and the VM's container socket, on the host's network. Its exit 0
# is idle: post resizes the VM's own group (the metadata's looper-group) to 0 with the VM's token, and if that fails
# powers the VM off. A non-zero exit, or an exit 0 during a stop (a spot preemption), is not idle: nothing is resized.
# stop gives the container 25 s. Before any container starts, the containers the main one starts through the socket
# (the builds) are cut off from the VM's metadata server (#111): one iptables rule in DOCKER-USER, made once; if it
# cannot be made, nothing starts. A reserved machine (#111, looper-role check or merger) runs looper-vm check or
# merger, given looper-env's LOOPER_* settings alone; the merger, which runs no project code, without the container
# socket, and never idle. A check machine's exit 0 is idle: its group stops it (stopInstances, its disk kept), or it
# powers off. The merger's machine is the orchestrator (kick): a check machine whose group runs no VM is started when
# looper-check needed says so (in the looper image, on the host's network, with the cache), its stopped VM started or
# its group sized to 1, and what came of it is said (#143): the operation's error, or the VM's state and its last
# attempt's errors; a start refused is tried again at the next kick, no backoff. One not needed or unreadable is left;
# one running is asked too, its answer logged, and left while it checks, restarted (stopped and started again, at most
# once in LOOPER_VM_STALL) when needed says its check is down, lost or none started (#153); one that stopped soon after its start,
# still needed, is started again after a backoff. A check machine that fails five times in a row stops. The project
# machine's data disk is mounted at its own directory, its cache bind-mounted at the cache and its docker Docker's data
# root (switched once a boot, the boot disk's old root emptied); its old layout moved into cache once, nothing deleted;
# no other machine's path changes. Retention checks the project disk's old land directories against a scratch process
# table and running containers, and trims the Go build cache in age order only while space is short. Needs bash and coreutils' timeout.
#
#   tests/looper_vm_test.sh
set -uo pipefail
unset LOOPER_HEARTBEAT_URL
here=$(cd "$(dirname "$0")/.." && pwd)
script=$here/modules/projects/ci/files/looper-vm.sh
failed=0
fail() { echo "FAIL $*"; failed=1; }
ok() { echo "ok   $*"; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
stub=$work/stub root=$work/root
image=ghcr.io/tacplus-dev/looper/looper-vm@sha256:$(printf '%064d' 1)
group=projects/tacplus-ci/zones/us-central1-b/instanceGroupManagers/looper-vm-tacplus

# world IMAGE: a fresh VM whose metadata names tacplus, IMAGE and its group.
world() {
  rm -rf "$stub" "$root" && mkdir -p "$stub/attributes" "$root"
  printf %s tacplus > "$stub/attributes/looper-repo"
  printf %s "$1" > "$stub/attributes/looper-image"
  printf %s "$group" > "$stub/attributes/looper-group"
  echo 52428800 > "$stub/df-avail-kb"
  : > "$stub/calls"; : > "$stub/docker"; : > "$stub/systemctl"; : > "$stub/mount"; : > "$stub/iptables"
}
# looper ARG: the script, as the unit runs it; its status in $rc.
looper() {
  PATH=$here/tests/stub/looper-vm:$PATH STUB_LOOPER_VM=$stub LOOPER_VM_ROOT=$root LOOPER_VM_SCRIPT=$script LOOPER_VM_POLL=0 LOOPER_VM_KICK=3600 LOOPER_VM_WATCH=0 \
    timeout 60 bash "$script" "$@" >> "$work/out" 2>&1
  rc=$?
}
# The rule that keeps the build containers (Docker's bridge, forwarded through DOCKER-USER) off the metadata server:
# every TCP port but DNS's, which the containers' resolver is.
cutoff="-w -I DOCKER-USER -d 169.254.169.254/32 -p tcp ! --dport 53 -j REJECT --reject-with tcp-reset"
resized() { grep -qxF "POST https://compute.googleapis.com/compute/v1/$group/resize?size=0 Bearer vm-token" "$stub/calls"; }

# No image yet (looper#239): nothing runs, and the group is left as it is.
world ""
looper run
[ "$rc" = 0 ] && [ ! -s "$stub/docker" ] && ok "no image: the run exits 0 and starts no container" || fail "no image: exit $rc, docker: $(cat "$stub/docker")"
looper post
! resized && [ ! -s "$stub/systemctl" ] && ok "no image: the group is not resized, the VM not powered off" || fail "no image: $(cat "$stub/calls" "$stub/systemctl")"

# An image not by digest: refused, nothing runs.
world ghcr.io/tacplus-dev/looper/looper-vm:1.0
looper run
[ "$rc" = 0 ] && [ ! -s "$stub/docker" ] && ok "an image by tag is refused: no pull, no container" || fail "an image by tag: exit $rc, docker: $(cat "$stub/docker")"

# The image runs: pulled by digest, the container with the repo, the cache and the socket; exit 0 is idle.
world "$image"
looper run
expected="docker run --rm --name looper-vm --network host --log-driver=gcplogs --log-opt gcp-log-cmd=false -v /var/run/docker.sock:/var/run/docker.sock -v $root/var/lib/looper-cache:/var/lib/looper-cache -e LOOPER_CACHE=/var/lib/looper-cache -e LOOPER_CACHE_HOST=$root/var/lib/looper-cache -e LOOPER_VM_REPO=tacplus $image looper-vm --repo tacplus"
[ "$rc" = 0 ] && grep -qxF "docker pull $image" "$stub/docker" && grep -qxF "$expected" "$stub/docker" &&
  ok "the image is pulled by digest and runs with the repo, the cache and the container socket" || fail "the run: exit $rc, docker: $(cat "$stub/docker")"
[ -d "$root/var/lib/looper-cache" ] && ok "the cache directory is made" || fail "no cache directory"
[ "$(cat "$stub/mount")" = "mountpoint -q $root/var/lib/looper-cache
mount --bind $root/var/lib/looper-cache $root/var/lib/looper-cache
mount -o remount,bind,exec $root/var/lib/looper-cache" ] && ok "the cache is bind-mounted on itself and remounted exec (looper#245)" || fail "the cache mount: $(cat "$stub/mount")"
! grep -qiE 'token|secret|key' "$stub/docker" && ok "the container is given no credential" || fail "a credential on docker's command line: $(cat "$stub/docker")"
grep -qxF "iptables ${cutoff/-I/-C}" "$stub/iptables" && grep -qxF "iptables $cutoff" "$stub/iptables" &&
  ok "the build containers are cut off from the metadata server (#111)" || fail "the metadata cut-off: $(cat "$stub/iptables")"
looper post
resized && [ ! -s "$stub/systemctl" ] && ok "idle: the VM's own group is resized to 0 with the VM's token" || fail "idle: $(cat "$stub/calls" "$stub/systemctl")"

: > "$stub/calls"
looper post
! resized && ok "a second post (a restart's) resizes nothing" || fail "a second post resized again"

# A restart's run finds the rule made: it is not made twice.
world "$image"
: > "$stub/iptables-rule"
looper run
[ "$rc" = 0 ] && ! grep -q -- ' -I ' "$stub/iptables" && grep -q '^docker run ' "$stub/docker" && ok "the cut-off made already is not made again" || fail "the cut-off again: $(cat "$stub/iptables")"

# The cut-off cannot be made: nothing starts, and systemd tries again (#111: build containers must not reach it).
world "$image"
: > "$stub/iptables-fails"
looper run
[ "$rc" = 1 ] && ! grep -q '^docker run ' "$stub/docker" && ok "no cut-off: no container, the run fails" || fail "no cut-off: exit $rc, docker: $(cat "$stub/docker")"
looper post
! resized && ok "no cut-off is not idle" || fail "no cut-off resized the group"

# A reserved machine (#111): the rolling check runs looper-vm check, with the socket (its builds), the cache and its
# app's IDs (looper-env), a line that is no LOOPER_* setting left out.
check_group=projects/tacplus-ci/zones/us-central1-b/instanceGroupManagers/check-tacplus
world "$image"
printf %s check > "$stub/attributes/looper-role"
printf %s "$check_group" > "$stub/attributes/looper-group"
printf '%s\n' LOOPER_MANAGER_APP_ID=5632100 LOOPER_MANAGER_INSTALLATION_ID=179024536 'PATH=/evil' 'LOOPER_X=a b' > "$stub/attributes/looper-env"
looper run
grep -qxF "docker run --rm --name looper-vm --network host --log-driver=gcplogs --log-opt gcp-log-cmd=false -v /var/run/docker.sock:/var/run/docker.sock -v $root/var/lib/looper-cache:/var/lib/looper-cache -e LOOPER_CACHE=/var/lib/looper-cache -e LOOPER_CACHE_HOST=$root/var/lib/looper-cache -e LOOPER_VM_REPO=tacplus -e LOOPER_MANAGER_APP_ID=5632100 -e LOOPER_MANAGER_INSTALLATION_ID=179024536 $image looper-vm check --repo tacplus" "$stub/docker" &&
  grep -qxF "iptables $cutoff" "$stub/iptables" && ok "a rolling check's machine runs looper-vm check with its app's IDs alone, its builds cut off from the metadata server" || fail "the check: exit $rc, docker: $(cat "$stub/docker")"
[ "$rc" = 0 ] && ok "a check machine's exit 0 is idle (every check ended idle)" || fail "a check machine's exit 0: $rc"
looper post
grep -qxF "POST https://compute.googleapis.com/compute/v1/$check_group/stopInstances Bearer vm-token {\"instances\":[\"https://compute.googleapis.com/compute/v1/projects/tacplus-ci/zones/us-central1-b/instances/check-tacplus-x1y2\"]}" "$stub/calls" &&
  ! grep -q 'resize' "$stub/calls" && [ ! -s "$stub/systemctl" ] && ok "idle, a check machine's group stops it, its cache disk kept" || fail "a check machine's idle: $(cat "$stub/calls" "$stub/systemctl")"
world "$image"
printf %s check > "$stub/attributes/looper-role"; printf %s "$check_group" > "$stub/attributes/looper-group"
: > "$stub/resize-fails"
looper run
looper post
grep -qxF "systemctl poweroff --no-block" "$stub/systemctl" && ok "idle, its stop refused: a check machine powers off" || fail "a check machine's stop refused: $(cat "$stub/systemctl")"
world "$image"
printf %s check > "$stub/attributes/looper-role"; printf %s "$check_group" > "$stub/attributes/looper-group"
: > "$stub/preempt"
looper run
looper post
! grep -q stopInstances "$stub/calls" && [ ! -s "$stub/systemctl" ] && ok "a check machine's exit 0 during a stop is not idle" || fail "a check machine's stop: $(cat "$stub/calls")"

# A check machine that fails five times in a row (its identity refused, its image gone) stops rather than run on.
world "$image"
printf %s check > "$stub/attributes/looper-role"; printf %s "$check_group" > "$stub/attributes/looper-group"
echo 3 > "$stub/exit"
for _ in 1 2 3 4; do looper run; run_rc=$rc; looper post; [ "$run_rc" = 3 ] || break; done
[ "$run_rc" = 3 ] && ! grep -q stopInstances "$stub/calls" && ok "a check machine's four failures in a row are systemd's to start again" || fail "four failures: exit $run_rc, $(cat "$stub/calls")"
looper run
run_rc=$rc
looper post
[ "$run_rc" = 0 ] && grep -q "$check_group/stopInstances" "$stub/calls" && ok "its fifth failure in a row stops it" || fail "a fifth failure: exit $run_rc, $(cat "$stub/calls")"
rm -f "$stub/exit"; looper run; looper post; echo 3 > "$stub/exit"; : > "$stub/calls"
looper run
run_rc=$rc
looper post
[ "$run_rc" = 3 ] && ! grep -q stopInstances "$stub/calls" && ok "a check that ends idle starts the count again" || fail "the count after an idle exit: exit $run_rc"

# The merger's machine runs no project code (#111): looper-vm merger, with no container socket, as its app; never idle.
world "$image"
printf '' > "$stub/attributes/looper-repo"; printf %s tacplus-dev > "$stub/attributes/looper-org"; printf %s merger > "$stub/attributes/looper-role"
printf '%s\n' LOOPER_MERGER_KEY=tacplus-manager 'LOOPER_CHECK_LOGIN=tacplus-manager[bot]' > "$stub/attributes/looper-env"
printf '%s\n' "$check_group --repo tacplus" > "$stub/attributes/looper-checks"
looper run
grep -qxF "docker run --rm --name looper-vm --network host --log-driver=gcplogs --log-opt gcp-log-cmd=false -v $root/var/lib/looper-cache:/var/lib/looper-cache -e LOOPER_CACHE=/var/lib/looper-cache -e LOOPER_CACHE_HOST=$root/var/lib/looper-cache -e LOOPER_VM_REPO=tacplus-dev -e LOOPER_MERGER_KEY=tacplus-manager -e LOOPER_CHECK_LOGIN=tacplus-manager[bot] $image looper-vm merger --org tacplus-dev" "$stub/docker" &&
  ok "the merger's machine runs looper-vm merger as its app, with no container socket" || fail "the merger: exit $rc, docker: $(cat "$stub/docker")"
[ "$rc" != 0 ] && ok "the merger's exit 0 is not idle: systemd starts it again" || fail "the merger's exit 0 ended the unit"
looper post
! grep -q -e resize -e Instances "$stub/calls" && ok "the merger's machine never sizes itself down" || fail "the merger resized: $(cat "$stub/calls")"

# The orchestrator (the merger's machine, #111): a kick asks looper-check needed of a check machine that runs no VM, in
# the looper image on the host's network with the cache and the merger's settings, and starts its stopped VM.
# merger_world: the merger's machine, its checks tacplus's machine and the org's (less tacplus), each group at
# SIZE STOPPED (none: a group that cannot be read).
org_group=projects/tacplus-ci/zones/us-central1-b/instanceGroupManagers/check-tacplus-dev
merger_world() {
  world "$image"
  printf '' > "$stub/attributes/looper-repo"; printf %s tacplus-dev > "$stub/attributes/looper-org"; printf %s merger > "$stub/attributes/looper-role"
  printf '%s\n' LOOPER_MERGER_KEY=tacplus-manager > "$stub/attributes/looper-env"
  printf '%s\n' "$check_group --repo tacplus" "$org_group --org tacplus-dev --except tacplus" > "$stub/attributes/looper-checks"
  [ "$1" = none ] || printf '{\n "name": "check-tacplus",\n "targetSize": %s,\n "targetStoppedSize": %s\n}\n' "$1" "$2" > "$stub/group-check-tacplus"
  printf '{\n "name": "check-tacplus-dev",\n "targetSize": 1\n}\n' > "$stub/group-check-tacplus-dev"
  printf '{\n "managedInstances": [\n  {\n   "instance": "https://www.googleapis.com/compute/v1/projects/tacplus-ci/zones/us-central1-b/instances/check-tacplus-x1y2",\n   "instanceStatus": "TERMINATED"\n  }\n ]\n}\n' > "$stub/managed"
}
needed_run="docker run --rm --name looper-vm-needed --network host --log-driver=gcplogs --log-opt gcp-log-cmd=false -v $root/var/lib/looper-cache:/var/lib/looper-cache -e LOOPER_VM=1 -e LOOPER_FORGE=github -e LOOPER_CACHE=/var/lib/looper-cache -e LOOPER_CHECK_DIR=/var/lib/looper-cache/needed -e LOOPER_MERGER_KEY=tacplus-manager $image bash -c "
merger_world 0 1
echo 0 > "$stub/needed-exit"
looper kick
grep -qF "$needed_run" "$stub/docker" && grep -q ' needed --repo tacplus$' "$stub/docker" &&
  ok "a kick asks needed of a check machine at 0, in the looper image with the cache" || fail "the kick's question: $(cat "$stub/docker")"
# One running is asked too (#143), its answer logged; while it checks, it is left.
grep -q ' needed --org tacplus-dev --except tacplus$' "$stub/docker" && grep -q 'kick: check-tacplus-dev: running: stub: needed exit 0$' "$work/out" &&
  ! grep -q "$org_group/" "$stub/calls" && [ ! -f "$root/run/looper-vm/kick-check-tacplus-dev" ] &&
  ok "a check machine running is asked too, its answer logged, and left" || fail "the running one: $(cat "$stub/docker" "$stub/calls")"
# Named, its output in Cloud Logging (#132): the machine's events tell the kick's exits from the merger's (looper-vm).
grep -B1 -F "$needed_run" "$stub/docker" | head -n 1 | grep -qxF "docker rm -f looper-vm-needed" &&
  grep -q 'kick: check-tacplus: stub: needed exit 0$' "$work/out" &&
  ok "the kick's container is looper-vm-needed, any left one removed first, its last line still logged" || fail "the kick's name: $(cat "$stub/docker")"
grep -qxF "POST https://compute.googleapis.com/compute/v1/$check_group/startInstances Bearer vm-token {\"instances\":[\"https://www.googleapis.com/compute/v1/projects/tacplus-ci/zones/us-central1-b/instances/check-tacplus-x1y2\"]}" "$stub/calls" &&
  ! grep -q resize "$stub/calls" && ok "needed, the check machine's stopped VM is started (its cache disk with it)" || fail "the start: $(cat "$stub/calls")"
# What came of the start is said (#143): its operation polled to DONE, then the VM's state.
grep -qxF "GET https://compute.googleapis.com/compute/v1/projects/tacplus-ci/zones/us-central1-b/operations/operation-1 Bearer vm-token" "$stub/calls" &&
  grep -q 'kick: check-tacplus: its stopped VM started, but check-tacplus-x1y2 is TERMINATED (NONE) [0-9]*s after$' "$work/out" &&
  ok "a start's operation is polled to DONE, and a VM not running after it is said" || fail "the start's operation: $(cat "$stub/calls" "$work/out")"
merger_world 0 1
echo 0 > "$stub/needed-exit"
printf '{\n "managedInstances": [\n  {\n   "instance": "https://www.googleapis.com/compute/v1/projects/tacplus-ci/zones/us-central1-b/instances/check-tacplus-x1y2",\n   "instanceStatus": "RUNNING",\n   "currentAction": "NONE"\n  }\n ]\n}\n' > "$stub/managed-started"
looper kick
grep -q 'kick: check-tacplus: its stopped VM started: check-tacplus-x1y2 is RUNNING$' "$work/out" && [ -f "$root/run/looper-vm/kick-check-tacplus" ] &&
  ok "a VM running after its start is said so" || fail "the VM running: $(cat "$work/out")"
# The operation's error (a quota, a resume refused): said, with its code and message, and tried again at the next kick.
merger_world 0 1
echo 0 > "$stub/needed-exit"
printf '{\n "kind": "compute#operation",\n "status": "DONE",\n "error": {\n  "errors": [\n   {\n    "code": "QUOTA_EXCEEDED",\n    "message": "Quota \047C4A_CPUS\047 exceeded.  Limit: 24.0 in region us-central1."\n   }\n  ]\n },\n "warnings": [\n  {\n   "code": "NO_RESULTS_ON_PAGE",\n   "message": "ignored"\n  }\n ]\n}\n' > "$stub/operation"
looper kick
grep -qF "kick: check-tacplus: its stopped VM check-tacplus-x1y2 could not be started: QUOTA_EXCEEDED: Quota 'C4A_CPUS' exceeded.  Limit: 24.0 in region us-central1." "$work/out" &&
  ! grep -q ignored "$work/out" && [ ! -f "$root/run/looper-vm/kick-check-tacplus" ] &&
  ok "a start whose operation failed is said, its code and message, and leaves no backoff" || fail "the operation's error: $(cat "$work/out")"
: > "$stub/calls"
looper kick
grep -q startInstances "$stub/calls" && ok "a start refused is tried again at the next kick" || fail "after a refused start: $(cat "$stub/calls")"
# The VM's last attempt failed (its creation over a quota): said.
merger_world 0 0
echo 0 > "$stub/needed-exit"
printf '{\n "managedInstances": [\n  {\n   "instance": "https://www.googleapis.com/compute/v1/projects/tacplus-ci/zones/us-central1-b/instances/check-tacplus-a1b2",\n   "instanceStatus": "PROVISIONING",\n   "currentAction": "CREATING",\n   "lastAttempt": {\n    "errors": {\n     "errors": [\n      {\n       "code": "QUOTA_EXCEEDED",\n       "message": "Quota \047HYPERDISK_BALANCED_TOTAL_GB\047 exceeded.  Limit: 500.0 in region us-central1."\n      }\n     ]\n    }\n   }\n  }\n ]\n}\n' > "$stub/managed-started"
looper kick
grep -qF "kick: check-tacplus: sized to 1, but check-tacplus-a1b2 is PROVISIONING (CREATING): QUOTA_EXCEEDED: Quota 'HYPERDISK_BALANCED_TOTAL_GB' exceeded.  Limit: 500.0 in region us-central1." "$work/out" &&
  ok "a VM whose last attempt failed is said, its code and message" || fail "the last attempt: $(cat "$work/out")"
merger_world 0 0
echo 0 > "$stub/needed-exit"
looper kick
grep -qxF "POST https://compute.googleapis.com/compute/v1/$check_group/resize?size=1 Bearer vm-token" "$stub/calls" && ! grep -q startInstances "$stub/calls" &&
  ok "needed, a check machine with no VM yet is sized to 1" || fail "the first VM: $(cat "$stub/calls")"
merger_world 0 1
looper kick
grep -q ' needed --repo tacplus$' "$stub/docker" && ! grep -q -e startInstances -e resize "$stub/calls" && ok "not needed: nothing is started" || fail "not needed: $(cat "$stub/calls")"
merger_world 0 1
echo 2 > "$stub/needed-exit"
looper kick
! grep -q -e startInstances -e resize "$stub/calls" && ok "needed cannot tell: nothing is started" || fail "needed unreadable: $(cat "$stub/calls")"
merger_world none
echo 0 > "$stub/needed-exit"
printf '%s\n' "$check_group --repo tacplus" "$check_group --repo 'x;y'" > "$stub/attributes/looper-checks"
looper kick
! grep -q ' needed ' "$stub/docker" && ! grep -q -e startInstances -e resize "$stub/calls" && ok "a group that cannot be read, or a looper-checks line that is no check machine, is left" || fail "unreadable group: $(cat "$stub/docker" "$stub/calls")"
# A machine that stopped soon after its start, its check still needed, ended without a verdict: it is started again
# once its backoff (15 minutes, doubled each time) has passed since it stopped; a look that finds it not needed ends it.
merger_world 0 1
echo 0 > "$stub/needed-exit"
looper kick
: > "$stub/calls"
looper kick
! grep -q startInstances "$stub/calls" && grep -q 'stopped 0m after its start, its check still needed: started again in 15m' "$work/out" &&
  ok "a check machine that stopped at once, still needed, waits out its backoff" || fail "the backoff: $(cat "$stub/calls")"
kicked=$root/run/looper-vm/kick-check-tacplus
read -r last fails seen < "$kicked"
echo "$((last - 1000)) $fails $((seen - 1000))" > "$kicked"
looper kick
read -r last fails seen < "$kicked"
grep -q startInstances "$stub/calls" && [ "$fails" = 1 ] && ok "its backoff passed, it is started again, the next backoff doubled" || fail "after the backoff: fails $fails, $(cat "$stub/calls")"
echo 1 > "$stub/needed-exit"
looper kick
[ ! -f "$kicked" ] && ok "a look that finds its check not needed ends the backoff" || fail "the backoff record stays: $(cat "$kicked")"
echo "$(($(date +%s) - 3600)) 0 0" > "$kicked"
echo 0 > "$stub/needed-exit"; : > "$stub/calls"
looper kick
read -r last fails seen < "$kicked"
grep -q startInstances "$stub/calls" && [ "$fails" = 0 ] && ok "a machine that ran past its backoff is started at once, no backoff" || fail "a long run: fails $fails, $(cat "$stub/calls")"
# A check machine running that checks nothing (cloud#153; looper#365): needed's line says the check is down, lost, or
# that none started in LOOPER_VM_STALL (10 minutes, its boot and pull) of main's wait. Its VM is restarted within that
# kick: stopped (stopInstances, its operation polled to DONE) and started again, its cache disk kept, what came of it
# said; at most once in LOOPER_VM_STALL of its last start or restart, so that a slow boot is no restart loop.
# stalled_world LINE: tacplus's check machine alone, running its VM, needed's line LINE.
stalled_world() {
  merger_world 1 0
  printf '%s\n' "$check_group --repo tacplus" > "$stub/attributes/looper-checks"
  echo 0 > "$stub/needed-exit"
  printf '%s\n' "$1" > "$stub/needed-line"
  printf '{\n "managedInstances": [\n  {\n   "instance": "https://www.googleapis.com/compute/v1/projects/tacplus-ci/zones/us-central1-b/instances/check-tacplus-x1y2",\n   "instanceStatus": "RUNNING",\n   "currentAction": "NONE"\n  }\n ]\n}\n' > "$stub/managed"
  cp "$stub/managed" "$stub/managed-started"
}
vm_url=https://www.googleapis.com/compute/v1/projects/tacplus-ci/zones/us-central1-b/instances/check-tacplus-x1y2
down="needed: main 90624c1 has no verdict of the check, and main has waited 64m since main-green a595758 (its oldest unchecked merge 7c93c9b), over one gate's age (60m), none started: the check is down"
stalled_world "$down"
looper kick
[ "$(grep -oE '/(stopInstances|startInstances) ' "$stub/calls" | tr -d '\n')" = "/stopInstances /startInstances " ] &&
  grep -qxF "POST https://compute.googleapis.com/compute/v1/$check_group/stopInstances Bearer vm-token {\"instances\":[\"$vm_url\"]}" "$stub/calls" &&
  grep -qxF "POST https://compute.googleapis.com/compute/v1/$check_group/startInstances Bearer vm-token {\"instances\":[\"$vm_url\"]}" "$stub/calls" &&
  [ "$(grep -c 'operations/operation-1 Bearer' "$stub/calls")" = 2 ] &&
  ok "a running check machine whose check is down is stopped, its stop polled to DONE, and started again" || fail "the down check's restart: $(cat "$stub/calls")"
grep -qxF "looper-vm: kick: check-tacplus: running, but it checks nothing ($down): restarted" "$work/out" &&
  grep -q 'kick: check-tacplus: its stopped VM started: check-tacplus-x1y2 is RUNNING$' "$work/out" &&
  [ -f "$root/run/looper-vm/restart-check-tacplus" ] && ok "its restart is said, and what came of it, and recorded" || fail "the restart's lines: $(cat "$work/out")"
: > "$stub/calls"
looper kick
! grep -q -e stopInstances -e startInstances "$stub/calls" && grep -q 'kick: check-tacplus: running, but it checks nothing (.*): started or restarted 0m ago, again in 10m at the earliest$' "$work/out" &&
  ok "it is restarted at most once in LOOPER_VM_STALL, so that a slow boot is no restart loop" || fail "a restart loop: $(cat "$stub/calls")"
echo "$(($(date +%s) - 700))" > "$root/run/looper-vm/restart-check-tacplus"
looper kick
grep -q stopInstances "$stub/calls" && ok "past LOOPER_VM_STALL, it is restarted again" || fail "no restart past the bound: $(cat "$stub/calls")"
stalled_world "needed: main 7c93c9b has a check pending 125m (checking 7c93c9b), over two gates' age (120m): it is lost, to be checked again"
looper kick
grep -q stopInstances "$stub/calls" && grep -q startInstances "$stub/calls" && ok "a running check machine whose check is lost is restarted" || fail "the lost check: $(cat "$stub/calls")"
for waited in 4:no 12:yes; do
  stalled_world "needed: main 90624c1 has no verdict of the check (main waiting ${waited%:*}m since main-green a595758, none started)"
  looper kick
  if [ "${waited#*:}" = yes ]; then
    grep -q stopInstances "$stub/calls" && ok "none started in ${waited%:*}m of main's wait, past LOOPER_VM_STALL: restarted" || fail "none started ${waited%:*}m: $(cat "$stub/calls")"
  else
    ! grep -q -e stopInstances -e startInstances "$stub/calls" && ok "none started in ${waited%:*}m of main's wait, its boot and pull: left" || fail "none started ${waited%:*}m: $(cat "$stub/calls")"
  fi
done
stalled_world "needed: main 90624c1 has no verdict of the check, checking 90624c1"
looper kick
! grep -q -e stopInstances -e startInstances "$stub/calls" && ok "a running check machine that checks is left" || fail "a checking machine restarted: $(cat "$stub/calls")"
stalled_world "$down"
echo 2 > "$stub/needed-exit"
looper kick
! grep -q -e stopInstances -e startInstances "$stub/calls" && ok "needed that cannot tell restarts nothing" || fail "an unreadable needed restarted: $(cat "$stub/calls")"
stalled_world "$down"
mkdir -p "$root/run/looper-vm" && echo "$(($(date +%s) - 120)) 0 0" > "$root/run/looper-vm/kick-check-tacplus"
looper kick
! grep -q stopInstances "$stub/calls" && ok "a machine started within LOOPER_VM_STALL (its boot) is not restarted" || fail "a booting machine restarted: $(cat "$stub/calls")"
stalled_world "$down"
printf '{\n "kind": "compute#operation",\n "status": "DONE",\n "error": {\n  "errors": [\n   {\n    "code": "RESOURCE_NOT_READY",\n    "message": "busy"\n   }\n  ]\n }\n}\n' > "$stub/operation"
looper kick
grep -q stopInstances "$stub/calls" && ! grep -q startInstances "$stub/calls" &&
  grep -qF "kick: check-tacplus: its VM check-tacplus-x1y2 could not be stopped: RESOURCE_NOT_READY: busy" "$work/out" &&
  ok "a stop whose operation failed is said, and nothing is started" || fail "a failed stop: $(cat "$stub/calls" "$work/out")"
stalled_world "$down"
: > "$stub/resize-fails"
looper kick
grep -qF "kick: check-tacplus: running, but it checks nothing ($down): its VM could not be stopped" "$work/out" && [ ! -f "$root/run/looper-vm/restart-check-tacplus" ] &&
  ok "a stop refused is said, and tried again at the next kick" || fail "a refused stop: $(cat "$work/out")"

merger_world 0 0
echo 0 > "$stub/needed-exit"
printf '{"name": "check-tacplus-dev", "targetSize": 0}' > "$stub/group-check-tacplus-dev"
printf '%s\n' "$org_group --org tacplus-dev --except tacplus" > "$stub/attributes/looper-checks"
looper kick
grep -q ' needed --org tacplus-dev --except tacplus$' "$stub/docker" && grep -qxF "POST https://compute.googleapis.com/compute/v1/$org_group/resize?size=1 Bearer vm-token" "$stub/calls" &&
  ok "the org's check machine is asked for the org less the repositories with their own" || fail "the org's check: $(cat "$stub/docker" "$stub/calls")"
merger_world 0 1
echo 0 > "$stub/needed-exit"
looper run
[ "$rc" = 1 ] && ! grep -q ' needed ' "$stub/docker" && ok "the merger's run starts its orchestrator beside it, and ends it with the container" || fail "the merger's run with checks: exit $rc, $(cat "$stub/docker")"

# The project machine (#157; decisions/project-looper-2026-12-02.md): looper-vm project for the org, with the socket
# (its parent builds what it commits), as the merger's app; never idle. Its cache is its persistent data disk
# (looper-data), formatted only when it holds no filesystem, and mounted before anything starts; no disk, or no mount,
# and nothing starts. The hub (its own unit) runs beside it, looper-vm hub, on the same disk.
data=$root/dev/disk/by-id/google-looper-data disk=$root/mnt/disks/looper-data
project_world() {
  world "$image"
  printf '' > "$stub/attributes/looper-repo"; printf %s tacplus-dev > "$stub/attributes/looper-org"; printf %s project > "$stub/attributes/looper-role"
  printf '%s\n' LOOPER_MERGER_KEY=tacplus-merger LOOPER_ORG=tacplus-dev > "$stub/attributes/looper-env"
  mkdir -p "${data%/*}" "$root/proc" && : > "$data"
}
project_world
looper run
grep -qxF "docker run --rm --name looper-vm --network host --log-driver=gcplogs --log-opt gcp-log-cmd=false -v /var/run/docker.sock:/var/run/docker.sock -v $root/var/lib/looper-cache:/var/lib/looper-cache -e LOOPER_CACHE=/var/lib/looper-cache -e LOOPER_CACHE_HOST=$root/var/lib/looper-cache -e LOOPER_VM_REPO=tacplus-dev -e LOOPER_MERGER_KEY=tacplus-merger -e LOOPER_ORG=tacplus-dev $image looper-vm project --org tacplus-dev" "$stub/docker" &&
  grep -qxF "iptables $cutoff" "$stub/iptables" && ok "the project machine runs looper-vm project for the org, with the socket, as its app" || fail "the project: exit $rc, docker: $(cat "$stub/docker")"
[ "$rc" != 0 ] && ok "the project's exit 0 is not idle: systemd starts it again" || fail "the project's exit 0 ended the unit"
looper post
! grep -q -e resize -e Instances "$stub/calls" && ! grep -q poweroff "$stub/systemctl" && ok "the project machine never sizes itself down" || fail "the project resized: $(cat "$stub/calls" "$stub/systemctl")"
grep -qxF "mkfs.ext4 -q -m 0 -L looper-data $data" "$stub/mount" && grep -qxF "mount -o discard,defaults $data $disk" "$stub/mount" &&
  [ "$(grep -n -m1 "^mount -o discard" "$stub/mount" | cut -d: -f1)" -lt "$(grep -n -m1 '^mount --bind' "$stub/mount" | cut -d: -f1)" ] &&
  grep -qxF "mount --bind $disk/cache $root/var/lib/looper-cache" "$stub/mount" && grep -qxF "mount -o remount,bind,exec $root/var/lib/looper-cache" "$stub/mount" &&
  ! grep -qxF "mount --bind $root/var/lib/looper-cache $root/var/lib/looper-cache" "$stub/mount" &&
  ok "a new data disk is formatted, mounted at $disk, its cache bind-mounted at the cache (exec) before it is used" || fail "the data disk: $(cat "$stub/mount")"
[ "$(grep -c 'looper-heartbeat-url' "$work/out")" = 1 ] && grep -qF 'looper-heartbeat-url: no version' "$work/out" && ! grep -q LOOPER_HEARTBEAT_URL "$stub/docker" &&
  ok "a missing heartbeat version is logged once and the project starts with it unset" || fail "missing heartbeat handling"
# The same VM picks up the first version on the next container start.
printf '%s' "$RANDOM-$RANDOM-$RANDOM" > "$stub/heartbeat"
looper run
[ -f "$stub/heartbeat-received" ] && grep -qF -- ' -e LOOPER_HEARTBEAT_URL ' "$stub/docker" &&
  ! grep -qF -f "$stub/heartbeat" "$stub/docker" "$stub/calls" "$work/out" &&
  ok "only the environment carries the latest heartbeat value to the project container" || fail "heartbeat delivery or disclosure"
for error in denied timeout invalid; do
  project_world
  echo "$error" > "$stub/heartbeat-error"
  start=$(wc -l < "$work/out")
  looper run
  tail -n "+$((start + 1))" "$work/out" > "$work/heartbeat-log"
  grep -qF 'looper-heartbeat-url: read failed' "$work/heartbeat-log" &&
    ! grep -qF 'no version' "$work/heartbeat-log" && ! grep -q 'LOOPER_HEARTBEAT_URL=' "$stub/docker" &&
    ok "a $error heartbeat response is reported as a read failure" || fail "$error heartbeat handling"
done
project_world
echo 0 > "$stub/blkid-exit"
looper run
! grep -q '^mkfs' "$stub/mount" && grep -qxF "mount -o discard,defaults $data $disk" "$stub/mount" && grep -q '^docker run ' "$stub/docker" &&
  ok "a data disk with a filesystem is mounted, never formatted again" || fail "a used data disk: $(cat "$stub/mount")"
project_world
echo 8 > "$stub/blkid-exit"
looper run
[ "$rc" = 1 ] && ! grep -q '^mkfs' "$stub/mount" && ! grep -q '^docker run ' "$stub/docker" && ok "a data disk blkid cannot read is never formatted, and nothing starts" || fail "blkid failed: exit $rc, $(cat "$stub/mount" "$stub/docker")"
project_world
rm -f "$data"
looper run
[ "$rc" = 1 ] && ! grep -q '^docker run ' "$stub/docker" && ok "no data disk: nothing starts, systemd tries again" || fail "no data disk: exit $rc, $(cat "$stub/docker")"
project_world
: > "$stub/mount-fails"
looper run
[ "$rc" = 1 ] && ! grep -q '^docker run ' "$stub/docker" && ok "a data disk that cannot be mounted: nothing starts" || fail "no mount: exit $rc, $(cat "$stub/docker")"
project_world
mkdir -p "$root/var/lib" && echo state > "$root/var/lib/looper-cache"
looper run
[ "$rc" = 1 ] && [ "$(cat "$root/var/lib/looper-cache")" = state ] && ! grep -q '^docker run ' "$stub/docker" &&
  ok "the project's unusable cache is never removed (its state): nothing starts" || fail "the project's cache: exit $rc"
project_world
looper hub
! grep -q looper-heartbeat-url "$stub/calls" && ! grep -q LOOPER_HEARTBEAT_URL "$stub/docker" &&
  ok "the hub does not read or receive the heartbeat" || fail "the hub received the project heartbeat"
grep -qxF "docker run --rm --name looper-hub --network host --log-driver=gcplogs --log-opt gcp-log-cmd=false -v /var/run/docker.sock:/var/run/docker.sock -v $root/var/lib/looper-cache:/var/lib/looper-cache -e LOOPER_CACHE=/var/lib/looper-cache -e LOOPER_CACHE_HOST=$root/var/lib/looper-cache -e LOOPER_VM_REPO=tacplus-dev -e LOOPER_MERGER_KEY=tacplus-merger -e LOOPER_ORG=tacplus-dev $image looper-vm hub --org tacplus-dev" "$stub/docker" &&
  grep -qxF "mount -o discard,defaults $data $disk" "$stub/mount" && grep -qxF "mount --bind $disk/cache $root/var/lib/looper-cache" "$stub/mount" && [ "$rc" = 1 ] &&
  ok "the hub runs looper-vm hub beside the project's looper, on its data disk, and is started again on exit 0" || fail "the hub: exit $rc, docker: $(cat "$stub/docker")"
world "$image"
looper hub
[ "$rc" = 0 ] && ! grep -q '^docker run ' "$stub/docker" && ok "no hub but on the project machine" || fail "a hub elsewhere: exit $rc, $(cat "$stub/docker")"
project_world
printf %s tacplus > "$stub/attributes/looper-repo"
looper run
[ "$rc" = 0 ] && ! grep -q '^docker run ' "$stub/docker" && ok "a project machine that names a repository runs nothing" || fail "a project with a repo: exit $rc"

# Docker's data root on the data disk (2026-12-06: the 30 GB boot disk filled with the builds' images): the disk is
# mounted at its own directory ($disk) and holds cache, bind-mounted at the cache, and docker, Docker's data root, out
# of the looper's sight. Docker is switched before any container (DOCKER_OPTS in /etc/default/docker, a tmpfs on COS,
# so once a boot), restarted alone, and its old root on the boot disk emptied once the switch is made. The old layout
# (the disk's root the cache) is moved into cache once, entry by entry, nothing deleted.
# tree DIR: DIR's entries (type, mode, name, link) and its files' contents, to compare.
tree() { (cd "$1" && find . -mindepth 1 -printf '%y %m %p %l\n' | sort && find . -type f | sort | xargs -r cat | md5sum); }
# old_docker: the boot disk's docker root, with images and COS's persistent daemon.json (docker.service copies it to /etc).
old_docker() { mkdir -p "$root/var/lib/docker/overlay2/l1" "$root/var/lib/docker/tmp" && echo layer > "$root/var/lib/docker/overlay2/l1/f" && echo '{}' > "$root/var/lib/docker/daemon.json"; }
restart="systemctl restart --job-mode=ignore-dependencies docker.service"
project_world
old_docker
looper run
[ -d "$disk/cache" ] && [ -d "$disk/docker" ] && [ "$(ls -A "$disk" | tr '\n' ' ')" = "cache docker " ] && [ -z "$(ls -A "$disk/cache")" ] &&
  grep -qF "the data disk's root moved into $disk/cache: 0 entries" "$work/out" &&
  ok "a new disk gets an empty cache and docker" || fail "a new disk's layout: $(ls -A "$disk" "$disk/cache")"
[ "$(cat "$root/etc/default/docker" 2>/dev/null)" = "DOCKER_OPTS=\"--data-root=$disk/docker\"" ] && [ "$(grep -cxF "$restart" "$stub/systemctl")" = 1 ] &&
  [ "$(cat "$stub/docker-root")" = "$disk/docker" ] &&
  ok "docker's data root is set to the disk's docker (DOCKER_OPTS) and docker restarted alone, once" || fail "the switch: $(cat "$root/etc/default/docker" "$stub/systemctl" 2>&1)"
[ "$(sed -n '1,2p' "$stub/docker" | tr '\n' ' ')" = "docker info --format {{.DockerRootDir}} docker info --format {{.DockerRootDir}} " ] && grep -q '^docker run ' "$stub/docker" &&
  ok "docker is switched (and asked for its root) before any other docker call" || fail "the switch's order: $(cat "$stub/docker")"
[ "$(ls -A "$root/var/lib/docker")" = daemon.json ] && grep -qE "docker's old data root $root/var/lib/docker emptied: -?[0-9]+ MB freed on the boot disk" "$work/out" &&
  ok "the switch made, the old root on the boot disk is emptied (its daemon.json kept) and what it freed said" || fail "the old root: $(ls -AR "$root/var/lib/docker"; cat "$work/out")"
# Both units run the script: the hub's, after the looper's this boot, mounts nothing again and restarts no docker.
looper hub
[ "$(grep -cxF "$restart" "$stub/systemctl")" = 1 ] && [ "$(grep -c '^mount -o discard' "$stub/mount")" = 1 ] && grep -q '^docker run --rm --name looper-hub ' "$stub/docker" &&
  ok "the hub's run after the looper's restarts no docker and mounts nothing again" || fail "the hub after: $(cat "$stub/systemctl" "$stub/mount")"

# The old layout: every entry of the disk's root (hidden ones, a docker of the looper's, a link) moved into cache,
# lost+found kept at the root, nothing deleted or changed.
old_layout() {
  mkdir -p "$disk/lost+found" "$disk/work/tacplus" "$disk/project/children/c1" "$disk/hub/.config" "$disk/codex" "$disk/git/tacplus.git" "$disk/builds" "$disk/docker/x"
  echo state > "$disk/project/state.md"; echo w > "$disk/work/tacplus/f"; echo c > "$disk/project/children/c1/RESULT.md"
  echo sign-in > "$disk/hub/.config/token"; chmod 700 "$disk/hub"; echo k > "$disk/codex/auth.json"; echo g > "$disk/git/tacplus.git/HEAD"
  echo d > "$disk/docker/x/y"; echo stamp > "$disk/.looper-vm"; echo dots > "$disk/..odd"; ln -s project/state.md "$disk/state-link"
  echo lf > "$disk/lost+found/#12"
}
project_world
echo 0 > "$stub/blkid-exit"
old_layout
before=$(tree "$disk")
old_docker
printf '%s\n' 'REGISTRY_MIRROR="--registry-mirror=https://mirror.gcr.io"' 'DOCKER_OPTS="--log-level=warn"' > "$work/default-docker" && mkdir -p "$root/etc/default" && cp "$work/default-docker" "$root/etc/default/docker"
looper run
after=$(mkdir -p "$work/cmp/lost+found" && cp -a "$disk/lost+found/." "$work/cmp/lost+found/" && cp -a "$disk/cache/." "$work/cmp/" && tree "$work/cmp"; rm -rf "${work:?}/cmp")
[ "$before" = "$after" ] && [ "$(ls -A "$disk" | tr '\n' ' ')" = "cache docker lost+found " ] && [ -z "$(ls -A "$disk/docker")" ] &&
  [ "$(cat "$disk/cache/hub/.config/token")" = sign-in ] && [ "$(stat -c %a "$disk/cache/hub")" = 700 ] &&
  grep -qF "the data disk's root moved into $disk/cache: 10 entries" "$work/out" &&
  ok "the old layout: every root entry but lost+found moved into cache, as it was, and an empty docker made" || fail "the old layout: $(diff <(echo "$before") <(echo "$after")); $(ls -A "$disk")"
! grep -q '^mkfs' "$stub/mount" && grep -q '^docker run ' "$stub/docker" && grep -qxF "$restart" "$stub/systemctl" &&
  ok "the old layout's disk is never formatted, docker is switched and the looper starts" || fail "the old layout's run: exit $rc, $(cat "$stub/mount" "$stub/docker")"
[ "$(cat "$root/etc/default/docker")" = "REGISTRY_MIRROR=\"--registry-mirror=https://mirror.gcr.io\"
DOCKER_OPTS=\"--log-level=warn --data-root=$disk/docker\"" ] &&
  ok "/etc/default/docker's other settings and options are kept, data-root added" || fail "the kept options: $(cat "$root/etc/default/docker")"
# A next boot (a new /run and /etc): the disk is migrated already, nothing moves; docker is switched again.
rm -rf "${root:?}/run" "${root:?}/etc" "$stub/docker-root" "$stub/mounted"; old_docker; : > "$stub/systemctl"; moves=$(grep -c "moved into" "$work/out")
before=$(tree "$disk")
looper run
[ "$before" = "$(tree "$disk")" ] && [ "$(grep -c "moved into" "$work/out")" = "$moves" ] && grep -qxF "$restart" "$stub/systemctl" && [ "$(ls -A "$root/var/lib/docker")" = daemon.json ] &&
  ok "a next boot moves nothing and switches docker again" || fail "a next boot: $(cat "$stub/systemctl")"
# The same boot again (a restart of the unit): docker on the disk already, no restart, the old root left.
: > "$stub/systemctl"; old_docker
looper run
! grep -q restart "$stub/systemctl" && [ -f "$root/var/lib/docker/overlay2/l1/f" ] && grep -q '^docker run ' "$stub/docker" &&
  ok "docker on the disk already: no restart, nothing removed" || fail "already switched: $(cat "$stub/systemctl")"

# A move cut short (a boot that ended in it): the rest is moved at the next; a name in both is never overwritten.
project_world
echo 0 > "$stub/blkid-exit"
mkdir -p "$disk/cache.migrating/work" "$disk/git" && echo g > "$disk/git/HEAD" && echo w > "$disk/cache.migrating/work/f"
looper run
[ "$(cat "$disk/cache/work/f" "$disk/cache/git/HEAD" 2>/dev/null | tr '\n' ' ')" = "w g " ] && [ ! -e "$disk/cache.migrating" ] && grep -q '^docker run ' "$stub/docker" &&
  ok "a move cut short is finished at the next boot" || fail "a resumed move: $(ls -AR "$disk")"
project_world
echo 0 > "$stub/blkid-exit"
mkdir -p "$disk/cache.migrating" && echo moved > "$disk/cache.migrating/state.md" && echo root > "$disk/state.md"
looper run
[ "$rc" = 1 ] && [ "$(cat "$disk/cache.migrating/state.md")" = moved ] && [ "$(cat "$disk/state.md")" = root ] && [ ! -e "$disk/cache" ] &&
  ! grep -q '^docker run ' "$stub/docker" && ! grep -q restart "$stub/systemctl" &&
  ok "a name already moved is never overwritten: both kept, nothing starts" || fail "a collision: exit $rc, $(ls -AR "$disk")"
project_world
echo 0 > "$stub/blkid-exit"
mkdir -p "$disk" && echo junk > "$disk/cache"
looper run
[ "$rc" = 1 ] && [ "$(cat "$disk/cache")" = junk ] && ! grep -q '^docker run ' "$stub/docker" && ok "a cache on the disk that is no directory: kept, nothing starts" || fail "a cache file: exit $rc"

# The switch cannot be made: said, /etc/default/docker as it was, docker back on the boot disk, its old root kept,
# and the looper still starts; not tried again this boot.
project_world
old_docker
: > "$stub/restart-fails"
looper run
grep -qF "docker could not be restarted on $disk/docker: back to $root/var/lib/docker" "$work/out" && [ ! -e "$root/etc/default/docker" ] &&
  [ -f "$root/var/lib/docker/overlay2/l1/f" ] && grep -q '^docker run --rm --name looper-vm ' "$stub/docker" && [ "$(grep -c restart "$stub/systemctl")" = 2 ] &&
  ok "a restart that fails is said, the setting undone, the old root kept, and the looper starts" || fail "a failed restart: $(cat "$stub/systemctl" "$root/etc/default/docker" 2>&1)"
rm -f "$stub/restart-fails"
looper hub
[ "$(grep -c restart "$stub/systemctl")" = 2 ] && grep -q '^docker run --rm --name looper-hub ' "$stub/docker" &&
  ok "a switch that failed is not tried again this boot (the hub's container is not cut by a restart)" || fail "tried again: $(cat "$stub/systemctl")"
project_world
old_docker
mkdir -p "$root/etc/default" && cp "$work/default-docker" "$root/etc/default/docker"
: > "$stub/restart-ignores"
looper run
grep -qF "docker restarted, but its data root is [$root/var/lib/docker], not $disk/docker: back to $root/var/lib/docker" "$work/out" &&
  cmp -s "$work/default-docker" "$root/etc/default/docker" && [ -f "$root/var/lib/docker/overlay2/l1/f" ] && grep -q '^docker run ' "$stub/docker" &&
  ok "docker restarted on another root: said, its settings restored, nothing removed" || fail "the root unchanged: $(cat "$root/etc/default/docker")"
project_world
old_docker
mkdir -p "$root/etc/docker" && echo '{"data-root": "/var/lib/docker", "live-restore": true}' > "$root/etc/docker/daemon.json"
looper run
! grep -q restart "$stub/systemctl" && [ ! -e "$root/etc/default/docker" ] && grep -qF "daemon.json sets docker's data-root: docker stays on $root/var/lib/docker" "$work/out" &&
  [ -f "$root/var/lib/docker/overlay2/l1/f" ] && grep -q '^docker run ' "$stub/docker" &&
  ok "a daemon.json that sets data-root is left (a flag too would stop docker), said" || fail "daemon.json's data-root: $(cat "$stub/systemctl")"
project_world
: > "$stub/docker-down"
looper run
! grep -q restart "$stub/systemctl" && grep -qF "docker's data root is [], not $root/var/lib/docker: left as it is" "$work/out" &&
  ok "docker that does not answer is not switched" || fail "docker down: $(cat "$stub/systemctl")"

# Not the project machine: nothing of it, Docker's root and the boot disk's /var/lib/docker untouched.
for r in '' check merger; do
  world "$image"
  [ -z "$r" ] || printf %s "$r" > "$stub/attributes/looper-role"
  [ "$r" != merger ] || { printf '' > "$stub/attributes/looper-repo"; printf %s tacplus-dev > "$stub/attributes/looper-org"; }
  old_docker
  looper run
  ! grep -q '^docker info' "$stub/docker" && ! grep -q restart "$stub/systemctl" && [ ! -e "$disk" ] && [ ! -e "$root/etc" ] &&
    [ -f "$root/var/lib/docker/overlay2/l1/f" ] && ! grep -q "$disk" "$stub/mount" && grep -q '^docker run ' "$stub/docker" &&
    ok "a ${r:-looper} machine: no data disk, docker's root not touched" || fail "a ${r:-looper} machine: $(cat "$stub/docker" "$stub/systemctl" "$stub/mount")"
done

# A role it does not know: nothing runs.
world "$image"
printf %s build > "$stub/attributes/looper-role"
looper run
[ "$rc" = 0 ] && ! grep -q '^docker run ' "$stub/docker" && ok "an unknown looper-role runs nothing" || fail "an unknown role: exit $rc, docker: $(cat "$stub/docker")"

# An org's shared VM (decision point 12): looper-org and looper-except, no looper-repo: the parent works the org but
# the repositories with a VM of their own. An org VM that also names a repository is refused.
world "$image"
printf '' > "$stub/attributes/looper-repo"; printf %s tacplus-dev > "$stub/attributes/looper-org"; printf %s tacplus > "$stub/attributes/looper-except"
looper run
grep -qxF "docker run --rm --name looper-vm --network host --log-driver=gcplogs --log-opt gcp-log-cmd=false -v /var/run/docker.sock:/var/run/docker.sock -v $root/var/lib/looper-cache:/var/lib/looper-cache -e LOOPER_CACHE=/var/lib/looper-cache -e LOOPER_CACHE_HOST=$root/var/lib/looper-cache -e LOOPER_VM_REPO=tacplus-dev $image looper-vm --org tacplus-dev --except tacplus" "$stub/docker" &&
  ok "an org's shared VM runs looper-vm --org, less the repositories with their own VM" || fail "the org VM: exit $rc, docker: $(cat "$stub/docker")"
world "$image"
printf %s tacplus-dev > "$stub/attributes/looper-org"
looper run
[ "$rc" = 0 ] && ! grep -q '^docker run ' "$stub/docker" && ok "an org VM that names a repository too runs nothing" || fail "org and repo: exit $rc, docker: $(cat "$stub/docker")"

# The resize fails: the VM powers off, it does not loop.
world "$image"
: > "$stub/resize-fails"
looper run
looper post
[ "$rc" = 0 ] && grep -qxF "systemctl poweroff --no-block" "$stub/systemctl" && ok "idle, the resize refused: the VM powers off" || fail "resize refused: exit $rc, $(cat "$stub/systemctl")"

# A failure is not idle: systemd starts it again (Restart=on-failure), nothing is resized.
world "$image"
echo 3 > "$stub/exit"
looper run
[ "$rc" = 3 ] && ok "the container's failure is the run's" || fail "a failure: exit $rc"
looper post
! resized && ok "a failure resizes nothing" || fail "a failure resized the group"

# A spot preemption: the unit's stop during the run; the container's exit 0 is not idle.
world "$image"
: > "$stub/preempt"
looper run
grep -qxF "docker stop -t 25 looper-vm" "$stub/docker" && ok "a stop gives the container 25 s after its SIGTERM" || fail "the stop: $(cat "$stub/docker")"
looper post
! resized && [ ! -s "$stub/systemctl" ] && ok "a preemption's exit 0 is not idle: the group stays at 1, which recreates the VM" || fail "a preemption resized the group: $(cat "$stub/calls")"

# The pull is retried, bounded.
world "$image"
echo 2 > "$stub/pull-fails"
looper run
[ "$rc" = 0 ] && [ "$(grep -c '^docker pull ' "$stub/docker")" = 3 ] && grep -q '^docker run ' "$stub/docker" && ok "two failed pulls, the third runs" || fail "retried pull: exit $rc, $(cat "$stub/docker")"
world "$image"
echo 99 > "$stub/pull-fails"
looper run
[ "$rc" = 1 ] && [ "$(grep -c '^docker pull ' "$stub/docker")" = 5 ] && ! grep -q '^docker run ' "$stub/docker" && ok "five failed pulls: the run fails, no container" || fail "failed pulls: exit $rc, $(cat "$stub/docker")"

# An unusable cache is removed and made again, never waited on.
world "$image"
mkdir -p "$root/var/lib" && echo junk > "$root/var/lib/looper-cache"
looper run
[ "$rc" = 0 ] && [ -d "$root/var/lib/looper-cache" ] && grep -q '^docker run ' "$stub/docker" && ok "a cache that is no directory is made again, and the container runs" || fail "unusable cache: exit $rc"
world "$image"
mkdir -p "$root/var/lib/looper-cache/cargo" && echo kept > "$root/var/lib/looper-cache/cargo/x"
looper run
[ "$(cat "$root/var/lib/looper-cache/cargo/x" 2>/dev/null)" = kept ] && ok "a usable cache is kept" || fail "a usable cache was not kept"

# Through the ghcr.io cache (#134): an image of Artifact Registry is pulled as the VM's account, through COS's
# docker-credential-gcr for its host alone, in a Docker config of the boot's own (/run); the container is told the
# cache (LOOPER_GHCR_MIRROR) for its builds' images. A ghcr.io image is pulled with no such config; a looper-ghcr-mirror
# that is no Artifact Registry repository is left out, said.
mirror=us-central1-docker.pkg.dev/tacplus-ci/ghcr
world "$mirror/tacplus-dev/looper@sha256:$(printf '%064d' 1)"
printf %s "$mirror" > "$stub/attributes/looper-ghcr-mirror"
looper run
[ "$rc" = 0 ] && grep -qxF "docker pull $mirror/tacplus-dev/looper@sha256:$(printf '%064d' 1)" "$stub/docker" &&
  [ "$(cat "$stub/docker-config" 2>/dev/null)" = "$root/run/looper-vm/docker" ] &&
  [ "$(jq -c . "$root/run/looper-vm/docker/config.json" 2>/dev/null)" = '{"credHelpers":{"us-central1-docker.pkg.dev":"gcr"}}' ] &&
  ok "an Artifact Registry image is pulled through docker-credential-gcr for its host alone" || fail "the cache's pull: exit $rc, docker: $(cat "$stub/docker"), config: $(cat "$stub/docker-config" "$root/run/looper-vm/docker/config.json" 2>&1)"
grep -qxF "docker run --rm --name looper-vm --network host --log-driver=gcplogs --log-opt gcp-log-cmd=false -v /var/run/docker.sock:/var/run/docker.sock -v $root/var/lib/looper-cache:/var/lib/looper-cache -e LOOPER_CACHE=/var/lib/looper-cache -e LOOPER_CACHE_HOST=$root/var/lib/looper-cache -e LOOPER_VM_REPO=tacplus -e LOOPER_GHCR_MIRROR=$mirror $mirror/tacplus-dev/looper@sha256:$(printf '%064d' 1) looper-vm --repo tacplus" "$stub/docker" &&
  ok "the container is told the cache, LOOPER_GHCR_MIRROR" || fail "the mirror's container: $(cat "$stub/docker")"
world "$image"
printf %s "$mirror" > "$stub/attributes/looper-ghcr-mirror"
looper run
[ "$rc" = 0 ] && [ ! -e "$stub/docker-config" ] && grep -qxF "docker pull $image" "$stub/docker" &&
  ok "a ghcr.io image is pulled with no credential helper" || fail "a ghcr.io pull: $(cat "$stub/docker" "$stub/docker-config" 2>&1)"
world "$image"
printf %s 'ghcr.io/x; rm -rf /' > "$stub/attributes/looper-ghcr-mirror"
looper run
[ "$rc" = 0 ] && ! grep -q LOOPER_GHCR_MIRROR "$stub/docker" && grep -qF 'looper-ghcr-mirror [ghcr.io/x; rm -rf /] is no Artifact Registry repository: left out' "$work/out" &&
  ok "a looper-ghcr-mirror that is no Artifact Registry repository is left out, said" || fail "a bad mirror: $(cat "$stub/docker")"

# The crates.io proxy (#136): the container is told Cargo's registry URL for it (LOOPER_CRATES_MIRROR), the project's
# metadata looper-crates-mirror if it is a sparse registry on run.app; anything else there is left out, said.
crates='sparse+https://crates-333.us-central1.run.app/index/'
world "$image"
mkdir -p "$stub/project-attributes" && printf %s "$crates" > "$stub/project-attributes/looper-crates-mirror"
looper run
[ "$rc" = 0 ] && grep -qxF "docker run --rm --name looper-vm --network host --log-driver=gcplogs --log-opt gcp-log-cmd=false -v /var/run/docker.sock:/var/run/docker.sock -v $root/var/lib/looper-cache:/var/lib/looper-cache -e LOOPER_CACHE=/var/lib/looper-cache -e LOOPER_CACHE_HOST=$root/var/lib/looper-cache -e LOOPER_VM_REPO=tacplus -e LOOPER_CRATES_MIRROR=$crates $image looper-vm --repo tacplus" "$stub/docker" &&
  ok "the container is told the crates.io proxy, LOOPER_CRATES_MIRROR" || fail "the crates proxy's container: exit $rc, $(cat "$stub/docker")"
for bad in 'https://crates-333.us-central1.run.app/index/' 'sparse+http://crates-333.us-central1.run.app/index/' 'sparse+https://crates.example.com/index/' 'sparse+https://x.run.app/index/ -e X=1'; do
  world "$image"
  mkdir -p "$stub/project-attributes" && printf %s "$bad" > "$stub/project-attributes/looper-crates-mirror"
  looper run
  [ "$rc" = 0 ] && ! grep -q LOOPER_CRATES_MIRROR "$stub/docker" && grep -qF "looper-crates-mirror [$bad] is no Cloud Run sparse registry: left out" "$work/out" &&
    ok "a looper-crates-mirror [$bad] is left out, said" || fail "a bad crates mirror [$bad]: $(cat "$stub/docker")"
done

# The Go and Maven caches (#134): the container is told the project's metadata looper-go-proxy (LOOPER_GOPROXY) and
# looper-maven-mirror (LOOPER_MAVEN_MIRROR), each an Artifact Registry repository's URL of its format, and the account
# whose tokens read them, looper-package-reader (LOOPER_PACKAGE_READER), never the VM's; anything else there is left
# out, said.
goproxy=https://us-central1-go.pkg.dev/tacplus-ci/go maven=https://us-central1-maven.pkg.dev/tacplus-ci/maven
reader=package-reader@tacplus-ci.iam.gserviceaccount.com
world "$image"
mkdir -p "$stub/project-attributes"
printf %s "$goproxy" > "$stub/project-attributes/looper-go-proxy"
printf %s "$maven" > "$stub/project-attributes/looper-maven-mirror"
printf %s "$reader" > "$stub/project-attributes/looper-package-reader"
looper run
[ "$rc" = 0 ] && grep -qxF "docker run --rm --name looper-vm --network host --log-driver=gcplogs --log-opt gcp-log-cmd=false -v /var/run/docker.sock:/var/run/docker.sock -v $root/var/lib/looper-cache:/var/lib/looper-cache -e LOOPER_CACHE=/var/lib/looper-cache -e LOOPER_CACHE_HOST=$root/var/lib/looper-cache -e LOOPER_VM_REPO=tacplus -e LOOPER_GOPROXY=$goproxy -e LOOPER_MAVEN_MIRROR=$maven -e LOOPER_PACKAGE_READER=$reader $image looper-vm --repo tacplus" "$stub/docker" &&
  ok "the container is told the Go and Maven caches and their reader" || fail "the package caches' container: exit $rc, $(cat "$stub/docker")"
for bad in 'looper-go-proxy https://us-central1-maven.pkg.dev/tacplus-ci/go' 'looper-go-proxy https://proxy.golang.org' 'looper-maven-mirror https://us-central1-go.pkg.dev/tacplus-ci/maven' 'looper-maven-mirror https://repo1.maven.org/maven2 -e X=1' 'looper-package-reader looper-vm-tacplus@tacplus-ci.iam.gserviceaccount.com' 'looper-package-reader x@example.com'; do
  world "$image"
  mkdir -p "$stub/project-attributes" && printf %s "${bad#* }" > "$stub/project-attributes/${bad%% *}"
  looper run
  [ "$rc" = 0 ] && ! grep -qE 'LOOPER_(GOPROXY|MAVEN_MIRROR|PACKAGE_READER)' "$stub/docker" && grep -qF "${bad%% *} [${bad#* }] is no " "$work/out" &&
    ok "a ${bad%% *} [${bad#* }] is left out, said" || fail "a bad ${bad%% *} [${bad#* }]: $(cat "$stub/docker")"
done

# The project's retention timer (#170). The disk, process table and containers are all this world's.
cache=$root/var/lib/looper-cache builds=$cache/builds gocache=$cache/deps/go/build
host_builds=/var/lib/looper-cache/builds
retain_world() {
  project_world
  mkdir -p "$builds"
  echo "$cache" > "$stub/mounted"
}
# land NAME: an old mktemp directory and its contents (including the directory's own mtime).
land() {
  mkdir -p "$builds/$1/src"
  echo build > "$builds/$1/src/file"
  find "$builds/$1" -exec touch -h -d '3 days ago' {} +
}
# Keep this pass's log for its assertions, alongside the full test output.
retain_run() {
  local start
  start=$(wc -l < "$work/out")
  looper retain
  tail -n "+$((start + 1))" "$work/out" > "$work/retain-log"
}
out=$work/retain-log
retain_world
land repo-abc123
echo check > "$stub/attributes/looper-role"
retain_run
[ "$rc" = 0 ] && [ -f "$builds/repo-abc123/src/file" ] && [ ! -e "$root/run" ] && [ ! -s "$stub/mount" ] &&
  grep -q 'not the project machine' "$out" && ok "retain skips other machines" || fail "retain on a check machine"

retain_world
land repo-abc123
rm "$stub/mounted"
retain_run
[ "$rc" = 0 ] && [ -f "$builds/repo-abc123/src/file" ] && [ ! -e "$root/run" ] &&
  grep -q 'cache is not mounted' "$out" && ok "retain skips an unmounted cache" || fail "retain without the disk"

retain_world
land repo-abc123
dd if=/dev/zero of="$builds/repo-abc123/src/file" bs=1M count=2 status=none
touch -d '3 days ago' "$builds/repo-abc123/src/file"
kb=$(du -sxk "$builds/repo-abc123" | cut -f1)
printf '%s\n' 40894464 42991616 > "$stub/df-avail-kb"
retain_run
[ "$rc" = 0 ] && [ ! -e "$builds/repo-abc123" ] &&
  grep -qF "retain: builds/repo-abc123 removed: $((kb / 1024)) MB" "$out" && grep -qF "builds reclaimed $((kb / 1024)) MB" "$out" &&
  grep -qF 'before: 39 GB free' "$out" && grep -qF 'after: 41 GB free' "$out" &&
  ok "retain removes an unused old land directory and logs its size and disk space" || fail "old land directory: $(cat "$out")"

retain_world
land repo-abc123
touch -d '1 hour ago' "$builds/repo-abc123/src/file"
retain_run
[ -f "$builds/repo-abc123/src/file" ] && grep -q 'kept: recently modified' "$out" &&
  ok "a recent write under an old directory keeps the build" || fail "recent land file"
LOOPER_RETAIN_BUILD_MIN=30 retain_run
[ ! -e "$builds/repo-abc123" ] && ok "retain uses the configured build age" || fail "configured build age"

retain_world
mkdir -p "$root/proc/42/fd"
for ref in cwd root exe fd maps mountinfo; do land "$ref-abc123"; done
ln -s "$host_builds/cwd-abc123" "$root/proc/42/cwd"
ln -s "$host_builds/root-abc123" "$root/proc/42/root"
ln -s "$host_builds/exe-abc123/src/bin" "$root/proc/42/exe"
ln -s "$host_builds/fd-abc123/src/open file" "$root/proc/42/fd/7"
echo "4000-5000 r-xp 00000000 08:01 123 $host_builds/maps-abc123/src/mapped file" > "$root/proc/42/maps"
echo "27 21 0:42 / $host_builds/mountinfo-abc123/merged rw - overlay overlay rw" > "$root/proc/42/mountinfo"
land prefix-abc123
ln -s "$host_builds/prefix-abc1234" "$root/proc/42/fd/8"
retain_run
for ref in cwd root exe fd maps mountinfo; do
  [ -f "$builds/$ref-abc123/src/file" ] && grep -qF "builds/$ref-abc123 kept: in use" "$out" &&
    ok "a process's $ref keeps the build" || fail "retain missed $ref"
done
[ ! -e "$builds/prefix-abc123" ] && ok "a process using a sibling with a longer name leaves the build eligible" || fail "process path boundary"

retain_world
mkdir -p "$root/proc/43"
land disk-abc123
ln -s "/mnt/disks/looper-data/cache/builds/disk-abc123/src" "$root/proc/43/cwd"
land diskwork-abc123
echo c1 > "$stub/ps"
echo "/mnt/disks/looper-data/cache/builds/diskwork-abc123/src" > "$stub/inspect"
retain_run
[ -f "$builds/disk-abc123/src/file" ] && grep -qF "builds/disk-abc123 kept: in use by a process" "$out" &&
  [ -f "$builds/diskwork-abc123/src/file" ] && grep -qF "builds/diskwork-abc123 kept: in use by a container" "$out" &&
  ok "a process or container using the build by the data disk's own path keeps it" || fail "retain missed the data disk's path: $(cat "$out")"

retain_world
land work-abc123
land mount-abc123
printf '%s\n' c1 c2 > "$stub/ps"
printf '%s\n' "$host_builds/work-abc123/src /elsewhere" "/work $host_builds/mount-abc123/src" > "$stub/inspect"
retain_run
for ref in work mount; do
  [ -f "$builds/$ref-abc123/src/file" ] && grep -qF "builds/$ref-abc123 kept: in use by a container" "$out" &&
    ok "a running container's $ref directory keeps the build" || fail "retain missed container $ref"
done
grep -qxF "docker inspect --format {{.Config.WorkingDir}}{{range .Mounts}} {{.Source}}{{end}} c1 c2" "$stub/docker" &&
  ok "retain inspects the working directories and mount sources of all running containers" || fail "retain docker inspect arguments"

for unavailable in 'docker ps' 'docker inspect' proc; do
  retain_world
  land repo-abc123
  land other-def456
  case $unavailable in
    'docker ps') touch "$stub/docker-ps-fails"; reason='docker ps failed' ;;
    'docker inspect') echo c1 > "$stub/ps"; reason='docker inspect failed' ;;
    proc) rmdir "$root/proc"; reason='cannot list processes' ;;
  esac
  retain_run
  [ "$rc" = 0 ] && [ -f "$builds/repo-abc123/src/file" ] && [ -f "$builds/other-def456/src/file" ] &&
    [ "$(grep -cF "$reason: builds kept" "$out")" = 1 ] &&
    ok "retain keeps all builds when $unavailable is unavailable and says so once" || fail "retain without $unavailable"
done

retain_world
land other
mkdir -p "$root/elsewhere"
touch -d '3 days ago' "$root/elsewhere"
ln -s "$root/elsewhere" "$builds/link-abc123"
retain_run
[ -f "$builds/other/src/file" ] && ok "retain keeps directories outside the land name pattern" || fail "retain removed a non-land name"
[ -L "$builds/link-abc123" ] && [ -d "$root/elsewhere" ] && ok "retain keeps symlinks and their targets" || fail "retain followed a symlink"

retain_world
land repo-abc123
mkdir -p "$root/run/looper-vm"
exec 8> "$root/run/looper-vm/retain.lock"
flock -n 8 && retain_run 8>&-
[ "$rc" = 0 ] && [ -f "$builds/repo-abc123/src/file" ] && grep -qF 'cannot take retain.lock' "$out" &&
  ok "a held lock skips the whole retention pass" || fail "retain lock"
exec 8>&-

# A file just older than each cutoff, and old files outside the cache's two-hex-digit directories.
go_world() {
  retain_world
  mkdir -p "$gocache/0a" "$gocache/ff" "$gocache/fuzz" "$cache/deps/go/mod"
  local n
  for n in 1 2 3 4; do touch -d "$n days ago 2 hours ago" "$gocache/0a/day$n"; done
  touch "$gocache/ff/today"
  touch -d '10 days ago' "$gocache/trim.txt" "$gocache/README" "$gocache/testexpand.txt" "$gocache/fuzz/entry" "$cache/deps/go/mod/module"
  ln -s "$cache/deps/go/mod" "$gocache/ab"
  touch -d '10 days ago' "$gocache/ee"
}
go_world
retain_run
[ "$rc" = 0 ] && [ -f "$gocache/0a/day4" ] && ! grep -q 'Go entries' "$out" &&
  ok "enough free space leaves even old Go entries alone" || fail "Go trim with space"

go_world
printf '%s\n' 10485760 10485760 41943040 > "$stub/df-avail-kb"
retain_run
[ "$rc" = 0 ] && [ ! -e "$gocache/0a/day4" ] && [ -f "$gocache/0a/day3" ] && [ -f "$gocache/0a/day2" ] &&
  grep -q 'older than 4 days: 30720 MB freed, 40 GB free' "$out" && [ "$(grep -c 'Go entries' "$out")" = 1 ] &&
  ok "Go trimming stops after four-day entries bring free space to the threshold" || fail "Go trim stop: $(cat "$out")"

go_world
echo 10485760 > "$stub/df-avail-kb"
retain_run
[ "$rc" = 0 ] && [ ! -e "$gocache/0a/day4" ] && [ ! -e "$gocache/0a/day3" ] && [ ! -e "$gocache/0a/day2" ] &&
  [ -f "$gocache/0a/day1" ] && [ -f "$gocache/ff/today" ] && grep -qF 'still under 40 GB free: 10 GB available' "$out" &&
  [ "$(sed -n 's/.*Go entries older than \([0-9]*\) days:.*/\1/p' "$out" | paste -sd ' ')" = '4 3 2' ] &&
  ok "continued disk pressure trims four-, three- and two-day entries in order" || fail "Go trim steps: $(cat "$out")"
[ -f "$cache/deps/go/mod/module" ] && [ -L "$gocache/ab" ] && ok "Go module downloads survive the trim" || fail "Go module downloads"
[ -f "$gocache/trim.txt" ] && [ -f "$gocache/README" ] && [ -f "$gocache/testexpand.txt" ] && [ -f "$gocache/fuzz/entry" ] && [ -f "$gocache/ee" ] &&
  ok "Go trimming leaves top-level files and the fuzz cache alone" || fail "Go cache layout"

go_world
echo 10485760 > "$stub/df-avail-kb"
LOOPER_RETAIN_FREE_GB=9 retain_run
[ -f "$gocache/0a/day4" ] && ok "retain uses the configured free-space threshold" || fail "configured threshold"
LOOPER_RETAIN_GO_DAYS='03' retain_run
[ ! -e "$gocache/0a/day3" ] && [ -f "$gocache/0a/day2" ] && ok "retain uses the configured Go age" || fail "configured Go age"

go_world
echo 10485760 > "$stub/df-avail-kb"
mv "$gocache" "$cache/deps/go/mod/redirected"
ln -s mod/redirected "$gocache"
retain_run
[ -f "$gocache/0a/day4" ] && ok "a redirected Go cache leaves files outside the build cache alone" || fail "redirected Go cache"

retain_world
land repo-abc123
looper retain extra
[ "$rc" = 2 ] && [ -d "$builds/repo-abc123" ] && ok "retain rejects extra arguments before cleanup" || fail "retain arguments"

for days in 0 x '4 x'; do
  go_world
  echo 10485760 > "$stub/df-avail-kb"
  LOOPER_RETAIN_GO_DAYS="$days" retain_run
  [ "$rc" = 0 ] && [ -f "$gocache/0a/day4" ] && grep -qF "invalid LOOPER_RETAIN_GO_DAYS [$days]: Go trim skipped" "$out" &&
    ok "an invalid Go age list [$days] skips the trim" || fail "invalid Go age [$days]"
done

init=${script%/*}/looper-vm-cloud-init.yaml
grep -qF 'path: /etc/systemd/system/looper-retain.service' "$init" && grep -qF 'Type=oneshot' "$init" &&
  grep -qF 'ExecStart=/bin/bash /etc/looper-vm/looper-vm.sh retain' "$init" && grep -qF 'Nice=10' "$init" && grep -qF 'IOSchedulingClass=idle' "$init" &&
  grep -qF 'path: /etc/systemd/system/looper-retain.timer' "$init" && grep -qF 'OnBootSec=15min' "$init" &&
  grep -qF 'OnUnitActiveSec=1h' "$init" && grep -qF 'systemctl start --no-block looper-retain.timer' "$init" &&
  ok "cloud-init starts the hourly retention timer and writes its oneshot service" || fail "cloud-init retain units"

[ "$failed" = 0 ] || { echo "--- output"; cat "$work/out"; }
exit "$failed"

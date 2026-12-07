#!/usr/bin/env bash
# Copyright (c) 2026 Jody Scott
# SPDX-License-Identifier: Apache-2.0
#
# Tests ci/security.sh, the security job (#10), on a repository of its own (ci/security.sh, the CI file, an
# exceptions file) with gitleaks itself and stubs for osv-scanner, govulncheck and trivy (tests/stub): a clean tree
# passes, with its report; a secret planted in the tree fails, and so does one only in its history, and a shallow
# clone (its history unscanned); an expired exception fails, and one with a key looper-scan does not read; a HIGH
# or CRITICAL finding with a fixed version in what ships fails (osv-scanner on the tree), unless an unexpired
# exception names it or an alias, and, with a where (a path or a path glob, #103), that place: one scoped to another
# binary does not accept it, and an empty where fails; one in CI tooling (trivy on the CI image, by its digest;
# govulncheck on a pinned binary, symbols present) passes, listed as tooling (#101), and an expired exception for it
# still fails; one without a fix, a MEDIUM one, or a govulncheck module-level one does not fail; a pinned binary
# missing fails, and so does a tool that cannot run. Needs bash, git, jq, gitleaks and yq (bin/: ci/tools.sh).
#
#   tests/security_test.sh
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
export PATH=$here/bin:$PATH
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0
fail() { echo "FAIL $*"; failed=1; }
ok() { echo "ok   $*"; }
for t in gitleaks yq jq git; do command -v "$t" >/dev/null || { echo "FAIL no $t (ci/tools.sh)"; exit 1; }; done

# The base repository: what ci/security.sh reads, committed, and a bin/ of the pinned binaries' names (empty files:
# the govulncheck stub reads none), the stubs and the real gitleaks and yq.
base=$work/base
mkdir -p "$base/ci" "$base/modules/settings" "$base/bin/tflint.d/x" "$base/bin/providers/x"
cp "$here/ci/security.sh" "$here/ci/gitlab-project.gitlab-ci.yml" "$base/ci/"
cp "$here/modules/settings/main.tf" "$base/modules/settings/"
printf '/bin/\n/security/\n' > "$base/.gitignore"
echo "a clean tree" > "$base/README.md"
printf 'exceptions:\n' > "$base/security-exceptions.yaml"
for b in tofu tflint tflint.d/x/tflint-ruleset-google providers/x/terraform-provider-gitlab_v1 \
         providers/x/terraform-provider-google_v8 providers/x/terraform-provider-kubernetes_v3 providers/x/terraform-provider-anthropic_v1; do
  : > "$base/bin/$b"
done
for s in osv-scanner govulncheck trivy; do cp "$here/tests/stub/$s" "$base/bin/$s"; done
ln -s "$(command -v gitleaks)" "$base/bin/gitleaks"
ln -s "$(command -v yq)" "$base/bin/yq"
git -C "$base" init -q
git -C "$base" -c user.name=t -c user.email=t@t add -A
git -C "$base" -c user.name=t -c user.email=t@t commit -qm base

# repo: a fresh copy of the base repository, its path on stdout.
repo() { local r; r=$(mktemp -d "$work/r.XXXX") && cp -a "$base/." "$r/" && echo "$r"; }
commit() { git -C "$1" -c user.name=t -c user.email=t@t add -A && git -C "$1" -c user.name=t -c user.email=t@t commit -qm "$2"; }
# scan REPO [VAR=VALUE...]: ci/security.sh in REPO with those variables (a STUB_TRIVY_JSON is the CI image's, unless
# STUB_TRIVY_IMAGE names another); its exit code, its output in REPO/log.
image=$(yq -r .default.image "$here/ci/gitlab-project.gitlab-ci.yml")
upstream=${image/us-central1-docker.pkg.dev\/tacplus-dev\/ghcr\/tacplus-dev\/tacplus\/build/ghcr.io\/tacplus-dev\/tacplus\/build}
crates=$(sed -n '/^output "crates_cache"/,/^}/s/^ *image *= *"\(.*\)"$/\1/p' "$here/modules/settings/main.tf")
scan() {
  local r=$1; shift
  env STUB_TRIVY_IMAGE="$upstream" "$@" "$r/ci/security.sh" > "$r/log" 2>&1
}
verdict() { jq -r .verdict "$1/security/report.json" 2>/dev/null; }
exceptions() { # REPO ID EXPIRES [EXTRA-LINE]: security-exceptions.yaml with that one entry, committed
  printf 'exceptions:\n  - id: %s\n    reason: "a test"\n    decided_by: "tests/security_test.sh"\n    expires: %s\n' "$2" "$3" \
    > "$1/security-exceptions.yaml"
  [ -z "${4:-}" ] || echo "$4" >> "$1/security-exceptions.yaml"
  commit "$1" exceptions
}
# A token gitleaks knows (a GitHub personal access token), made here so that this file holds none.
token() { printf 'ghp_%s' "$(LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 36)"; }
trivy_json() { # FILE SEVERITY FIXED
  jq -n --arg s "$2" --arg f "$3" '{Results: [{Target: "debian 13.7", Vulnerabilities: [
    {VulnerabilityID: "CVE-2026-0001", PkgName: "libfoo", InstalledVersion: "1.0", FixedVersion: $f, Severity: $s, Title: "a test"}]}]}' > "$1"
}

r=$(repo)
if scan "$r" STUB_LOG="$r/stub.log"; then
  [ "$(verdict "$r")" = pass ] && ok "a clean tree passes, its report security/report.json" || fail "a clean tree: verdict $(verdict "$r")"
else
  fail "a clean tree fails: $(tail -5 "$r/log")"
fi
[ "$(jq -r .commit "$r/security/report.json" 2>/dev/null)" = "$(git -C "$r" rev-parse HEAD)" ] || fail "the report does not name the commit"
grep -qx "trivy $upstream" "$r/stub.log" 2>/dev/null && ok "trivy scans the CI image, by its digest" || fail "trivy scanned: $(cat "$r/stub.log" 2>/dev/null)"
[[ $crates =~ @sha256:[0-9a-f]{64}$ ]] && grep -qx "trivy $crates" "$r/stub.log" 2>/dev/null &&
  ok "trivy scans the crates.io proxy's image (modules/settings crates_cache), by its digest" || fail "trivy scanned: $(cat "$r/stub.log" 2>/dev/null), not [$crates]"
r=$(repo)
unknown="us-central1-docker.pkg.dev/tacplus-dev/ghcr/other/build@sha256:$(printf '%064d' 0)"
sed -i "s|$image|$unknown|" "$r/ci/gitlab-project.gitlab-ci.yml" && commit "$r" unknown
scan "$r" STUB_LOG="$r/stub.log" && grep -qx "trivy $unknown" "$r/stub.log" &&
  ok "an unknown cached image is scanned unchanged" || fail "unknown image: $(tail -5 "$r/log")"
for b in tofu tflint tflint-ruleset-google yq gitleaks osv-scanner trivy govulncheck terraform-provider-gitlab_v1 \
         terraform-provider-google_v8 terraform-provider-kubernetes_v3 terraform-provider-anthropic_v1; do
  grep -q "/$b\$" "$r/log" || fail "govulncheck did not scan $b"
done
ok "govulncheck scans every pinned binary"

r=$(repo)
echo "token = \"$(token)\"" > "$r/config.txt" && commit "$r" "a secret"
if scan "$r"; then fail "a planted secret passes"
elif jq -e '[.findings[] | select(.tool == "gitleaks" and .scope == "shipped" and .blocking and .id == "config.txt:github-pat:1")] | length > 0' "$r/security/report.json" >/dev/null 2>&1; then
  ok "a secret planted in the tree fails the job"
else fail "a planted secret: $(tail -5 "$r/log")"; fi
grep -q 'ghp_' "$r/security/report.json" "$r"/security/raw/*.json && fail "the report holds the secret (not redacted)" || ok "the report redacts it"

r=$(repo)
echo "token = \"$(token)\"" > "$r/config.txt" && commit "$r" "a secret"
rm "$r/config.txt" && commit "$r" "the secret removed"
if scan "$r"; then fail "a secret in the history passes"
elif jq -e '[.findings[] | select(.tool == "gitleaks" and .scope == "shipped" and .blocking)] | length == 1' "$r/security/report.json" >/dev/null 2>&1; then
  ok "a secret only in the history fails the job"
else fail "a secret in the history: $(tail -5 "$r/log")"; fi

r=$(repo)
echo more >> "$r/README.md" && commit "$r" second
git clone -q --depth 1 "file://$r" "$work/shallow"
cp -a "$r/bin" "$work/shallow/"
if scan "$work/shallow"; then fail "a shallow clone passes"
else grep -q 'shallow' "$work/shallow/log" && ok "a shallow clone fails: its history is not scanned" || fail "a shallow clone: $(tail -3 "$work/shallow/log")"; fi

r=$(repo)
exceptions "$r" CVE-2026-0001 2000-01-01
if scan "$r"; then fail "an expired exception passes"
else grep -q 'exception CVE-2026-0001 expired on 2000-01-01' "$r/log" && ok "an expired exception fails the job" || fail "an expired exception: $(tail -3 "$r/log")"; fi

r=$(repo)
exceptions "$r" CVE-2026-0001 2999-12-31 '    severity: high'
if scan "$r"; then fail "an exception with an unknown key passes"
else grep -q 'unknown key "severity"' "$r/log" && ok "an exception with a key looper-scan does not read fails" || fail "an unknown key: $(tail -3 "$r/log")"; fi

trivy_json "$work/high-fixed.json" HIGH 1.1
trivy_json "$work/critical-nofix.json" CRITICAL ""
trivy_json "$work/medium-fixed.json" MEDIUM 1.1
# tooling REPO TOOL ID WHERE: the report has that finding as tooling, not blocking, and the output lists it under the
# CI tooling section, with its count.
tooling() {
  jq -e --arg t "$2" --arg id "$3" '.tooling == 1 and
    ([.findings[] | select(.tool == $t and .id == $id and .scope == "tooling" and (.blocking | not))] | length == 1)' \
    "$1/security/report.json" >/dev/null 2>&1 &&
    grep -qx 'CI tooling (reported, never failing):' "$1/log" && grep -q "^TOOLING HIGH $2 $3: $4" "$1/log" &&
    grep -q ': 0 failing the policy, 1 in CI tooling (reported, never failing), 0 accepted' "$1/log"
}
r=$(repo)
scan "$r" STUB_TRIVY_JSON="$work/high-fixed.json" && tooling "$r" trivy CVE-2026-0001 'the CI image: libfoo@1.0' &&
  ok "a HIGH finding with a fixed version in the CI image passes, reported as CI tooling (trivy)" || fail "trivy HIGH: $(tail -5 "$r/log")"
r=$(repo)
scan "$r" STUB_TRIVY_JSON="$work/high-fixed.json" STUB_TRIVY_IMAGE="$crates" && tooling "$r" trivy CVE-2026-0001 "the crates.io proxy's image: libfoo@1.0" &&
  ok "a HIGH finding with a fixed version in the crates.io proxy's image passes, reported as CI tooling (trivy)" || fail "trivy HIGH in the proxy: $(tail -5 "$r/log")"
r=$(repo)
sed -i '/^output "crates_cache"/,/^}/s/@sha256:[0-9a-f]*"/:1.31.10-alpine"/' "$r/modules/settings/main.tf" && commit "$r" unpinned
scan "$r" && fail "a crates.io proxy's image not by digest passes" ||
  { grep -q "PROBLEM trivy: the crates.io proxy's image is not pinned by digest" "$r/log" && ok "a crates.io proxy's image not by digest fails" || fail "an unpinned proxy image: $(tail -3 "$r/log")"; }
r=$(repo)
exceptions "$r" CVE-2026-0001 2999-12-31
scan "$r" STUB_TRIVY_JSON="$work/high-fixed.json" && [ "$(jq -r '.findings[0].excepted' "$r/security/report.json")" = CVE-2026-0001 ] &&
  ! grep -q '^TOOLING' "$r/log" && ok "an unexpired exception accepts a tooling finding" || fail "an exception did not accept it: $(tail -3 "$r/log")"
exceptions "$r" CVE-2026-0001 2000-01-01
scan "$r" STUB_TRIVY_JSON="$work/high-fixed.json" && fail "an expired exception for a tooling finding passes" ||
  { grep -q 'exception CVE-2026-0001 expired on 2000-01-01' "$r/log" && ok "an expired exception for a tooling finding still fails" || fail "expired, tooling: $(tail -3 "$r/log")"; }
r=$(repo)
scan "$r" STUB_TRIVY_JSON="$work/critical-nofix.json" && ok "a CRITICAL finding without a fix does not fail" || fail "CRITICAL, no fix: $(tail -3 "$r/log")"
scan "$r" STUB_TRIVY_JSON="$work/medium-fixed.json" && ok "a MEDIUM finding with a fix does not fail" || fail "MEDIUM: $(tail -3 "$r/log")"

cat > "$work/gv.json" <<'EOF'
{"osv": {"id": "GO-2026-0002", "aliases": ["CVE-2026-0002"], "summary": "a test"}}
{"finding": {"osv": "GO-2026-0002", "fixed_version": "v0.2.0", "trace": [{"module": "golang.org/x/net", "version": "v0.1.0", "package": "golang.org/x/net/http2", "function": "Serve"}]}}
EOF
grep -v '"function"' "$work/gv.json" > "$work/gv-module.json"
echo '{"finding": {"osv": "GO-2026-0002", "fixed_version": "v0.2.0", "trace": [{"module": "golang.org/x/net", "version": "v0.1.0"}]}}' >> "$work/gv-module.json"
for b in tofu tflint-ruleset-google terraform-provider-google_v8 terraform-provider-anthropic_v1; do
  r=$(repo)
  scan "$r" STUB_GOVULNCHECK_JSON="$work/gv.json" STUB_GOVULNCHECK_FOR=$b && tooling "$r" govulncheck GO-2026-0002 "bin/.*$b (golang.org/x/net@v0.1.0" ||
    fail "govulncheck, bin/…/$b: $(tail -5 "$r/log")"
done
ok "a pinned binary's vulnerable symbol with a fix passes, reported as CI tooling (govulncheck: tofu, the ruleset, two providers)"
exceptions "$r" CVE-2026-0002 2999-12-31
scan "$r" STUB_GOVULNCHECK_JSON="$work/gv.json" STUB_GOVULNCHECK_FOR=terraform-provider-anthropic_v1 &&
  [ "$(jq -r '.findings[0].excepted' "$r/security/report.json")" = CVE-2026-0002 ] && ok "an exception naming its alias accepts it" ||
  fail "an alias's exception: $(tail -3 "$r/log")"
# A where scopes an exception to the binaries it names (looper#182, #103), as a path or a path glob: a tooling finding
# it does not accept is reported, unexcepted, and a shipped one fails.
excepted() { jq -r --arg id "$2" '[.findings[] | select(.id == $id)][0].excepted' "$1/security/report.json"; }
r=$(repo)
exceptions "$r" GO-2026-0002 2999-12-31 '    where: bin/tofu'
scan "$r" STUB_GOVULNCHECK_JSON="$work/gv.json" STUB_GOVULNCHECK_FOR=tofu && [ "$(excepted "$r" GO-2026-0002)" = GO-2026-0002 ] &&
  ok "an exception whose where is the binary accepts it" || fail "a where on the binary: $(tail -3 "$r/log")"
exceptions "$r" GO-2026-0002 2999-12-31 '    where: bin/tflint'
scan "$r" STUB_GOVULNCHECK_JSON="$work/gv.json" STUB_GOVULNCHECK_FOR=tofu && [ "$(excepted "$r" GO-2026-0002)" = null ] &&
  grep -q '^TOOLING HIGH govulncheck GO-2026-0002: bin/tofu' "$r/log" &&
  ok "an exception scoped to another binary does not accept it" || fail "a where elsewhere: $(tail -3 "$r/log")"
exceptions "$r" GO-2026-0002 2999-12-31 '    where: bin/tflint.d/**/tflint-ruleset-google'
scan "$r" STUB_GOVULNCHECK_JSON="$work/gv.json" STUB_GOVULNCHECK_FOR=tflint-ruleset-google && [ "$(excepted "$r" GO-2026-0002)" = GO-2026-0002 ] &&
  ok "a where's ** spans the path segments between" || fail "a where glob: $(tail -3 "$r/log")"
exceptions "$r" GO-2026-0002 2999-12-31 '    where: bin/*'
scan "$r" STUB_GOVULNCHECK_JSON="$work/gv.json" STUB_GOVULNCHECK_FOR=terraform-provider-gitlab_v1 && [ "$(excepted "$r" GO-2026-0002)" = null ] &&
  ok "a where's * stays within its path segment" || fail "a where's *: $(tail -3 "$r/log")"
exceptions "$r" GO-2026-0002 2999-12-31 '    where: ""'
scan "$r" && fail "an exception with an empty where passes" ||
  { grep -q 'exception GO-2026-0002: its where is empty' "$r/log" && ok "an exception with an empty where fails" || fail "an empty where: $(tail -3 "$r/log")"; }
jq -n '{results: [{source: {path: "x/go.mod"}, packages: [{package: {name: "golang.org/x/net", version: "0.1.0"},
  vulnerabilities: [{id: "GO-2026-0003", summary: "a test", affected: [{ranges: [{events: [{introduced: "0"}, {fixed: "0.2.0"}]}]}]}],
  groups: [{ids: ["GO-2026-0003"], aliases: ["CVE-2026-0003"], max_severity: "7.5"}]}]}]}' > "$work/osv-where.json"
exceptions "$r" GO-2026-0003 2999-12-31 '    where: x/go.mod'
scan "$r" STUB_OSV_JSON="$work/osv-where.json" STUB_OSV_RC=1 && ok "a where matches a dependency's file" || fail "a where on a dependency's file: $(tail -3 "$r/log")"
exceptions "$r" GO-2026-0003 2999-12-31 '    where: y/go.mod'
scan "$r" STUB_OSV_JSON="$work/osv-where.json" STUB_OSV_RC=1 && fail "an exception scoped to another file accepts a shipped finding" ||
  { grep -q 'FAIL HIGH osv-scanner GO-2026-0003: golang.org/x/net@0.1.0 (x/go.mod)' "$r/log" &&
    ok "an exception scoped to another file does not accept a shipped finding" || fail "a where elsewhere, shipped: $(tail -3 "$r/log")"; }

r=$(repo)
scan "$r" STUB_GOVULNCHECK_JSON="$work/gv-module.json" && ok "a module-level govulncheck finding (no symbol present) does not fail" ||
  fail "module level: $(tail -3 "$r/log")"

jq -n '{results: [{source: {path: "x/go.mod"}, packages: [{package: {name: "golang.org/x/net", version: "0.1.0"},
  vulnerabilities: [{id: "GO-2026-0003", summary: "a test", affected: [{ranges: [{events: [{introduced: "0"}, {fixed: "0.2.0"}]}]}]}],
  groups: [{ids: ["GO-2026-0003"], aliases: ["CVE-2026-0003"], max_severity: "7.5"}]}]}]}' > "$work/osv.json"
r=$(repo)
scan "$r" STUB_OSV_JSON="$work/osv.json" STUB_OSV_RC=1 && fail "an osv-scanner finding with a fix passes" ||
  { grep -q 'FAIL HIGH osv-scanner GO-2026-0003: golang.org/x/net@0.1.0 (x/go.mod)' "$r/log" &&
    jq -e '.tooling == 0 and .findings[0].scope == "shipped" and .findings[0].blocking' "$r/security/report.json" >/dev/null &&
    ok "a dependency's HIGH finding with a fix fails, shipped (osv-scanner)" || fail "osv: $(tail -3 "$r/log")"; }
scan "$r" STUB_OSV_JSON="$work/osv.json" STUB_OSV_RC=1 STUB_TRIVY_JSON="$work/high-fixed.json" && fail "a shipped finding beside a tooling one passes" ||
  { grep -q 'FAIL HIGH osv-scanner' "$r/log" && grep -q ': 1 failing the policy, 1 in CI tooling' "$r/log" &&
    ok "a shipped finding beside a tooling one still fails" || fail "shipped and tooling: $(tail -5 "$r/log")"; }
r=$(repo)
scan "$r" STUB_OSV_RC=128 && ok "a tree with no manifest osv-scanner reads passes" || fail "osv 128: $(tail -3 "$r/log")"

r=$(repo)
rm "$r/bin/tflint"
scan "$r" && fail "a missing pinned binary passes" ||
  { grep -q 'no bin/tflint to scan' "$r/log" && ok "a pinned binary missing fails" || fail "missing binary: $(tail -3 "$r/log")"; }
r=$(repo)
scan "$r" STUB_TRIVY_RC=1 && fail "trivy failing passes" ||
  { grep -q 'PROBLEM trivy image' "$r/log" && ok "a tool that cannot run fails" || fail "trivy failing: $(tail -3 "$r/log")"; }

# The scanners built here (ci/tools.sh, gobuild), as built: with the fixed klauspost/compress (GO-2026-6865) and brotli
# (GO-2026-6888), not their upstreams' (#24). bin/osv-scanner only after ci/tools.sh security.
fixed() { # BINARY MODULE VERSION: BINARY has no MODULE older than VERSION
  local v
  v=$(go version -m "$1" | awk -v m="$2" '$1 == "dep" && $2 == m { print $3 }')
  [ -z "$v" ] || [ "$(printf '%s\n%s\n' "${v#v}" "${3#v}" | sort -V | head -1)" = "${3#v}" ]
}
if ! command -v go >/dev/null; then fail "no go: the scanners' modules cannot be read"
else
  for b in gitleaks osv-scanner; do
    p=$here/bin/$b
    [ -f "$p" ] || { [ "$b" = osv-scanner ] && continue; fail "no bin/$b (ci/tools.sh)"; continue; }
    fixed "$p" github.com/klauspost/compress v1.20.2 && fixed "$p" github.com/andybalholm/brotli v1.2.7 &&
      ok "bin/$b is built with klauspost/compress >= v1.20.2 and brotli >= v1.2.7" ||
      fail "bin/$b: $(go version -m "$p" | grep -E 'klauspost/compress|andybalholm/brotli' | awk '{print $2 "@" $3}' | tr '\n' ' ')"
  done
  # OpenTofu (ci/tools.sh, srcbuild), as built: with the fixed go-jose (GHSA-mgcc-cww5-fp2q, no Go vulndb id yet), not
  # its release's v4.1.4 (#98).
  p=$here/bin/tofu
  if [ ! -f "$p" ]; then fail "no bin/tofu (ci/tools.sh)"
  else
    fixed "$p" github.com/go-jose/go-jose/v4 v4.1.6 && ok "bin/tofu is built with go-jose >= v4.1.6" ||
      fail "bin/tofu: $(go version -m "$p" | grep go-jose | awk '{print $2 "@" $3}' | tr '\n' ' ')"
  fi
fi

[ "$failed" = 0 ] && echo "security: all passed" || { echo "security: FAILED"; exit 1; }

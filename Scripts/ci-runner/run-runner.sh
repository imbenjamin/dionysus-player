#!/bin/zsh
# The Tart runner (TESTING.md, "The Tart runner"): while a job labelled
# `tart-xcode-27` is queued on the repo, clone a throwaway VM from
# `dionysus-ci-base`, register it as a just-in-time runner for that one job,
# run it, delete the VM. When idle, keeps the package cache in step with
# develop. Loops forever; launchd keeps it alive (install.sh).
# `run-runner.sh --check` checks the Mac.
#
# One VM at a time: 8 GB of the Mac's 16 GB. Nothing runs on the host itself;
# the job's code only ever sees the VM.
set -u
here=${0:A:h}   # here, not in a function: there $0 is the function's name
repo=${REPO:-imbenjamin/dionysus-player}
label=tart-xcode-27
base=${BASE:-dionysus-ci-base}
poll=${POLL_SECONDS:-30}
cache=/Volumes/CacheSSD/tart-ci-cache   # outside ~/.tart: ~/.tart/cache is Tart's own image cache
refresh_every=${REFRESH_SECONDS:-21600}
export TART_NO_AUTO_PRUNE=   # never let Tart prune its image cache to make room
export PATH=/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin

log() { print -r -- "$(date '+%F %T') $*"; }

# Softnet keeps the VM off the LAN (internet only), and no VM runs without it.
# It needs its binary setuid root: sudo chown root:wheel <softnet>, then
# sudo chmod u+s <softnet> (in that order: chown clears the bit).
softnet_ready() { local f=$(realpath "$(command -v softnet)" 2>/dev/null); [[ -n $f && -u $f && $(stat -f %Su "$f") == root ]]; }

check() {
  local ok=0
  [[ -d /Volumes/CacheSSD ]] || { log "FAIL CacheSSD isn't mounted"; ok=1; }
  # $cache itself (shared into every VM) is made by install.sh: zsh can't look inside CacheSSD from launchd.
  [[ $(readlink ~/.tart) == /Volumes/CacheSSD/* ]] || { log "FAIL ~/.tart doesn't point to CacheSSD"; ok=1; }
  tart list --format json | jq -e --arg b "$base" '.[] | select(.Name == $b)' >/dev/null || { log "FAIL no $base VM (Scripts/ci-runner/build-base.sh)"; ok=1; }
  gh api "repos/$repo/actions/runners" --jq .total_count >/dev/null 2>&1 || { log "FAIL gh can't list $repo's runners (needs admin)"; ok=1; }
  softnet_ready || { log "FAIL Softnet isn't setuid root, so a VM would share the LAN: no jobs until it is"; ok=1; }
  return $ok
}

# The id of one queued job that wants our label, if any.
queued_job() {
  local id
  for id in $(gh api "repos/$repo/actions/runs?status=queued&per_page=30" --jq '.workflow_runs[].id' 2>/dev/null) \
            $(gh api "repos/$repo/actions/runs?status=in_progress&per_page=30" --jq '.workflow_runs[].id' 2>/dev/null); do
    gh api "repos/$repo/actions/runs/$id/jobs?per_page=100" 2>/dev/null \
      | jq -r --arg l "$label" '.jobs[] | select(.status == "queued" and (.labels | index($l))) | .id' | head -1
  done | head -1
}

# Clones and boots VM $1 (Softnet on, the package cache shared at
# "/Volumes/My Shared Files/cache", read-only unless $2 is rw), sets $vm_pid.
# The caller deletes it with stop_vm, in an `always` block. Everything on
# CacheSSD is reached through tart: macOS denies a launchd-started zsh access
# to a removable volume, and only tart holds that permission.
start_vm() {
  local name=$1 mode=${2:-ro} s=$SECONDS
  softnet_ready || { log "Softnet lost its setuid bit (a brew upgrade?): no VMs until it's back"; sleep 300; return 1; }
  tart clone "$base" "$name" && tart set "$name" --cpu 8 --memory 8192 || return 1
  local share=cache:${cache}   # ${}: zsh reads `$cache:r` as a modifier
  [[ $mode == rw ]] || share+=:ro
  tart run --no-graphics --no-audio --no-clipboard --net-softnet --dir=$share "$name" & vm_pid=$!
  until tart exec "$name" true 2>/dev/null; do
    kill -0 $vm_pid 2>/dev/null || { log "$name: VM failed to start"; return 1; }
    (( SECONDS - s > 300 )) && { log "$name: VM not up after 300 s"; return 1; }
    sleep 2
  done
  # Re-assert the MTU (build-base.sh) in case the saved setting didn't apply.
  tart exec "$name" sudo /sbin/ifconfig en0 mtu 1340
  log "$name: up after $((SECONDS - s)) s"
}
stop_vm() { tart stop "$1" >/dev/null 2>&1; [[ -n ${vm_pid:-} ]] && wait $vm_pid 2>/dev/null; tart delete "$1" >/dev/null 2>&1; vm_pid=; }

run_one() {
  local name=tart-$(date +%Y%m%d-%H%M%S) jit runner_id
  jit=$(gh api -X POST "repos/$repo/actions/runners/generate-jitconfig" \
        -f name="$name" -F runner_group_id=1 -f "labels[]=$label" -f work_folder=_work) || { log "couldn't get a runner registration"; return 1; }
  runner_id=$(jq -r .runner.id <<<"$jit")
  log "$name: registered (runner $runner_id)"
  {
    start_vm "$name" || return 1
    tart exec "$name" /Users/admin/actions-runner/run.sh --jitconfig "$(jq -r .encoded_jit_config <<<"$jit")" & local exec_pid=$!
    # Watchdog: a runner whose job was cancelled before it started waits forever. Give it 10 min to go busy.
    local waited=0 busy=false
    while kill -0 $exec_pid 2>/dev/null; do
      sleep 30; (( waited += 30 ))
      [[ $busy == true ]] || busy=$(gh api "repos/$repo/actions/runners/$runner_id" --jq .busy 2>/dev/null || echo false)
      if [[ $busy != true ]] && (( waited >= 600 )); then log "$name: no job after 10 min, giving up"; kill $exec_pid; break; fi
    done
    wait $exec_pid 2>/dev/null; log "$name: runner exited ($?)"
  } always {
    stop_vm "$name"
    # A runner that never picked a job stays registered: remove it (404 once it has).
    gh api -X DELETE "repos/$repo/actions/runners/$runner_id" >/dev/null 2>&1
    log "$name: cleaned up"
  }
}

# Keeps the copy of the repo (repo.git) up to date, and the package cache
# (SourcePackages.tar and its .key) in step with develop: reads develop's key
# (Scripts/ci/spm-cache-key.sh) from a sparse clone in /tmp, then a fresh VM
# with the cache shared read-write fetches the repo copy, checks the stored
# key and, if it differs, resolves develop's head and writes the new archive
# and key itself. Only develop writes the cache, as only develop's
# nightly writes the Actions one, so a PR can't plant packages for later jobs;
# and no job reads it meanwhile, since this loop does one thing at a time.
refresh_cache() {
  local tmp=${TMPDIR:-/tmp}/dionysus-develop.$$ name=tart-cache-$(date +%Y%m%d-%H%M%S) sha want
  # develop's own key script; the copy install.sh put beside this one until develop has it.
  local keyscript=$tmp/Scripts/ci/spm-cache-key.sh
  rm -rf $tmp
  git clone -q --depth 1 --filter=blob:none --sparse "https://github.com/$repo.git" $tmp \
    && git -C $tmp sparse-checkout set Packages Scripts/ci \
    && { [[ -f $keyscript ]] || keyscript=$here/spm-cache-key.sh; } \
    && sha=$(git -C $tmp rev-parse HEAD) \
    && want=$(bash "$keyscript" $tmp)
  local ok=$?; rm -rf $tmp
  (( ok == 0 )) || { log "cache: couldn't read develop's key"; return 1; }
  {
    start_vm "$name" rw || return 1
    tart exec -i "$name" bash -s -- "$repo" "$sha" "$want" <<'GUEST'
set -eo pipefail
repo=$1 sha=$2 want=$3 c="/Volumes/My Shared Files/cache"
export PATH=/opt/homebrew/bin:$PATH
# The copy of the repo jobs check out with (pr-checks.yml, "Check out from the
# Tart runner's copy"): every branch, so a PR's base is in it, but not
# GitHub's refs/pull/*, every PR's head ever, forks' included.
if [ ! -d "$c/repo.git" ]; then
  git clone -q --bare "https://github.com/$repo.git" "$c/repo.git"
  git -C "$c/repo.git" config remote.origin.fetch '+refs/heads/*:refs/heads/*'
fi
git -C "$c/repo.git" fetch -q --prune origin
echo "repo copy: $(git -C "$c/repo.git" rev-parse --short refs/heads/develop) on develop"
have=$(cat "$c/SourcePackages.key" 2>/dev/null || true)
[ "$have" = "$want" ] && { echo "cache: up to date ($want)"; exit 0; }
echo "cache: develop ($sha) needs $want, have ${have:-none}: refreshing"
git init -q ~/repo && cd ~/repo
git fetch -q --depth 1 "https://github.com/$repo.git" "$sha" && git checkout -q FETCH_HEAD
xcodegen generate >/dev/null
xcodebuild -resolvePackageDependencies -project DionysusPlayer.xcodeproj -clonedSourcePackagesDirPath .build/SourcePackages >/dev/null
tar -C .build -cf "$c/SourcePackages.tar.new" SourcePackages
echo "$want" > "$c/SourcePackages.key.new"
mv -f "$c/SourcePackages.tar.new" "$c/SourcePackages.tar"
mv -f "$c/SourcePackages.key.new" "$c/SourcePackages.key"
echo "cache: now $want ($(du -sh "$c/SourcePackages.tar" | cut -f1))"
GUEST
    log "cache: refresh exited ($?)"
  } always {
    stop_vm "$name"
  }
}

[[ ${1:-} == --check ]] && { check; exit; }
check || { log "not ready, retrying in 5 min"; sleep 300; exit 1; }   # launchd restarts us
# A VM left over from a crash or reboot.
for vm in $(tart list --format json | jq -r '.[] | select(.Source == "local" and (.Name | startswith("tart-"))) | .Name'); do
  tart stop "$vm" >/dev/null 2>&1; tart delete "$vm" && log "removed leftover $vm"
done
log "watching $repo for $label jobs"
last_refresh=$(( -refresh_every ))   # SECONDS starts at 0: refresh straight away
while true; do
  if [[ -n $(queued_job) ]]; then run_one
  elif (( SECONDS - last_refresh >= refresh_every )); then refresh_cache; last_refresh=$SECONDS
  else sleep $poll; fi
done

#!/bin/zsh
# The Tart runner (TESTING.md, "The Tart runner"): while a job labelled
# `tart-xcode-27` is queued on the repo, clone a throwaway VM from
# `dionysus-ci-base`, register it as a just-in-time runner for that one job,
# run it, delete the VM. Loops forever; launchd keeps it alive
# (local.dionysus.tart-runner.plist). `run-runner.sh --check` checks the Mac.
#
# One VM at a time: 8 GB of the Mac's 16 GB. Nothing runs on the host itself;
# the job's code only ever sees the VM.
set -u
repo=${REPO:-imbenjamin/dionysus-player}
label=tart-xcode-27
base=${BASE:-dionysus-ci-base}
poll=${POLL_SECONDS:-30}
export TART_NO_AUTO_PRUNE=   # never let Tart prune its image cache to make room
export PATH=/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin

log() { print -r -- "$(date '+%F %T') $*"; }

# Softnet keeps the VM off the LAN (internet only), and no job runs without it.
# It needs its binary setuid root: sudo chown root:wheel <softnet>, then
# sudo chmod u+s <softnet> (in that order: chown clears the bit).
softnet_ready() { local f=$(realpath "$(command -v softnet)" 2>/dev/null); [[ -n $f && -u $f && $(stat -f %Su "$f") == root ]]; }

check() {
  local ok=0
  [[ -d /Volumes/CacheSSD ]] || { log "FAIL CacheSSD isn't mounted"; ok=1; }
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

run_one() {
  local name=tart-$(date +%Y%m%d-%H%M%S) jit runner_id runpid
  softnet_ready || { log "Softnet lost its setuid bit (a brew upgrade?): no jobs until it's back"; sleep 300; return 1; }
  jit=$(gh api -X POST "repos/$repo/actions/runners/generate-jitconfig" \
        -f name="$name" -F runner_group_id=1 -f "labels[]=$label" -f work_folder=_work) || { log "couldn't get a runner registration"; return 1; }
  runner_id=$(jq -r .runner.id <<<"$jit")
  log "$name: registered (runner $runner_id), cloning $base"
  {
    tart clone "$base" "$name" && tart set "$name" --cpu 8 --memory 8192 || return 1
    tart run --no-graphics --no-audio --no-clipboard --net-softnet "$name" & runpid=$!
    local s=$SECONDS
    until tart exec "$name" true 2>/dev/null; do
      kill -0 $runpid 2>/dev/null || { log "$name: VM failed to start"; return 1; }
      (( SECONDS - s > 300 )) && { log "$name: VM not up after 300 s"; return 1; }
      sleep 2
    done
    log "$name: up after $((SECONDS - s)) s, running the job"
    # Re-assert the MTU (build-base.sh) in case the saved setting didn't apply.
    tart exec "$name" sudo /sbin/ifconfig en0 mtu 1340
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
    tart stop "$name" >/dev/null 2>&1; [[ -n ${runpid:-} ]] && wait $runpid 2>/dev/null
    tart delete "$name" >/dev/null 2>&1
    # A runner that never picked a job stays registered: remove it (404 once it has).
    gh api -X DELETE "repos/$repo/actions/runners/$runner_id" >/dev/null 2>&1
    log "$name: cleaned up"
  }
}

[[ ${1:-} == --check ]] && { check; exit; }
check || { log "not ready, retrying in 5 min"; sleep 300; exit 1; }   # launchd restarts us
# A VM left over from a crash or reboot.
for vm in $(tart list --format json | jq -r '.[] | select(.Source == "local" and (.Name | startswith("tart-"))) | .Name'); do
  tart stop "$vm" >/dev/null 2>&1; tart delete "$vm" && log "removed leftover $vm"
done
log "watching $repo for $label jobs"
while true; do
  if [[ -n $(queued_job) ]]; then run_one; else sleep $poll; fi
done

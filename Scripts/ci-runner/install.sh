#!/bin/zsh
# Installs (or reinstalls, after a change to run-runner.sh) the Tart runner's
# launchd agent: copies run-runner.sh out of the checkout, so switching
# branches here doesn't change the runner under a job, then (re)starts it.
# TESTING.md, "The Tart runner". `install.sh --uninstall` stops and removes it.
set -euo pipefail
here=${0:A:h}
label=local.dionysus.tart-runner
dest="$HOME/Library/Application Support/dionysus-tart-runner"
plist="$HOME/Library/LaunchAgents/$label.plist"

launchctl bootout gui/$(id -u)/$label 2>/dev/null || true
if [[ ${1:-} == --uninstall ]]; then rm -f "$plist"; rm -rf "$dest"; echo "removed"; exit; fi

# The package cache shared into every VM; made here because the runner,
# started by launchd, can't create anything on CacheSSD itself.
mkdir -p /Volumes/CacheSSD/tart-ci-cache
mkdir -p "$dest"
cp "$here/run-runner.sh" "$here/../ci/spm-cache-key.sh" "$dest/"
sed -e "s#RUNNER_SCRIPT#$dest/run-runner.sh#" -e "s#HOME_DIR#$HOME#" "$here/$label.plist" > "$plist"
plutil -lint "$plist" >/dev/null
launchctl bootstrap gui/$(id -u) "$plist"
echo "installed; log: ~/Library/Logs/dionysus-tart-runner.log"

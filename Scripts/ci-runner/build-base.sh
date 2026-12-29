#!/bin/zsh
# Builds `dionysus-ci-base`, the local Tart VM every self-hosted CI job is cloned
# from (TESTING.md, "The Tart runner"). Run by hand on the runner Mac when CI's
# Xcode or a pinned runtime changes; takes about 3 h, mostly downloads.
#
# Starts from Cirrus Labs' Xcode image and adds what pr-checks.yml expects of
# GitHub's `xcode-27` image: XcodeGen, xcbeautify, jq, zstd and GNU tar (so
# actions/cache packs as GitHub's runners do and finds their entries), the iOS
# and tvOS runtimes CI pins (the nightly's iOS 18.6 floor and tvOS 26.5 too),
# and the GitHub Actions runner.
set -euo pipefail
export TART_NO_AUTO_PRUNE=   # never let Tart prune its image cache to make room
src=${SRC:-ghcr.io/cirruslabs/macos-golden-gate-xcode:27.1}
vm=dionysus-ci-base
runner_version=${RUNNER_VERSION:-$(gh api repos/actions/runner/releases/latest --jq '.tag_name | ltrimstr("v")')}

tart delete $vm 2>/dev/null || true
tart clone $src $vm
tart set $vm --cpu 8 --memory 8192
# iOS 18.6 comes from the Mac's own copy, put in the shared cache by hand:
#   cp /Library/Developer/CoreSimulator/Cryptex/Images/bundle/*/Restore/<18.6>.dmg \
#      /Volumes/CacheSSD/tart-ci-cache/runtimes/iOS-18.6.dmg
# Xcode won't download it (ui-tests.yml, top).
tart run --no-graphics --no-audio --no-clipboard --dir=cache:/Volumes/CacheSSD/tart-ci-cache:ro $vm &
until tart exec $vm true 2>/dev/null; do sleep 2; done
g() { tart exec $vm bash -c "export PATH=/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin HOMEBREW_NO_AUTO_UPDATE=1; set -e; $1"; }
retry() { echo "for i in 1 2 3; do $1 && break; [ \$i = 3 ] && exit 1; sleep 15; done"; }

# Surfshark's tunnel on the runner Mac carries at most 1384-byte packets and the
# VM's larger ones vanish (pings work, every TLS handshake hangs): stay under it.
g 'sudo ifconfig en0 mtu 1340; sudo networksetup -setMTU Ethernet 1340'
g "brew update >/dev/null; $(retry 'brew install xcodegen xcbeautify jq zstd gnu-tar')"
g 'sudo mdutil -a -i off >/dev/null; sudo xcode-select -s /Applications/Xcode_27.1.app'
# Room first: importing iOS 18.6 copies 8 GB and needs about 17 GB free. CI
# never uses the image's watchOS, visionOS or 27.0 runtimes (about 21 GB).
g "xcrun simctl runtime list -j | jq -r '.[] | select(.platformIdentifier | test(\"watch|xr\")) // select(.version == \"27.0\") | .identifier' | xargs -n1 xcrun simctl runtime delete; sleep 60"
for platform version in iOS 27.2 tvOS 27.2 tvOS 26.5; do
  g "xcrun simctl list runtimes | grep -q '$platform $version' || { $(retry "xcodebuild -downloadPlatform $platform -buildVersion $version"); }"
done
g "xcrun simctl list runtimes | grep -q 'iOS 18.6' || xcrun simctl runtime add '/Volumes/My Shared Files/cache/runtimes/iOS-18.6.dmg'"
# Boot one device per runtime once, so each job's first boot doesn't build the
# runtime's caches (a first iPad on 18.6 took 9 min, the Duo 5).
g 'for d in "iPhone 16:iOS-27-2" "iPad (A16):iOS-18-6" "iPhone Duo:iOS-27-1" "Apple TV 4K (3rd generation):tvOS-27-2" "Apple TV 4K (3rd generation):tvOS-26-5"; do
     u=$(xcrun simctl create warm "${d%%:*}" "com.apple.CoreSimulator.SimRuntime.${d##*:}"); xcrun simctl bootstatus "$u" -b >/dev/null; xcrun simctl shutdown "$u"; xcrun simctl delete "$u"; done'
g "mkdir -p ~/actions-runner && cd ~/actions-runner && $(retry "curl -fsSL -o r.tgz https://github.com/actions/runner/releases/download/v$runner_version/actions-runner-osx-arm64-$runner_version.tar.gz") && tar xzf r.tgz && rm r.tgz"
g 'xcrun simctl list runtimes; ~/actions-runner/config.sh --version; df -h / | tail -1'
g 'brew cleanup -s >/dev/null 2>&1; rm -rf ~/Library/Caches/Homebrew; sudo shutdown -h now' || true
wait
tart list | grep $vm

#!/bin/zsh
set -euo pipefail

# Packs the OBS scripts into build/Jingles-OBS.zip for the GitHub release.
cd -- "${0:A:h}"
mkdir -p ../build
package=${PWD:h}/build/Jingles-OBS.zip
rm -f -- "$package"
/usr/bin/zip -q -X "$package" AppAudioReconnect.lua RecordingTimer.lua RecordingTimer.html
print -r -- "$package"

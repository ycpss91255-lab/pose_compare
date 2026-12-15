#!/usr/bin/env bash
if [[ -f /opt/app/install/setup.bash ]]; then
  set +u
  source /opt/app/install/setup.bash --
  set -u
fi

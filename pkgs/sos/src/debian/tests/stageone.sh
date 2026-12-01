#!/bin/bash
set -eu

if apt-cache show ubuntu-pro-client >/dev/null 2>&1; then
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ubuntu-pro-client
fi

export PYTHONPATH=tests:.
avocado run -p TESTLOCAL=true --max-parallel-tasks=1 -t stageone \
  tests/cleaner_tests tests/collect_tests \
  tests/report_tests tests/vendor_tests

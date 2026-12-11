#!/bin/bash

export PYTHONPATH=tests:.
avocado run -p TESTLOCAL=true --max-parallel-tasks=1 -t stagetwo \
  tests/cleaner_tests tests/collect_tests \
  tests/report_tests tests/vendor_tests

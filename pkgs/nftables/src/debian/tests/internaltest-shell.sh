#!/bin/sh

# Run the internal tests of nftables (shell).
# Disable parallelism and shuffling of tests.

set -e
cd tests/shell
NFT=$(which nft) NFT_TEST_JOBS=1 NFT_TEST_SHUFFLE_TESTS=n ./run-tests.sh -v

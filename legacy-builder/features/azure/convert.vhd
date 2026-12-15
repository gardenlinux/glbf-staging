#!/usr/bin/env bash

set -eufo pipefail

input="$1"
output="$2"

if [[ "$(wc -c "$input" | cut -d " " -f 1)" -gt 4294967296 ]]; then
	echo "image too large"
	exit 1
fi

tmp="$(mktemp)"
cp --sparse=always "$input" "$tmp"
truncate -s 4GiB "$tmp"

# fix GPT and image size mismatch
echo | sfdisk "$tmp"

qemu-img convert -f raw -O vpc -o subformat=fixed,force_size "$tmp" "$output"

rm "$tmp"

# qemu-img stamps the vhd footer with the current time and a random UUID; pin
# both (time = build timestamp, UUID derived from the version) and re-checksum
uuid="$(echo "gardenlinux:$BUILDER_VERSION:vhd:uuid" | /builder/image.d/uuid_hash)"
python3 - "$output" "$BUILDER_TIMESTAMP" "$uuid" << 'PY'
import struct, sys, uuid
path, timestamp, disk_uuid = sys.argv[1], int(sys.argv[2]), uuid.UUID(sys.argv[3])
with open(path, "r+b") as f:
	f.seek(-512, 2)
	footer = bytearray(f.read(512))
	assert footer[:8] == b"conectix", "no vhd footer"
	footer[24:28] = struct.pack(">I", max(timestamp - 946684800, 0))  # seconds since 2000-01-01
	footer[68:84] = disk_uuid.bytes
	footer[64:68] = bytes(4)
	footer[64:68] = struct.pack(">I", ~sum(footer) & 0xffffffff)
	f.seek(-512, 2)
	f.write(footer)
PY

#!/bin/sh
#
# Cloud Hypervisor loads CLOUDHV.fd with its --kernel option, booting it
# through the PVH ABI rather than as a flash device. That needs an ELF image
# with something to load and an XEN_ELFNOTE_PHYS32_ENTRY note giving the
# 32-bit entry point. Check the image we ship has all three.
#

set -eu

DEB_EDK2_ROOT="${DEB_EDK2_ROOT:-}"

firmware="${DEB_EDK2_ROOT}/usr/share/cloudhv-efi-x86-64/CLOUDHV.fd"

# XEN_ELFNOTE_PHYS32_ENTRY, from xen/include/public/elfnote.h. readelf does
# not know the Xen note types by name, so it reports the number instead.
phys32_entry_type='0x00000012'

exit_code=0

fail() {
    echo "ERROR: ${firmware}: $1" 1>&2
    exit_code=1
}

if [ ! -f "${firmware}" ]; then
    fail "not found"
    exit 1
fi

if ! readelf -h "${firmware}" >/dev/null 2>&1; then
    fail "not an ELF image, so --kernel cannot load it"
    exit 1
fi

if ! readelf -l "${firmware}" | grep -q '^  LOAD '; then
    fail "no PT_LOAD segment"
fi

notes="$(readelf -n "${firmware}")"
if ! echo "${notes}" | grep -q "^ *Xen .*${phys32_entry_type}"; then
    fail "no XEN_ELFNOTE_PHYS32_ENTRY note"
    echo "${notes}" 1>&2
else
    # The note descriptor is the entry point address, dumped as hex bytes.
    entry="$(echo "${notes}" | awk -v type="${phys32_entry_type}" '
        /^ *Xen / && $0 ~ type { found = 1; next }
        found { sub(/^ *description data: */, ""); print; exit }
    ')"
    case "${entry}" in
    *[1-9a-f]*) ;;
    '') fail "XEN_ELFNOTE_PHYS32_ENTRY note carries no entry point" ;;
    *) fail "XEN_ELFNOTE_PHYS32_ENTRY entry point is null (${entry})" ;;
    esac
fi

exit $exit_code

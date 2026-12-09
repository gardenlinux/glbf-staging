#!/bin/sh
#
# Boot the firmware we ship under Cloud Hypervisor with nothing but the
# firmware itself: no kernel, no initrd, no disk. There is nothing to boot,
# so BDS says so and stops at the boot manager - which is all we are after.
# Getting that far means cloud-hypervisor accepted our PVH image via
# --kernel and the firmware ran through DXE with a working console.
#
# cloud-hypervisor is only packaged in Ubuntu so far. Skip on other vendors
# before trying to install it.
#

set -eu

SKIP=77
BOOT_TIMEOUT=60
# Any BdsDxe message means the firmware got through DXE and into BDS. With
# nothing attached it prints "No bootable option or device was found."
MARKER='BdsDxe:'

DEB_EDK2_ROOT="${DEB_EDK2_ROOT:-}"

firmware="${DEB_EDK2_ROOT}/usr/share/cloudhv-efi-x86-64/CLOUDHV.fd"

if ! dpkg-vendor --derives-from Ubuntu; then
    echo "SKIP: cloud-hypervisor is only packaged in Ubuntu and derivatives"
    exit $SKIP
fi

if [ ! -w /dev/kvm ]; then
    echo "SKIP: /dev/kvm is not usable, cloud-hypervisor needs KVM"
    exit $SKIP
fi

if ! command -v cloud-hypervisor >/dev/null; then
    if ! apt-cache show cloud-hypervisor >/dev/null 2>&1; then
        echo "SKIP: cloud-hypervisor is unavailable in this Ubuntu release"
        exit $SKIP
    fi
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends cloud-hypervisor
fi

if [ ! -f "${firmware}" ]; then
    echo "ERROR: ${firmware}: not found" 1>&2
    exit 1
fi

console="$(mktemp)"
cleanup() {
    if [ -n "${vmm_pid:-}" ]; then
        kill "${vmm_pid}" 2>/dev/null || true
        wait "${vmm_pid}" 2>/dev/null || true
    fi
    rm -f "${console}"
}
trap cleanup EXIT

# The firmware waits at the boot manager forever, so run it in the
# background and stop it as soon as it has told us what we need to know.
cloud-hypervisor \
    --cpus boot=1 \
    --memory size=512M \
    --kernel "${firmware}" \
    --console off \
    --serial "file=${console}" &
vmm_pid=$!

booted=0
waited=0
while [ "${waited}" -lt "${BOOT_TIMEOUT}" ]; do
    if grep -q "${MARKER}" "${console}" 2>/dev/null; then
        booted=1
        break
    fi
    # Nothing left to wait for if the VMM died on its own.
    kill -0 "${vmm_pid}" 2>/dev/null || break
    sleep 1
    waited=$((waited + 1))
done

# The VMM may have written the marker on its way out.
if [ "${booted}" -ne 1 ] && grep -q "${MARKER}" "${console}" 2>/dev/null; then
    booted=1
fi

if [ "${booted}" -ne 1 ]; then
    echo "ERROR: ${firmware}: no '${MARKER}' on the console after" \
        "${waited}s" 1>&2
    echo "--- console output ---" 1>&2
    cat "${console}" 1>&2
    echo "--- end of console output ---" 1>&2
    exit 1
fi

echo "OK: ${firmware} reached BDS under cloud-hypervisor in ${waited}s"
sed -e 's/^/console: /' "${console}"

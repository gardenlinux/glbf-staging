#!/usr/bin/env bash

set -eufo pipefail

# run-vm.sh [image:<name>:<arch> | legacy-builder-disk:<cname>:<arch> | <id>]
#
# Boots a built disk in qemu on a throwaway qcow2 overlay. For a
# legacy-builder disk the <base>.raw output is booted; a _trustedboot cname
# boots with secure boot enforced and the dev keys (cert/) enrolled, a
# _legacy cname can be booted from BIOS (syslinux) with BIOS=1.

image_arg="${1:-"image:disk:$(dpkg --print-architecture)"}"

if grep -xP '[a-f0-9]{64}' <<< "$image_arg" >/dev/null; then
	image_id="$image_arg"
else
	image_id="$(glbx build --print-id "$image_arg")"
fi

image_manifest="$(glbx cache map get "$image_id")"
if [[ "$image_arg" == legacy-builder-disk:* ]]; then
	image_blob="$(glbx cache blobs get "$image_manifest" | awk '$2 ~ /\.raw$/ { print $1 }')"
else
	image_blob="$(glbx cache blobs get "$image_manifest" | awk '$2 == "image" { print $1 }')"
fi
[ -n "$image_blob" ] || { echo "no bootable output in $image_arg" >&2; exit 1; }
image_path="$(realpath "$(glbx cache blobs path "$image_blob")")"

secureboot=
if [[ "$image_arg" == legacy-builder-disk:*_trustedboot* ]]; then
	secureboot=1
fi

disk=""
vars=""
tpmdir=""

cleanup() {
	if [ -n "$disk" ] && [ -f "$disk" ]; then
		rm -f "$disk"
	fi
	if [ -n "$vars" ] && [ -f "$vars" ]; then
		rm -f "$vars"
	fi
	if [ -n "$tpmdir" ] && [ -d "$tpmdir" ]; then
		rm -rf "$tpmdir"
	fi
}
trap cleanup EXIT

disk="$(mktemp --suffix=.qcow2)"
qemu-img create -f qcow2 -F raw -b "$image_path" "$disk" 16G

# Secure boot: enroll the dev PK/KEK/db (legacy-builder/cert) into a copy of
# the firmware vars (needs virt-fw-vars from python3-virt-firmware) and give
# the guest a software TPM (swtpm) for the measured-boot unlock.
uefi_vars() {
	local template="$1" cert="$(dirname "$(realpath "$0")")/legacy-builder/cert" guid
	guid="$(cat "$(dirname "$(realpath "$0")")/legacy-builder/cert/GUID.txt")"
	vars="$(mktemp --suffix=.fd)"
	virt-fw-vars --input "$template" --output "$vars" \
		--set-pk "$guid" "$cert/secureboot.pk.crt" \
		--add-kek "$guid" "$cert/secureboot.kek.crt" \
		--add-db "$guid" "$cert/secureboot.db.crt" \
		--secure-boot >/dev/null
}
tpm_args=()
start_tpm() {
	tpmdir="$(mktemp -d)"
	swtpm socket --tpm2 --tpmstate dir="$tpmdir" --ctrl type=unixio,path="$tpmdir/sock" --daemon --terminate
	tpm_args=(-chardev socket,id=chrtpm,path="$tpmdir/sock" -tpmdev emulator,id=tpm0,chardev=chrtpm -device "$1",tpmdev=tpm0)
}

case "$(uname -m)" in
	x86_64)
		if [ -n "${BIOS:-}" ]; then
			fw=()
		elif [ -n "$secureboot" ]; then
			uefi_vars /usr/share/OVMF/OVMF_VARS_4M.fd
			start_tpm tpm-tis
			fw=(-global driver=cfi.pflash01,property=secure,value=on
				-drive if=pflash,format=raw,unit=0,file=/usr/share/OVMF/OVMF_CODE_4M.secboot.fd,readonly=on
				-drive if=pflash,format=raw,unit=1,file="$vars")
		else
			fw=(-drive if=pflash,format=raw,unit=0,file=/usr/share/OVMF/OVMF_CODE_4M.fd,readonly=on)
		fi
		qemu-system-x86_64 \
			-machine q35 \
			-cpu max \
			-m 4096 \
			-nodefaults \
			-no-reboot \
			-nographic \
			-serial mon:stdio \
			"${fw[@]}" \
			"${tpm_args[@]}" \
			-drive if=virtio,format=qcow2,file="$disk"
		;;
	aarch64)
		if [ -n "$secureboot" ]; then
			uefi_vars /usr/share/AAVMF/AAVMF_VARS.fd
			start_tpm tpm-tis-device
			fw=(-drive if=pflash,format=raw,unit=0,file=/usr/share/AAVMF/AAVMF_CODE.secboot.fd,readonly=on
				-drive if=pflash,format=raw,unit=1,file="$vars")
		else
			fw=(-drive if=pflash,format=raw,unit=0,file=/usr/share/AAVMF/AAVMF_CODE.fd,readonly=on)
		fi
		qemu-system-aarch64 \
			-machine virt \
			-cpu max \
			-m 4096 \
			-nodefaults \
			-no-reboot \
			-nographic \
			-serial mon:stdio \
			"${fw[@]}" \
			"${tpm_args[@]}" \
			-drive if=virtio,format=qcow2,file="$disk"
		;;
	*)
		echo "unsupported arch" >&2
		exit 1
		;;
esac

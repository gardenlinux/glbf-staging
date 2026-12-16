#!/bin/bash
# -*- mode: shell-script; indent-tabs-mode: nil; sh-basic-offset: 4; -*-
# ex: ts=8 sw=4 sts=4 et filetype=sh

check() {
    local vardir
    vardir=/var/lib/dracut

    [ -x /bin/setupcon ] || return 1
    setupcon --help 2>&1 | grep "\-\-setup-dir" > /dev/null || return 1

    rm -rf $vardir/console-setup-dir
    mkdir -p $vardir/console-setup-dir || return 1
    setupcon --setup-dir $vardir/console-setup-dir || return 1
    mv $vardir/console-setup-dir/morefiles $vardir/console-setup-files
}

depends() {
    if ! dracut_module_included "systemd"; then
        echo initqueue
    fi
    return 0
}

install() {
    local vardir
    vardir=/var/lib/dracut

    cp -a $vardir/console-setup-dir/bin/* "$initdir/bin/"
    cp -a $vardir/console-setup-dir/etc/* "$initdir/etc/"
    # gzip is workaround a bug in current console-setup
    # shellcheck disable=SC2046
    inst_multiple gzip $(cat $vardir/console-setup-files)
    if dracut_module_included "systemd"; then
        inst_simple "$moddir/console-setup.service" "${systemdsystemunitdir}"/console-setup.service
        inst_rules "${moddir}/90-console.rules"
    else
        inst "${moddir}/console-setup.sh" /lib/udev/console-setup
        inst_rules "${moddir}/10-console.rules"
    fi
}

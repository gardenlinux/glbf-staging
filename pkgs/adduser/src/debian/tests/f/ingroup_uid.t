#! /usr/bin/perl -Idebian/tests/lib

# adduser --ingroup: if the group is named like the user (it is the
# user's own usergroup, merely created beforehand) and its GID is also
# free as a UID, the user gets that UID, even if the id counter
# (REUSE_IDS=no) has already advanced beyond it because of groups created
# later. A group with another name is a shared group: its GID is not taken
# over as UID. A UID that was taken over from the GID must not advance the
# id counter.

use diagnostics;
use strict;
use warnings;

use AdduserTestsCommon;
use Test::More;

my $adduser  = '/usr/sbin/adduser';
my $addgroup = '/usr/sbin/addgroup';
my $delgroup = '/usr/sbin/delgroup';

my @groups = qw(aingrpuid1 aingrpuser1 aingrpuid3 aingrpuid4 aingrpsys1);
my @users  = qw(aingrpuser1 aingrpuser2 aingrpsys1 aingrpsys2);

END {
    cleanup_user($_) foreach (@users);
    foreach my $group (@groups) {
        system($delgroup, $group) if (defined(getgrnam($group)));
    }
    done_testing();
}

foreach my $reuse ('no', 'yes') {
    apply_config('REUSE_IDS', $reuse);
    reset_state_file();

    foreach my $group (@groups[0..3]) {
        assert_command_success($addgroup,
            '--stdoutmsglevel=error', '--stderrmsglevel=error', $group);
    }

    # the user is named like the group: the GID is taken over
    my $gid = scalar(getgrnam('aingrpuser1'));
    ok(defined($gid), "group aingrpuser1 has gid $gid (REUSE_IDS=$reuse)");
    ok(!defined(getpwuid($gid)), "uid $gid is free");

    assert_command_success($adduser,
        '--stdoutmsglevel=error', '--stderrmsglevel=error',
        '--comment', '\"\"', '--disabled-password',
        '--ingroup', 'aingrpuser1', $users[0]);
    assert_user_exists($users[0]);
    is(scalar(getpwnam($users[0])), $gid,
        "uid equals gid of --ingroup group of the same name (REUSE_IDS=$reuse)");

    # the user is not named like the group: the group is a shared group
    my $shared_gid = scalar(getgrnam('aingrpuid3'));
    ok(!defined(getpwuid($shared_gid)), "uid $shared_gid is free");

    assert_command_success($adduser,
        '--stdoutmsglevel=error', '--stderrmsglevel=error',
        '--comment', '\"\"', '--disabled-password',
        '--ingroup', 'aingrpuid3', $users[1]);
    assert_user_exists($users[1]);
    isnt(scalar(getpwnam($users[1])), $shared_gid,
        "uid is not taken from the gid of a --ingroup group with another name (REUSE_IDS=$reuse)");

    cleanup_user($_) foreach (@users[0..1]);
    foreach my $group (@groups[0..3]) {
        system($delgroup, $group);
    }
}

# A UID that was only taken over from the GID of the --ingroup group did
# not come out of the id counter and must not advance it. Otherwise a group
# with the highest system gid makes the system uid range look exhausted for
# every later system user.
SKIP: {
    my $top = 999;
    skip("gid $top is not free", 6)
        if (defined(getgrgid($top)) || defined(getpwuid($top)));

    apply_config('REUSE_IDS', 'no');
    reset_state_file();

    assert_command_success($addgroup, '--system', '--gid', $top,
        '--stdoutmsglevel=error', '--stderrmsglevel=error', 'aingrpsys1');

    assert_command_success($adduser, '--system', '--no-create-home',
        '--stdoutmsglevel=error', '--stderrmsglevel=error',
        '--ingroup', 'aingrpsys1', $users[2]);
    is(scalar(getpwnam($users[2])), $top,
        "system user named like its --ingroup group gets the gid $top as uid");

    # the counter was not advanced to the end of the system range
    assert_command_success($adduser, '--system', '--no-create-home',
        '--stdoutmsglevel=error', '--stderrmsglevel=error',
        '--ingroup', 'aingrpsys1', $users[3]);
    assert_user_exists($users[3]);
    isnt(scalar(getpwnam($users[3])), $top,
        "second system user got an ordinary uid, range is not exhausted");

    cleanup_user($_) foreach (@users[2..3]);
    system($delgroup, 'aingrpsys1');
}

# vim: tabstop=4 shiftwidth=4 expandtab

#! /usr/bin/perl -Idebian/tests/lib

# tests for the id counter that keeps adduser from re-using ids
# (REUSE_IDS and ID_COUNTER_INIT)

use diagnostics;
use strict;
use warnings;

use AdduserTestsCommon;
use Test::More;

use lib '/usr/share/perl5';
use Debian::AdduserStatefile;

my $adduser  = '/usr/sbin/adduser';
my $deluser  = '/usr/sbin/deluser';
my $addgroup = '/usr/sbin/addgroup';
my $delgroup = '/usr/sbin/delgroup';

my @users = qw(
    ausridinit1 ausridbug1 ausridbug2 ausridreuse1 ausridreuse2
    ausridsys1 ausridsys2 ausridsysafter ausridforced ausridfull
    ausridhigh ausridhighnew ausridlost1 ausridlost2
    ausridconc1 ausridconc2 ausridconc3 ausridconc4 ausridconc5
    ausridconc1 ausridconc2 ausridconc3 ausridconc4 ausridconc5
    ausridrange1 ausridrange2 ausriddisj1 ausriddisj2
);
my @groups = qw(ausridgroup1 ausriddisjg1 ausriddisjg2);

END {
    cleanup_user($_) foreach (@users);
    foreach my $group (@groups) {
        system($delgroup, $group) if (defined(getgrnam($group)));
    }
    done_testing();
}

# create a user without any interactive prompt, and return its uid
sub add_user {
    my ($name, @args) = @_;
    assert_command_success($adduser,
        '--stdoutmsglevel=error', '--stderrmsglevel=error',
        '--comment', '""', '--disabled-password',
        @args, $name);
    assert_user_exists($name);
    return scalar(getpwnam($name));
}

sub remove_user {
    my ($name) = @_;
    system($deluser, '--remove-home', $name);
    assert_user_does_not_exist($name);
}

##############################################################
# 1. on a system without a state file, the counter is created
#    with the id that has just been handed out
##############################################################
apply_config('REUSE_IDS', 'no');
reset_state_file();
assert_no_state_file();

my $uid = add_user('ausridinit1');
assert_state_global('last_id', $uid);

##############################################################
# 2. an id that has been used once is not handed out again,
#    even after the account has been deleted
#    (the case Joerg Hoh described in 2006)
##############################################################
apply_config('REUSE_IDS', 'no');
reset_state_file();

my $uid_first = add_user('ausridbug1');
remove_user('ausridbug1');

my $uid_second = add_user('ausridbug2');
isnt($uid_second, $uid_first,
    "the uid of a deleted account is not handed out again");
cmp_ok($uid_second, '>', $uid_first,
    "the new uid is above the counter");
assert_state_global('last_id', $uid_second);

##############################################################
# 3. with REUSE_IDS set to yes, the previous behaviour is kept
#    and no counter is written at all
##############################################################
apply_config('REUSE_IDS', 'yes');
reset_state_file();

my $uid_reuse = add_user('ausridreuse1');
remove_user('ausridreuse1');

my $uid_again = add_user('ausridreuse2');
is($uid_again, $uid_reuse,
    "with REUSE_IDS=yes the freed uid is used again");
assert_no_state_file();

##############################################################
# 4. system users have a counter of their own, and using it
#    does not affect the counter of the regular range
##############################################################
apply_config('REUSE_IDS', 'no');
reset_state_file();

my $sys_first = add_user('ausridsys1', '--system');
assert_state_global('last_sys_id', $sys_first);
remove_user('ausridsys1');

my $sys_second = add_user('ausridsys2', '--system');
cmp_ok($sys_second, '>', $sys_first,
    "the uid of a deleted system account is not handed out again");
assert_state_global('last_sys_id', $sys_second);

# the regular range is untouched by all of the above
my $after_sys = add_user('ausridsysafter');
cmp_ok($after_sys, '>=', 1000,
    "the system counter does not push regular uids");
assert_state_global('last_id', $after_sys);

##############################################################
# 5. an id given by the admin is none of adduser's business:
#    the counter is neither consulted nor updated
##############################################################
apply_config('REUSE_IDS', 'no');
reset_state_file();

my $forced = add_user('ausridforced', '--uid', '4242');
is($forced, 4242, "the requested uid has been used");
assert_no_state_file();

##############################################################
# 6. addgroup consumes an id of the range as well, so it moves
#    the same counter: this is what keeps uids and gids aligned
##############################################################
apply_config('REUSE_IDS', 'no');
reset_state_file();

assert_command_success($addgroup,
    '--stdoutmsglevel=error', '--stderrmsglevel=error', 'ausridgroup1');
my $gid = scalar(getgrnam('ausridgroup1'));
assert_state_global('last_id', $gid);

##############################################################
# 7. when the counter has passed the end of the range, adduser
#    explains why and creates nothing
##############################################################
apply_config('REUSE_IDS', 'no');
reset_state_file();
set_global_value('last_id', 59999);

assert_command_result_silent(22, $adduser,
    '--comment', '""', '--disabled-password', 'ausridfull');
assert_user_does_not_exist('ausridfull');

##############################################################
# 8. with ID_COUNTER_INIT set to highest, the counter starts
#    above the highest id in use instead of at the first free one
##############################################################
apply_config('REUSE_IDS', 'no', 'ID_COUNTER_INIT', 'highest');
reset_state_file();

my $high_uid = 5000;
$high_uid++ while (defined(getpwuid($high_uid)) || defined(getgrgid($high_uid)));

my $high = add_user('ausridhigh', '--uid', $high_uid);
is($high, $high_uid, "the requested uid has been used");
assert_no_state_file();

my $after_high = add_user('ausridhighnew');
is($after_high, $high_uid + 1,
    "the counter has been initialised above the highest id in use");
assert_state_global('last_id', $high_uid + 1);

##############################################################
# 9. the guarantee only holds while the state file survives:
#    losing it degrades to the behaviour of a fresh system
##############################################################
apply_config('REUSE_IDS', 'no');
reset_state_file();

my $before_loss = add_user('ausridlost1');
assert_state_global('last_id', $before_loss);

reset_state_file();
assert_no_state_file();

my $after_loss = add_user('ausridlost2');
assert_state_global('last_id', $after_loss);
isnt($after_loss, $before_loss,
    "the id of the still existing account is not handed out again");

##############################################################
# 10. concurrent invocations must not hand out the same id.
#     Five processes at once, no timing assumptions: what is
#     checked is that all five ids differ and that the counter
#     ends up at the highest of them.
##############################################################
apply_config('REUSE_IDS', 'no');
reset_state_file();

my @concurrent = qw(ausridconc1 ausridconc2 ausridconc3 ausridconc4 ausridconc5);
my @pids;

foreach my $name (@concurrent) {
    my $pid = fork();
    if (!defined($pid)) {
        fail("fork failed: $!");
        last;
    }
    if ($pid == 0) {
        # the child replaces itself, so it never runs the test harness
        open(STDOUT, '>', '/dev/null');
        open(STDERR, '>', '/dev/null');
        exec($adduser, '--comment', '""', '--disabled-password', $name);
        exit(127);
    }
    push(@pids, $pid);
}
waitpid($_, 0) foreach (@pids);

my %seen;
my $highest = 0;
foreach my $name (@concurrent) {
    my $id = scalar(getpwnam($name));
    if (!defined($id)) {
        fail("concurrent user $name has been created");
        next;
    }
    $seen{$id} = $name;
    $highest = $id if ($id > $highest);
}

is(scalar(keys %seen), scalar(@concurrent),
    "concurrent invocations handed out distinct uids");
assert_state_global('last_id', $highest);

##############################################################
# 11. an explicitly requested range overrides the counter:
#     the account gets the first free id in that range, the
#     counter is neither read nor updated, and an id freed
#     inside that range is handed out again.
##############################################################
apply_config('REUSE_IDS', 'no');
reset_state_file();

my $ranged = add_user('ausridrange1', '--firstuid', '31000', '--lastuid', '31010');
is($ranged, 31000, "an explicit range starts at its first free id");
assert_no_state_file();

cleanup_user('ausridrange1');
my $ranged_again = add_user('ausridrange1', '--firstuid', '31000', '--lastuid', '31010');
is($ranged_again, 31000, "an explicit range hands out a freed id again");
assert_no_state_file();

# the counter was never written, so the next regular user starts it on its
# own id instead of continuing from the ranged one
my $regular = add_user('ausridrange2');
isnt($regular, 31000, "a regular user is not affected by the previous range");
assert_state_global('last_id', $regular);

##############################################################
# 11. if the uid range and the gid range differ, each has its
#     own counter: creating groups must not move the uid counter,
#     in particular not above the end of the uid range
##############################################################
apply_config('REUSE_IDS', 'no',
    'FIRST_UID', '52000', 'LAST_UID', '52003',
    'FIRST_GID', '52100', 'LAST_GID', '52103');
reset_state_file();

foreach my $group (qw(ausriddisjg1 ausriddisjg2)) {
    assert_command_success($addgroup,
        '--stdoutmsglevel=error', '--stderrmsglevel=error', $group);
}
my $disj_gid = scalar(getgrnam('ausriddisjg2'));
is($disj_gid, 52101, "groups are taken from the gid range");
assert_state_global('last_gid', 52101);
ok(!defined(get_global_value('last_id')),
    "the shared counter has not been used");

# the gid of the first group is not in the uid range, so the first
# free uid of the uid range is used
my $disj1 = add_user('ausriddisj1', '--no-create-home',
    '--ingroup', 'ausriddisjg1');
is($disj1, 52000, "uid comes from the uid range, not above it");
assert_state_global('last_uid', 52000);

my $disj2 = add_user('ausriddisj2', '--no-create-home',
    '--ingroup', 'ausriddisjg1');
is($disj2, 52001, "the uid counter continues in the uid range");
assert_state_global('last_uid', 52001);
assert_state_global('last_gid', 52101);

# done_testing(); done in END

# vim: tabstop=4 shiftwidth=4 expandtab

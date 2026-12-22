#! /usr/bin/perl -Idebian/tests/lib

# 3.160-ONLY: tests for reset_3_160_stale_id_counters, which the postinst
# script uses to repair id counters that adduser 3.160 moved to the end of
# their range when an id was taken over from the gid of the --ingroup
# group. Remove this test together with that function.
# The ids that are in use are passed in, so that the outcome does not
# depend on the accounts of the system the test runs on.

use diagnostics;
use strict;
use warnings;

use AdduserTestsCommon;
use Test::More;

use lib '/usr/share/perl5';
use Debian::AdduserCommon qw(reset_3_160_stale_id_counters);
use Debian::AdduserStatefile;

END {
    reset_state_file();
    done_testing();
}

my %config = (
    first_system_uid => 100, last_system_uid => 999,
    first_system_gid => 100, last_system_gid => 999,
    first_uid => 1000, last_uid => 59999,
    first_gid => 1000, last_gid => 59999,
);

# run reset_3_160_stale_id_counters with the given counters and ids in use,
# and return the number of changes
sub reset_counters {
    my ($counters, $uids, $gids, $cfg) = @_;
    reset_state_file();
    set_global_value($_, $counters->{$_}) foreach (keys %$counters);
    return reset_3_160_stale_id_counters($cfg // \%config,
        { map { $_ => 1 } @$uids }, { map { $_ => 1 } @$gids });
}

# 1. the counter of the system range is at the end of the range, because
#    a group with gid 999 and a user with uid 999 exist: it is reset to the
#    end of the unbroken run of ids in use, counting uids and gids
is(reset_counters({ last_sys_id => 999 }, [100..110, 999], [100..108, 999]), 1,
    "stale counter is changed");
is(get_global_value('last_sys_id'), 110,
    "counter is reset to the end of the run of ids in use");

# 2. a counter that is not at the end of its range is left alone
is(reset_counters({ last_sys_id => 998 }, [100..110, 998], []), 0,
    "counter below the end of the range is not changed");
is(get_global_value('last_sys_id'), 998, "counter is still 998");

# 3. if the first id of the range is not in use, the counter is removed
reset_counters({ last_sys_id => 999 }, [101..110, 999], []);
ok(!defined(get_global_value('last_sys_id')),
    "counter is removed if the first id of the range is free");

# 4. a range that is really used up stays as it is
is(reset_counters({ last_sys_id => 999 }, [100..999], [100..999]), 0,
    "counter of a range that is used up is not changed");
is(get_global_value('last_sys_id'), 999, "counter is still 999");

# 5. the range of normal users is repaired as well
reset_counters({ last_id => 59999 }, [1000..1003, 59999], [1000, 1001, 59999]);
is(get_global_value('last_id'), 1003, "counter of the normal range is reset");

# 6. separate counters for uids and gids only look at their own kind of id
my %separate = (%config, last_system_gid => 799);
is(reset_counters({ last_sys_uid => 999, last_sys_gid => 799 },
        [100..105, 999], [100..120, 799], \%separate), 2,
    "both separate counters are changed");
is(get_global_value('last_sys_uid'), 105, "uid counter looks at uids only");
is(get_global_value('last_sys_gid'), 120, "gid counter looks at gids only");

# 7. no counter, nothing to do
is(reset_counters({}, [100..105], []), 0, "nothing to do without a counter");

# vim: tabstop=4 shiftwidth=4 expandtab

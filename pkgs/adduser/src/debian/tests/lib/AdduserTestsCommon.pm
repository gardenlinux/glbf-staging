package AdduserTestsCommon;

use utf8;
use Exporter 'import';
use diagnostics;
use strict;
use warnings;
use Encode;
use I18N::Langinfo qw(langinfo CODESET);
use File::Path qw(make_path remove_tree);
use Test::More;

our @EXPORT = qw(
    reset_state_file
    assert_no_state_file
    assert_state_global
    assert_state_user
    egetgrnam
    egetpwnam
    in_range
    find_unused_uid
    find_unused_name
    find_unused_gid
    assert_command_success
    assert_command_failure
    assert_command_result_silent
    assert_command_failure_silent
    assert_command_success_silent
    assert_command_match_output
    initialize_home_directory_tests
    cleanup_home_directory_tests
    assert_user_set_home_directory
    assert_user_has_home_directory
    assert_user_home_directory_empty
    assert_user_home_directory_content
    assert_group_does_not_exist
    assert_group_is_system
    assert_group_is_non_system
    assert_user_is_system
    assert_user_is_non_system
    assert_gid_does_not_exist
    assert_group_exists
    assert_gid_exists
    assert_group_gid_exists
    group_gid_exists
    assert_group_membership_does_not_exist
    assert_group_membership_exists
    group_membership_exists
    assert_primary_group_membership_exists
    primary_group_membership_exists
    assert_supplementary_group_membership_exists
    assert_supplementary_group_membership_does_not_exist
    supplementary_group_membership_exists
    assert_path_does_not_exist
    assert_path_exists
    assert_path_has_mode
    assert_path_has_ownership
    assert_path_is_a_file
    assert_path_is_a_directory
    assert_path_is_an_empty_directory
    assert_user_does_not_exist
    assert_user_exists
    assert_uid_does_not_exist
    assert_uid_exists
    assert_user_uid_exists
    user_uid_exists
    assert_user_has_disabled_password
    assert_user_has_comment
    assert_dir_group_owner
    assert_user_has_login_shell
    assert_user_has_uid
    assert_group_has_gid
    assert_user_has_subids
    which
    apply_config
    apply_config_hash
    assert_user_status
    existing_user_status
    existing_group_status
    cleanup_tree
    cleanup_user
    EXISTING_NOT_FOUND
    EXISTING_FOUND
    EXISTING_SYSTEM
    EXISTING_ID_MISMATCH
    EXISTING_LOCKED
    EXISTING_HAS_PASSWORD
    EXISTING_EXPIRED
    EXISTING_NOLOGIN
    SYS_MIN
    SYS_MAX
    USER_MIN
    USER_MAX
    remove_tree
    is
    ok
    like
);


BEGIN {
    if (! -f '/var/cache/adduser/tests/state.tar') {
        my @conffiles = (
            'etc/adduser.conf',
            'etc/deluser.conf',
            'etc/default/useradd',
            'etc/group',
            'etc/gshadow',
            'etc/login.defs',
            'etc/passwd',
            'etc/shadow',
            'var/lib/adduser/state',
        );

        make_path('/var/lib/adduser');
        if (! -e '/var/lib/adduser/state') {
            open(my $fh, '>', '/var/lib/adduser/state')
                or die "cannot create /var/lib/adduser/state: $!";
            close($fh);
        }

        make_path('/var/cache/adduser/tests');
        system('/bin/tar', 'cf', '/var/cache/adduser/tests/state.tar',
               '--directory=/', @conffiles) == 0
            or die "cannot create the test state snapshot";
    }
}

END {
    system('/bin/tar', 'xf', '/var/cache/adduser/tests/state.tar', '--directory=/')
    if (-f '/var/cache/adduser/tests/state.tar');
}

use constant {
    EXISTING_NOT_FOUND => 0,
    EXISTING_FOUND => 1,
    EXISTING_SYSTEM => 2,
    EXISTING_ID_MISMATCH => 4,
    EXISTING_LOCKED => 8,
    EXISTING_HAS_PASSWORD => 16,
    EXISTING_EXPIRED => 32,
    EXISTING_NOLOGIN => 64,
    SYS_MIN => 100,
    SYS_MAX => 999,
    USER_MIN => 1000,
    USER_MAX => 9999,
};

my $charset = langinfo(CODESET);
binmode(STDOUT, ":encoding($charset)");
binmode(STDERR, ":encoding($charset)");

our @skelfiles = (
    "test file",
    "Tüst",
    "ŞĞÇaŞ-tst",
    "Masaüstü/ŞĞÇaŞ-tst",
);

our $STATE_FILE = '/var/lib/adduser/state';
our $STATE_GLOBAL = '@global';

sub _read_state_file {
    my %state;

    open(my $fh, '<', $STATE_FILE) or return %state;
    while (my $line = <$fh>) {
        chomp $line;
        next if ($line =~ /^\s*$/ || $line =~ /^\s*#/);
        my ($record, @pairs) = split(/:/, $line);
        next unless defined $record;
        foreach my $pair (@pairs) {
            my ($key, $value) = split(/=/, $pair, 2);
            $state{$record}{$key} = $value if (defined $key && defined $value);
        }
    }
    close($fh);

    return %state;
}

sub _assert_state_record {
    my ($record, $key, $expected, $desc) = @_;
    my $name = "state file: $desc has $key=$expected";

    if (! -e $STATE_FILE) {
        fail($name);
        diag("state file $STATE_FILE does not exist");
        return;
    }

    my %state = _read_state_file();
    if (!exists $state{$record}) {
        fail($name);
        diag("no record `$record' in $STATE_FILE");
        return;
    }

    is($state{$record}{$key}, $expected, $name);
}

sub reset_state_file {
    unlink($STATE_FILE);
}

sub assert_no_state_file {
    ok(! -e $STATE_FILE, "state file does not exist");
}

sub assert_state_global {
    my ($key, $expected) = @_;
    _assert_state_record($STATE_GLOBAL, $key, $expected, "global record");
}

sub assert_state_user {
    my ($user, $key, $expected) = @_;
    _assert_state_record($user, $key, $expected, "user $user");
}

sub egetgrnam {
    my ($name) = @_;
    $name = encode($charset, $name);
    return getgrnam($name);
}

sub egetpwnam {
    my ($name) = @_;
    $name = encode($charset, $name);
    return getpwnam($name);
}

sub in_range {
    my ($id, $first, $last) = @_;
    $first = 100 if( !$first );
    $last = 999 if( !$last );
    return 0 if not defined($id);
    return ($id >= $first && $id <= $last);
}

sub find_unused_uid {
    my ($mode) = @_;
    my $low_uid, my $high_uid;
    if ($mode =~ /"user"/i) {
        $low_uid = 10000;
        $high_uid = 11000;
    } else {
        $low_uid = 700;
        $high_uid = 800;
    }
    setpwent();
    my $uid = $low_uid;
    while (($uid <= $high_uid) && (defined(getpwuid($uid)))) {$uid++;}
    endpwent();

    if (($uid <= $high_uid) && (! defined(getpwuid($uid)))) {
        return $uid;
    }
    else {
        print "Cannot find an unused uid in range ($low_uid - $high_uid)\nExiting ...\n";
        return 1;
    }
}

sub find_unused_name {
    my ($user_prefix) = @_;
    $user_prefix //= '';

    my $re = qr/^\Q$user_prefix\E(\d+)$/;

    my $max_user = 0;
    setpwent();
    while (defined(my $name = getpwent())) {
        if ($name =~ $re) {
            $max_user = $1 if $1 > $max_user;
        }
    }
    endpwent();

    my $max_group = 0;
    setgrent();
    while (defined(my $name = getgrent())) {
        if ($name =~ $re) {
            $max_group = $1 if $1 > $max_group;
        }
    }
    endgrent();

    my $next = ($max_user > $max_group ? $max_user : $max_group) + 1;
    return $user_prefix . $next;
}

sub find_unused_gid {
    my ($mode) = @_;
    my $low_gid, my $high_gid;
    if ($mode =~ /"user"/i) {
        $low_gid = 10000;
        $high_gid = 11000;
    } else {
        $low_gid = 700;
        $high_gid = 800;
    }
    setgrent();
    my $gid = $low_gid;
    while (($gid <= $high_gid) &&  (defined(getgrgid($gid)))) { $gid++;}
    endgrent();

    if (($gid <= $high_gid) && (! defined(getgrgid($gid)))) {
        return $gid;
    }
    else {
        print "Cannot find an unused gid in range ($low_gid - $high_gid)\nExiting ...\n";
        return 1;
    }
}

sub assert_command_success {
    system(@_);
    is($? >> 8, 0, "command success: @_");
}

sub assert_command_failure {
    system(@_);
    isnt($? >> 8, 0, "command failure (expected): @_");
}

sub assert_command_result_silent {
    my $expected = shift;
    my $cmd = join(' ', @_);
    my $output = `$cmd >/dev/null 2>&1`;
    my $ret = ($? >> 8);
    is(($ret == $expected), 1, "command result $ret (expected $expected): @_");
}

sub assert_command_failure_silent {
    my $cmd = join(' ', @_);
    my $output = `$cmd >/dev/null 2>&1`;
    isnt($? >> 8, 0, "command failure (expected): @_");
}

sub assert_command_success_silent {
    my $cmd = join(' ', @_);
    my $output = `$cmd >/dev/null 2>&1`;
    is($? >> 8, 0, "command success: @_");
}

sub assert_command_match_output {
    my $match = pop;
    my $cmd = join(' ', @_);
    my $output = `$cmd >/dev/null 2>&1`;
    isnt($? >> 8, 0, "command failure (expected): @_");
}

sub initialize_home_directory_tests {
    # initialize /etc/skel with some weird files
    ok(1, "initialize /etc/skel with test files");
    system("mkdir", "-p", "/etc/skel/Masaüstü");
    assert_path_is_a_directory("/etc/skel/Masaüstü");
    foreach my $file (@skelfiles) {
        system("cp", "/etc/skel/.bashrc", "/etc/skel/$file");
        assert_path_is_a_file("/etc/skel/$file");
    }

    my $skel_contents = `find /etc/skel/ -mindepth 1 -printf "%f %l %m %s\n" | sort`;
    return $skel_contents;
}

sub assert_user_set_home_directory {
    my ($user, $home) = @_;

    my @pw = egetpwnam($user);
    my ($uid, $gid, $pw_home) = @pw[2, 3, 7];

    is($pw_home, $home,
       "user has home directory: ~$user is $home");
}

sub assert_user_has_home_directory {
    my ($user, $home) = @_;

    my @pw = egetpwnam($user);
    my ($uid, $gid, $pw_home) = @pw[2, 3, 7];

    is($pw_home, $home,
       "user has home directory: ~$user is $home");

    if ($home eq '/nonexistent') {
        ok(1, "home directory is /nonexistent");
        return;
    }

    ok(-d $home,
       "home directory exists: $home");

    my @st = stat($home);

    is($st[4], $uid,
       "home directory owner UID matches $user");

    is($st[5], $gid,
       "home directory group GID matches $user");
}

sub assert_user_home_directory_empty {
    my ($user, $home) = @_;
}

sub assert_user_home_directory_content {
    my ($user, $home, $expected_content) = @_;
    my $current_content = `find $home -mindepth 1 -printf "%f %l %m %s\n" | sort`;
    if( !ok($expected_content eq $current_content, 'files copied to home directory correct') ) {
        print("expected_content (internal format):\n$expected_content\n");
        print("current_content (internal format):\n$current_content\n");
        system("ls", "-al", "$home");
    }
}

sub cleanup_home_directory_tests {
    ok(1, "remove test files from /etc/skel");
    foreach my $file (@skelfiles) {
        cleanup_tree("/etc/skel/$file");
        assert_path_does_not_exist("/etc/skel/$file");
    }
    cleanup_tree("/etc/skel/Masaüstü");
    assert_path_does_not_exist("/etc/skel/Masaüstü");
}

sub assert_group_does_not_exist {
    my $group = shift;
    is(egetgrnam($group), undef, "group does not exist: $group");
}

sub assert_group_is_system {
    my $group = shift;
    my $id = egetgrnam($group);

    if( defined($id) ) {
        is(in_range($id), 1, "is a system group: $group ($id)");
    } else {
        fail("group does not exist: $group") if not defined($id);
    }
}

sub assert_group_is_non_system {
    my $group = shift;
    my $id = egetgrnam($group);
    if( defined($id) ) {
        isnt(in_range($id), 1, "is not a system group: $group ($id)");
    } else {
        fail("group does not exist: $group") if not defined($id);
    }
}

sub assert_user_is_system {
    my $user = shift;
    my $id = egetpwnam($user);
    if( defined($id) ) {
        is(in_range($id,0), 1, "is a system user: $user ($id)");
    } else {
        fail("user does not exist: $user") if not defined($id);
    }
}

sub assert_user_is_non_system {
    my $user = shift;
    my $id = egetpwnam($user);
    if( defined($id) ) {
        isnt(in_range($id,0), 1, "is not a system user: $user ($id)");
    } else {
        fail("user does not exist: $user") if not defined($id);
    }
}

sub assert_gid_does_not_exist {
    my $gid = shift;
    is(getgrgid($gid), undef, "gid does not exist: $gid");
}

sub assert_group_exists {
    my $group = shift;
    isnt(egetgrnam($group), undef, "group exists: $group");
}

sub assert_gid_exists {
    my $gid = shift;
    isnt(getgrgid($gid), undef, "gid exists: $gid");
}

sub assert_group_gid_exists {
    my ($group, $gid) = @_;
    ok(group_gid_exists($group, $gid), "group exists: $group ($gid)");
}

sub group_gid_exists {
    my ($group, $gid) = @_;

    isnt(egetgrnam($group), undef, "group exists: $group");
    my @group_info = egetgrnam($group);

    if (defined($group_info[2])) {
        return 1 if $group_info[2] == $gid;
    }

    return 0;
}

sub assert_group_membership_does_not_exist {
    my ($user, $group) = @_;
    ok(!group_membership_exists($user, $group), "group membership does not exist: $user in $group");
}

sub assert_group_membership_exists {
    my ($user, $group) = @_;
    ok(group_membership_exists($user, $group), "group membership exists: $user in $group");
}

sub group_membership_exists {
    my ($user, $group) = @_;

    my @user_info = egetpwnam($user);
    my @group_info = egetgrnam($group);

    if (defined($user_info[3]) && defined($group_info[2])) {
        return 1 if $user_info[3] == $group_info[2];
    }

    if (defined($group_info[3])) {
        foreach (split(/ /, $group_info[3])) {
            return 1 if $_ eq $user;
        }
    }

    return 0;
}

sub assert_primary_group_membership_exists {
    my ($user, $group) = @_;
    ok(primary_group_membership_exists($user, $group), "primary group membership exists: $user in $group");
}

sub primary_group_membership_exists {
    my ($user, $group) = @_;

    my @user_info = egetpwnam($user);
    my @group_info = egetgrnam($group);

    if (defined($user_info[3]) && defined($group_info[2])) {
        return 1 if $user_info[3] == $group_info[2];
    }

    return 0;
}

sub assert_supplementary_group_membership_exists {
    my ($user, $group) = @_;
    ok(supplementary_group_membership_exists($user, $group), "supplementary group membership exists: $user in $group");
}

sub assert_supplementary_group_membership_does_not_exist {
    my ($user, $group) = @_;
    ok(!supplementary_group_membership_exists($user, $group), "supplementary group membership does not exist: $user in $group");
}

sub supplementary_group_membership_exists {
    my ($user, $group) = @_;

    my @group_info = egetgrnam($group);

    if (defined($group_info[3])) {
        foreach (split(/ /, $group_info[3])) {
            return 1 if $_ eq $user;
        }
    }

    return 0;
}

sub assert_path_does_not_exist {
    my $path = encode('UTF-8', shift);
    ok(! -e $path, "path does not exist: $path");
}

sub assert_path_exists {
    my $path = shift;
    ok(-e $path, "path exists: $path");
}

sub assert_path_has_mode {
    my ($path, $mode, $orig_mode) = @_;
    my $real_mode;
    my $name = "path has mode: $path has mode $mode";
    $name .= " (requested mode $orig_mode)" if $orig_mode;

    my @info = stat($path);

    if (!@info) {
        fail($name);
        return;
    }

    $mode = sprintf('%04o', oct("0$mode") & 07777);
    $real_mode = sprintf('%04o', $info[2] & 07777);
    is($real_mode, $mode, $name);
}

sub assert_path_has_ownership {
    my ($path, $ownership) = @_;
    my $name = "path has ownership: $path is owned by $ownership";

    my @info = stat($path);

    if (!@info) {
        fail($name);
        return;
    }

    my $user = getpwuid($info[4]);
    my $group = getgrgid($info[5]);

    if (!defined($user) || !defined($group)) {
        fail($name);
        return;
    }

    is(sprintf('%s:%s', $user, $group), $ownership, $name);
}

sub assert_path_is_a_file {
    my $path = encode('UTF-8', shift);
    ok(-f $path, "path is a file: $path");
}

sub assert_path_is_a_directory {
    my $path = encode('UTF-8', shift);
    ok(-d $path, "path is a directory: $path");
}

sub assert_path_is_an_empty_directory {
    my $path = encode('UTF-8', shift);
    my $name = "path is an empty directory: $path";

    my $dh;
    if (!opendir($dh, $path)) {
        fail($name);
        return;
    }

    my @entries = readdir $dh;

    # Expect $path/. and $path/.. to count for two entries.
    is(scalar(@entries), 2, $name);
}

sub assert_user_does_not_exist {
    my $user = shift;
    is(egetpwnam($user), undef, "user does not exist: $user");
}

sub assert_user_exists {
    my $user = shift;
    isnt(egetpwnam($user), undef, "user exists: $user");
}

sub assert_uid_does_not_exist {
    my $uid = shift;
    is(getpwuid($uid), undef, "uid does not exist: $uid");
}

sub assert_uid_exists {
    my $uid = shift;
    isnt(getpwuid($uid), undef, "uid exists: $uid");
}

sub assert_user_uid_exists {
    my ($user, $uid) = @_;
    ok(user_uid_exists($user, $uid), "user exists: $user ($uid)");
}

sub user_uid_exists {
    my ($user, $uid) = @_;

    isnt(egetpwnam($user), undef, "user exists: $user");
    my @user_info = egetpwnam($user);

    if (defined($user_info[2])) {
        return 1 if $user_info[2] == $uid;
    }

    return 0;
}

sub assert_user_has_disabled_password {
    # this should be changed to check against the various ways of
    # checking an account: !, * in shadow, and expiry. It should change
    # to a two-argument variant that checks for certain kind of lock
    my $user = shift;
    my $name = "user has disabled password: $user";

    my $fh;
    if (!open($fh, '<', '/etc/shadow')) {
        fail($name);
        return;
    }

    while (<$fh>) {
        my @info = split(/:/, $_);

        if ($info[0] eq $user && $info[1] eq '!') {
            pass($name);
            return;
        }
    }

    fail($name);
}

sub assert_user_has_comment {
    my ($user, $comment) = @_;
    is((egetpwnam($user))[6], $comment, "user has comment: ~$user is $comment");
}

sub assert_dir_group_owner {
    my ($dir, $group) = @_;
    my $gid=(stat($dir))[5];
    is( (getgrgid($gid))[0], $group, "directory $dir has group :$group" );
}

sub assert_user_has_login_shell {
    my ($user, $shell) = @_;
    is((egetpwnam($user))[8], $shell, "user has login shell: $user runs $shell");
}

sub assert_user_has_uid {
    my ($user, $uid) = @_;
    if (egetpwnam($user)) {
        my @pwnam=egetpwnam($user);
        my $isuid=$pwnam[2];
        is(egetpwnam($user), $uid, "user has uid: uid of $user is $isuid (expected $uid)");
    } else {
        fail( "user has uid: user $user does not exist" );
    }
}

sub assert_group_has_gid {
    my ($group, $gid) = @_;
    if (egetgrnam($group)) {
        my @grnam=egetgrnam($group);
        my $isgid=$grnam[2];
        is(egetgrnam($group), $gid, "group has gid: gid of $group is $isgid (expected $gid)");
    } else {
        fail( "group has gid: group $group does not exist" );
    }
}

sub user_has_subids {
    my ($user, $fname) = @_;

    my $fh;
    if (!open($fh, '<', "/etc/$fname")) {
        fail( "user has subids: couldn't open /etc/$fname" );
        return;
    }

    while (<$fh>) {
        my @info = split(/:/, $_);
        if ($info[0] eq $user) {
            return 1;
        }
    }

    return 0;
}

sub assert_user_has_subids {
    my ($user, $fname, $invert) = @_;
    my $name = $invert
        ? "user doesn't have ${fname}s: $user"
        : "user has ${fname}s: $user";

    my $expected = $invert ? 0 : 1;

    is(user_has_subids($user, $fname), $expected, $name);
}

sub which {
    my ($progname, $nonfatal) = @_ ;
    for my $dir (split /:/, $ENV{"PATH"}) {
        if (-x "$dir/$progname" ) {
            return "$dir/$progname";
        }
    }
    dief(gtx("Could not find program named `%s' in \$PATH.\n"), $progname) unless ($nonfatal);
    return 0;
}

sub apply_config {
    my ($key, $val);
    my $config = '/etc/adduser.conf';
    open(CONF, '>', $config);
    while (@_) {
        $key = shift;
        $val = shift || 
            die "apply_config missing value for key $key";
        print CONF "$key"."="."$val"."\n";
    }
    close(CONF);
}

sub apply_config_hash {
    my $href = shift;
    my $config = '/etc/adduser.conf';
    open(CONF, '>', $config);
    foreach (keys %{$href}) {
        if ($href->{$_} ne '') {
            print CONF $_, "=", $href->{$_}, "\n";
        }
    }
    close(CONF);
}

sub assert_user_status {
    my ($username, $mask, $desc, $invert) = @_;

    # Determine inversion from description if it starts with 'NOT '
    if ($desc =~ /^NOT\s+(.*)/i) {
        die "Cannot set invert=1 if description starts with NOT" if $invert;
        $desc = $1;      # remove 'NOT ' prefix
        $invert = 1;     # automatically invert
    }

    $invert //= 0;       # default to positive assertion

    my $status = existing_user_status($username);
    my $ok = ($status & $mask) == $mask;
    $ok = !$ok if $invert;

    my $message = $invert
        ? "User '$username' is NOT $desc (status $status)"
        : "User '$username' $desc (status $status)";

    ok($ok, $message);
}

sub existing_user_status {
    my ($user_name,$user_uid) = @_;
    my $ret = EXISTING_NOT_FOUND;
        my (
        $egpwn_name, $egpwn_passwd, $egpwn_uid, $egpwn_gid, $egpwn_quota,
        $egpwn_comment, $egpwn_gcos, $egpwn_dir, $egpwn_shell, $egpwn_expire,
        $egpwn_rest
    ) = getpwnam($user_name);

    if (defined $egpwn_uid) {
        $ret |= EXISTING_FOUND;
        $ret |= EXISTING_ID_MISMATCH if (defined($user_uid) && $egpwn_uid != $user_uid);
        $ret |= EXISTING_SYSTEM if \
            ($egpwn_uid >= SYS_MIN && $egpwn_uid <= SYS_MAX);

        $ret |= EXISTING_NOLOGIN if ($egpwn_shell =~ /bin\/nologin/);
        $ret |= EXISTING_HAS_PASSWORD if
            (defined $egpwn_passwd && $egpwn_passwd ne '' && ($egpwn_passwd =~ s/^[!*]+//r ne ''));
        $ret |= EXISTING_LOCKED if
            (defined $egpwn_passwd && $egpwn_passwd =~ /^[!*]/);

        my $age = `chage -l $user_name`;
        if ($age =~ /Account expires\s*:\s*(.+)/i) {
            my $exp = $1;
            use POSIX qw(strftime);
            use Time::Local;
            if ($exp ne 'never') {
                my $expiry_epoch = eval { `date -d "$exp" +%s` };
                my $now = time;
                $ret |= EXISTING_EXPIRED if ($expiry_epoch < $now);
            }
        }
    } elsif ($user_uid && getpwuid($user_uid)) {
        $ret |= EXISTING_ID_MISMATCH;
    }
    return $ret;
}

sub existing_group_status {
    my ($group_name,$group_gid) = @_;
    my $gid;
    my $ret = EXISTING_NOT_FOUND;
    if ((undef,undef,$gid) = egetgrnam($group_name)) {
        $ret |= EXISTING_FOUND;
        $ret |= EXISTING_ID_MISMATCH if (defined($group_gid) && $gid != $group_gid);
        $ret |= EXISTING_SYSTEM if \
            ($gid >= SYS_MIN && $gid <= SYS_MAX);
    } elsif ($group_gid && getgrgid($group_gid)) {
        $ret |= EXISTING_ID_MISMATCH;
    }
    return $ret;
}

# those functions can be used as cleanup functions for AdduserTestCleanup

sub cleanup_tree {
    my ($path) = @_;
    return unless defined $path && length $path;

    remove_tree($path);
}

sub cleanup_user {
    my ($username) = @_;
    return unless defined $username && length $username;

    my $home_dir;

    # Look up passwd entry
    if (my @pw = getpwnam($username)) {
        $home_dir = $pw[7];  # in getpwnam: (name, passwd, uid, gid, quota, comment, gcos, dir, shell)
    }

    open(my $null, '>', '/dev/null') or die;
    open(STDOUT, '>&', $null);
    open(STDERR, '>&', $null);
    system('userdel', '-r', $username);
    system('groupdel', $username);
    close($null);

    remove_tree($home_dir) if $home_dir;
    remove_tree("/var/mail/$username");
    remove_tree("/var/spool/cron/crontabs/$username");
}


package AdduserTestsCommon::AdduserTestCleanup;

sub new {
    my ($class, $callback) = @_;
    bless {
        list     => [],
        callback => $callback,
        done     => 0,
    }, $class;
}

sub add {
    my ($self, @items) = @_;
    push @{ $self->{list} }, @items;
}

sub finalize {
    my ($self) = @_;
    return if $self->{done}++;

    my $cb = $self->{callback} or return;
    for my $item (@{ $self->{list} }) {
        eval { $cb->($item) };
        warn "cleanup failed for [$item]: $@" if $@;
    }
}

sub DESTROY {
    my ($self) = @_;

    # Safe fallback only
    return if ${^GLOBAL_PHASE} eq 'DESTRUCT';

    $self->finalize;
}


# example usage
# 
# use AdduserTestsCommon::AdduserTestCleanup;
# 
# sub cleanup_file {
#     my ($path) = @_;
#     unlink $path or warn "unlink $path failed: $!";
# }
# 
# my $cleanup = AdduserTestsCommon::AdduserTestCleanup->new(
#     sub {
#         my ($item) = @_;
#         cleanup_file($item);
#     }
# );
# 
# $cleanup->add(qw(
#     /tmp/adduser-test-1
#     /tmp/adduser-test-2
# ));
# 
# $cleanup->add(qw(
#     /tmp/adduser-test-3
# ));
#
# # later, at a convenient point
# $cleanup->finalize;
# 
# 
# # Leaving the block destroys $cleanup, triggering cleanup callbacks

1;

# vim: tabstop=4 shiftwidth=4 expandtab


package Debian::AdduserCommon 3.162;
use 5.36.0;
use utf8;

# Subroutines shared by the "adduser" and "deluser" utilities.
#
# Copyright (C) 2000-2004 Roland Bauerschmidt <rb@debian.org>
#               2004-2025 Marc Haber <mh+debian-packages@zugschlus.de>
#               2005-2009 Joerg Hoh <joerg@joerghoh.de>
#               2006-2008 Stephen Gran <sgran@debian.org>
#               2016 Nis Martensen <nis.martensen@web.de>
#               2016 Afif Elghraoui <afif@debian.org>
#               2021-2022 Jason Franklin <jason@oneway.dev>
#               2022 Matt Barry <matt@hazelmollusk.org>
#               2023 Guillem Jover <guillem@debian.org>
#
# Someo of the subroutines here are adopted from Debian's
# original "adduser" program.
#
#   Copyright (C) 1997-1999 Guy Maor <maor@debian.org>
#
#   Copyright (C) 1995 Ted Hajek <tedhajek@boombox.micro.umn.edu>
#                      Ian A. Murdock <imurdock@gnu.ai.mit.edu>
#
# License: GPL-2+

use parent qw(Exporter);

my $codeset;

use Debian::AdduserLock 3.162;
use Debian::AdduserLogging 3.162;
use Debian::AdduserRetvalues 3.162;
use Debian::AdduserStatefile 3.162;
BEGIN {
    if ( Debian::AdduserLock->VERSION != version->declare('3.162') ||
         Debian::AdduserLogging->VERSION != version->declare('3.162') ||
         Debian::AdduserRetvalues->VERSION != version->declare('3.162') ) {
           die "wrong module version in adduser, check your packaging or path";
    }
    local $ENV{PERL_DL_NONLAZY}=1;
    eval {
        require Encode;
        Encode->import(qw(encode decode));
    };
    if ($@) {
        *encode = sub { return $_[1]; };
        *decode = sub { return $_[1]; };
    }
    $codeset="US-ASCII";
    eval {
        require I18N::Langinfo;
        I18N::Langinfo->import(qw(langinfo CODESET YESEXPR NOEXPR));
        $codeset = I18N::Langinfo->CODESET;
    };
    if ($@) {
        *langinfo = sub { return shift; };
        *YESEXPR  = sub { "^[yY]" };
        *NOEXPR   = sub { "^[nN]" };
    }
}

use vars qw(@EXPORT $VAR1);
my $charset = langinfo($codeset);

BEGIN {
    local $ENV{PERL_DL_NONLAZY}=1;
    eval {
        require Locale::gettext;
        Locale::gettext->import(qw(gettext textdomain LC_MESSAGES));
    };
    if ($@) {
        *gettext = sub { shift };
        *textdomain = sub { "" };
        *LC_MESSAGES = sub { 5 };
    } else {
        Locale::gettext::textdomain("adduser");
    }
}

my $lockfile;
my $lockfile_path = '/run/adduser';

use constant {
    filenamere => qr/[-_\.+!\$%&()\]\[;0-9a-zA-Z]+/,
    simplefilenamere => qr/[-_\.0-9a-zA-Z]+/,
    pathre => qr/[- \p{Graph}_\.+!\$%&()\]\[;0-9a-zA-Z\/{}>*'@]+/,
    simplepathre => qr/[-_\$\.0-9a-zA-Z\/]+/,
    commentre => qr/[-"_\.+!\$%&()\]\[;\/'’ A-Za-z0-9ß\x{a1}-\x{ac}\x{ae}-\x{ff}\p{L}\p{Nd}\p{Zs}]*/,
    numberre => qr/[0-9]+/,
    namere => qr/^([^-+~:,\s\/][^:,\s\/]*)$/aa,
    anynamere => qr/^([^-+~:,\s\/][^:,\s\/]*)$/aa,
    def_name_regex => qr/^[a-zA-Z][a-zA-Z0-9_-]*\$?$/aa,
    def_sys_name_regex => qr/^[a-zA-Z_][a-zA-Z0-9_-]*\$?$/aa,
    def_ieee_name_regex => qr/^[a-zA-Z0-9_.][a-zA-Z0-9_.-]*\$?$/aa,
    def_min_regex => qr(^[^-+~:,\s/][^:,\s/]*$)aa,
};

# constants used in existing_*_status
use constant {
    EXISTING_NOT_FOUND => 0,
    EXISTING_FOUND => 1,
    EXISTING_SYSTEM => 2,
    EXISTING_ID_MISMATCH => 4,
    EXISTING_LOCKED => 8,
    EXISTING_HAS_PASSWORD => 16,
    EXISTING_EXPIRED => 32,
    EXISTING_NOLOGIN => 64,
};

use constant {
    STDOUTDEFLEVEL => "warn",
    STDERRDEFLEVEL => "warn",
    LOGMSGDEFLEVEL => "info",
};

@EXPORT = (
    'get_group_members',
    'read_config',
    'read_pool',
    'systemcall_useradd',
    'systemcall',
    'systemcall_or_warn',
    'systemcall_silent',
    'systemcall_silent_error',
    'acquire_lock',
    'release_lock',
    'sanitize_string',
    'egetgrnam',
    'egetpwnam',
    'which',
    "filenamere",
    "simplefilenamere",
    "pathre",
    "simplepathre",
    "commentre",
    "numberre",
    'namere',
    'anynamere',
    'def_name_regex',
    'def_sys_name_regex',
    'def_ieee_name_regex',
    'def_min_regex',
    'EXISTING_NOT_FOUND',
    'EXISTING_FOUND',
    'EXISTING_SYSTEM',
    'EXISTING_ID_MISMATCH',
    'EXISTING_LOCKED',
    'EXISTING_HAS_PASSWORD',
    'EXISTING_EXPIRED',
    'EXISTING_NOLOGIN',
    'STDOUTDEFLEVEL',
    'STDERRDEFLEVEL',
    'LOGMSGDEFLEVEL',
    'existing_user_status',
    'existing_group_status',
    'range_intersection',
    'highest_used_id',
    'id_floor',
    'id_floor_uidgid',
    'id_counter_keys',
    'record_id_used',
    'used_ids',
    'contiguous_used_id',
    'reset_3_160_stale_id_counters',
    'first_avail_uid',
    'first_avail_gid',
    'first_avail_uid_gid',
);

sub sanitize_string {
    my ($input, $pattern, $replace) = @_;
    return unless defined $input;

    $pattern //= '[a-zA-Z0-9 _]+';
    $replace //= 0;

    log_trace("sanitize_string %s against %s (replace=%s)", $input, $pattern, $replace);

    # Full match check
    if ($input =~ /^($pattern)\z/) {
        log_trace("sanitize_string returning %s", $1);
        return $1;  # Untainted
    }
    elsif ($replace) {
        # Replace disallowed substrings with underscores
        my $safe = '';
        my $pos = 0;

        while ($input =~ /$pattern/g) {
            my $start = $-[0];  # start of match
            my $end   = $+[0];  # end of match
            # fill in underscores for skipped portion
            $safe .= '_' x ($start - $pos) if $start > $pos;
            # append allowed portion
            $safe .= substr($input, $start, $end - $start);
            $pos = $end;
        }

        # any trailing disallowed chars
        $safe .= '_' x (length($input) - $pos) if $pos < length($input);

        log_trace("sanitize_string replaced invalid chars, returning %s", $safe);
        return $safe;
    }
    else {
        log_fatal( mtx("Invalid characters in '%s'."), $input );
        exit( RET_INVALID_CHARS_IN_INPUT );
    }
}

# range_intersection: given two closed integer ranges [min1,max1] and
# [min2,max2], return the closed range that is their intersection, as
# (floor, ceiling). The floor is the higher of the two starts, the
# ceiling is the lower of the two ends. If the ranges do not overlap,
# floor > ceiling is returned; callers must check for this themselves
# (callers in adduser pass the result straight to first_avail_uid_gid,
# whose scan loop naturally returns -1 when min > max).
# parameters:
#   min1, max1: first range
#   min2, max2: second range
# return values:
#   (floor, ceiling) of the intersection
sub range_intersection {
    my ($min1, $max1, $min2, $max2) = @_;
    my $floor   = ($min1 > $min2) ? $min1 : $min2;
    my $ceiling = ($max1 < $max2) ? $max1 : $max2;
    return ($floor, $ceiling);
}

# highest_used_id: return the highest id in use within a range, looking
#     at both users and groups
# parameters:
#   min, max: the range
# return values:
#   the highest id in use, or undef if no id of the range is in use
sub highest_used_id {
    my ($min, $max) = @_;
    my $highest;

    setpwent();
    while (my @pw = getpwent()) {
        my $id = $pw[2];
        next if ($id < $min || $id > $max);
        $highest = $id if (!defined($highest) || $id > $highest);
    }
    endpwent();

    setgrent();
    while (my @gr = getgrent()) {
        my $id = $gr[2];
        next if ($id < $min || $id > $max);
        $highest = $id if (!defined($highest) || $id > $highest);
    }
    endgrent();

    return $highest;
}

my %id_floor_warned;

# id_floor: raise the lower bound of an id range so that ids which have
#     already been handed out by adduser are not handed out again
# parameters:
#   min, max: the range from the configuration
#   key: the state file key holding the counter for this range
#   config: reference to the configuration hash
# return values:
#   the lower bound to actually use
sub id_floor {
    my ($min, $max, $key, $config) = @_;

    return $min if (!defined($key));
    return $min if (($config->{"reuse_ids"} // "no") =~ /yes/i);

    my $last = get_global_value($key);
    if (defined(state_errstr())) {
        log_fatal( mtx("Cannot read the id counters: %s"), state_errstr() );
        exit( RET_FILE_ERROR );
    }

    if (!defined($last)) {
        # no counter yet: this is the first time on this system
        if (($config->{"id_counter_init"} // "first_free") eq "highest") {
            my $highest = highest_used_id($min, $max);
            $last = $highest if (defined($highest));
        }
        return $min if (!defined($last));
    }

    my $floor = ($last + 1 > $min) ? $last + 1 : $min;
    log_trace("id_floor: counter %s is %s, range %s-%s starts at %s",
        $key, $last, $min, $max, $floor);

    if (!$id_floor_warned{$key}) {
        # uid and gid floors are raised separately, warn only once
        $id_floor_warned{$key} = 1;
        if ($floor > $max) {
            log_warn(mtx("All ids up to %d have already been assigned and REUSE_IDS is set to no."),
                $last);
        } elsif (($max - $floor + 1) <= (($max - $min + 1) / 10)) {
            log_warn(mtx("Only %d ids are left in the range %d-%d with REUSE_IDS set to no."),
                $max - $floor + 1, $min, $max);
        }
    }

    return $floor;
}

# id_counter_keys: name the state file counters that belong to the
#     configured uid and gid ranges
# If the uid range and the gid range are the same (which is the default),
# uids and gids come from one pool and share one counter, so that an id
# handed out as a gid is not handed out again as a uid. If the ranges
# differ, an id of one range says nothing about the other: a gid in the
# gid range could be above the whole uid range and would make the uid
# range look exhausted. Then each of them has its own counter.
# parameters:
#   config: reference to the configuration hash
#   system: true for the system uid/gid ranges
# return values:
#   (uid counter key, gid counter key)
sub id_counter_keys {
    my ($config, $system) = @_;
    my $p = $system ? 'system_' : '';
    my $same = 1;
    foreach my $b ('first', 'last') {
        $same = 0 if (($config->{"${b}_${p}uid"} // '') ne ($config->{"${b}_${p}gid"} // ''));
    }
    return $system ? ('last_sys_id', 'last_sys_id') : ('last_id', 'last_id') if ($same);
    return $system ? ('last_sys_uid', 'last_sys_gid') : ('last_uid', 'last_gid');
}

# id_floor_uidgid: the range in which a uid and a gid that have to be
#     identical can be searched, with the counters of both applied
# parameters:
#   first_uid, last_uid: the uid range
#   first_gid, last_gid: the gid range
#   uid_key, gid_key: the counters, see id_counter_keys; undef if the
#     range was forced by the admin
#   config: reference to the configuration hash
# return values:
#   (first, last) of the intersection of the two ranges
sub id_floor_uidgid {
    my ($first_uid, $last_uid, $first_gid, $last_gid, $uid_key, $gid_key, $config) = @_;
    $first_uid = id_floor($first_uid, $last_uid, $uid_key, $config);
    $first_gid = id_floor($first_gid, $last_gid, $gid_key, $config);
    return range_intersection($first_uid, $last_uid, $first_gid, $last_gid);
}

# record_id_used: remember the highest id handed out by adduser in a range
# parameters:
#   id: the id that has just been assigned
#   key: the state file key holding the counter for this range
#   config: reference to the configuration hash
# return values:
#   none
my %id_record_failed;
sub record_id_used {
    my ($id, $key, $config) = @_;

    return if (!defined($key));

    return if (($config->{"reuse_ids"} // "no") =~ /yes/i);

    # The id is already in use at this point. Failing to remember it must
    # not abort the run and leave the account half set up.
    my $last = get_global_value($key);
    my $error = state_errstr();
    if (!defined($error) && $id > ($last // -1)) {
        log_trace("record_id_used: setting counter %s to %s", $key, $id);
        set_global_value($key, $id) or $error = state_errstr();
    }

    if (defined($error) && !$id_record_failed{"$key:$id"}++) {
        log_err( mtx("Could not record id %s as used: %s. It may be assigned again after the account has been removed."),
                 $id, $error );
    }
}

# used_ids: collect the ids that are in use on this system
# parameters:
#   none
# return values:
#   references to two hashes, one with the uids and one with the gids
#   that are in use, each id being a key with the value 1
sub used_ids {
    my (%uids, %gids);

    setpwent();
    while (my @pw = getpwent()) {
        $uids{$pw[2]} = 1;
    }
    endpwent();

    setgrent();
    while (my @gr = getgrent()) {
        $gids{$gr[2]} = 1;
    }
    endgrent();

    return (\%uids, \%gids);
}

# contiguous_used_id: find the end of the unbroken run of ids in use
#     that starts at the beginning of a range
# parameters:
#   min, max: the range
#   used: reference to a hash that has the ids in use as keys
# return values:
#   the highest id of the run, or undef if min itself is not in use
sub contiguous_used_id {
    my ($min, $max, $used) = @_;

    return undef if (!$used->{$min});
    my $id = $min;
    $id++ while ($id < $max && $used->{$id + 1});
    return $id;
}

# reset_3_160_stale_id_counters: repair id counters that sit at the end of
#     their range, which makes adduser believe that the range is used up.
#
#     THIS EXISTS ONLY TO REPAIR THE DAMAGE OF THE ADDUSER 3.160 BUG and is
#     only called from the postinst script when upgrading from 3.160. It can
#     be removed, together with its test and the postinst snippet, as soon
#     as an upgrade from 3.160 is no longer possible.
#
#     adduser 3.160 recorded an id as used even if it was taken over from
#     the gid of the --ingroup group instead of coming out of the counter,
#     so a group with gid 999 moved the counter of the system range to the
#     end of the range. Such a counter is set to the end of the unbroken
#     run of ids in use that starts at the beginning of the range, or
#     removed if the first id of the range is not in use. The ids of
#     users that have been deleted from behind that run can be handed out
#     again, as they could before the counter existed.
# parameters:
#   config: reference to the configuration hash
#   uids, gids: references to hashes with the ids in use, as returned by
#     used_ids. Those are collected from the system if not given.
# return values:
#   the number of counters that have been changed, undef on failure
sub _reset_failed {
    log_err( mtx("Cannot check the id counters: %s"), state_errstr() );
    return undef;
}

sub reset_3_160_stale_id_counters {
    my ($config, $uids, $gids) = @_;
    my $changed = 0;

    ($uids, $gids) = used_ids() if (!defined($uids) || !defined($gids));

    foreach my $system (0, 1) {
        my $p = $system ? 'system_' : '';
        my ($ukey, $gkey) = id_counter_keys($config, $system);

        # one counter for uids and gids if both ranges are identical
        my @counters = ($ukey eq $gkey)
            ? ([$ukey, $config->{"first_${p}uid"}, $config->{"last_${p}uid"}, $uids, $gids])
            : ([$ukey, $config->{"first_${p}uid"}, $config->{"last_${p}uid"}, $uids],
               [$gkey, $config->{"first_${p}gid"}, $config->{"last_${p}gid"}, $gids]);

        foreach my $c (@counters) {
            my ($key, $min, $max, @maps) = @$c;
            next if (!defined($min) || !defined($max));

            my $last = get_global_value($key);
            return _reset_failed() if (defined(state_errstr()));
            next if (!defined($last) || $last < $max);

            my %used = map { $_ => 1 } map { keys %$_ } @maps;
            my $new = contiguous_used_id($min, $max, \%used);

            if (!defined($new)) {
                log_info(mtx("Removing the id counter %s, which was %s, as the first id %s of its range is not in use."),
                    $key, $last, $min);
                set_global_value($key, undef)
                    or return _reset_failed();
                $changed++;
            } elsif ($new < $last) {
                log_info(mtx("Resetting the id counter %s from %s to %s."),
                    $key, $last, $new);
                set_global_value($key, $new)
                    or return _reset_failed();
                $changed++;
            }
        }
    }
    return $changed;
}

# first_avail_uid: return the first available uid in given range
# parameters:
#   min, max: the range
#   pool_id: user id suggested from pool
#   preferred: an id to try first, if it falls in [min,max] and is
#     actually free (checked the same way as every id in the range
#     scan, i.e. honoring the reserved uid pool). Used by --ingroup:
#     if the group's GID is also free as a UID, prefer it, instead
#     of always taking the lowest free UID in range regardless of
#     whether it happens to differ from the GID.
#   reserved_uid_pool: hashref of ids reserved by other pending
#     UID_POOL entries, keyed by id. May be undef or omitted, which
#     is treated the same as an empty hashref.
#   floor: optional lower bound for the scan of the range, as raised
#     by id_floor() when REUSE_IDS=no. It does NOT apply to the
#     preferred id: the GID of an existing group is already in use
#     as a GID, so using it as UID too does not hand out an id that
#     the counter has not yet passed. If omitted, min is used.
# return values:
#   -1 if no free uid is available
#  otherwise the choosen uid
sub first_avail_uid {
    my ($min, $max, $pool_id, $preferred, $reserved_uid_pool, $floor) = @_;
    $reserved_uid_pool //= {};
    $floor = $min if (!defined($floor) || $floor < $min);
    if (defined ($pool_id)) {
        return $pool_id if (!defined(getpwuid($pool_id)));
        return -1;
    }
    if (defined($preferred) && $preferred >= $min && $preferred <= $max
        && !exists($reserved_uid_pool->{$preferred}) && !defined(getpwuid($preferred))) {
        log_trace( "first_avail_uid: preferred id %d is free, using it", $preferred );
        return $preferred;
    }
    log_info( mtx("Selecting UID from range %d to %d ...\n"),$floor,$max);

    my $t = $floor;
    while ($t <= $max) {
       return $t if (!exists($reserved_uid_pool->{$t}) and !defined(getpwuid($t)));
       $t++;
    }
    return -1; # nothing available
}

# first_avail_gid: return the first available gid in given range
# parameters:
#   min, max: the range
#   pool_id: group id suggested from pool
#   reserved_gid_pool: hashref of ids reserved by other pending
#     GID_POOL entries, keyed by id. May be undef or omitted, which
#     is treated the same as an empty hashref.
# return values:
#   -1 if no free gid is available
#   otherwise the choosen gid
sub first_avail_gid {
    my ($min, $max, $pool_id, $reserved_gid_pool) = @_;
    $reserved_gid_pool //= {};
    if (defined ($pool_id)) {
        return $pool_id if (!defined(getgrgid($pool_id)));
        return -1;
    }
    log_info( mtx("Selecting GID from range %d to %d ..."),$min,$max);

    my $t = $min;
    while ($t <= $max) {
       return $t if (!exists($reserved_gid_pool->{$t}) and !defined(getgrgid($t)));
       $t++;
    }
    return -1; # nothing available
}

# first_avail_uid_gid: return the first available id in given range
#     that is both available as uid and gid
# parameters:
#   min, max: the range
#   pool_id: user id suggested from pool
#   reserved_uid_pool, reserved_gid_pool: hashrefs of ids reserved by
#     other pending UID_POOL/GID_POOL entries, keyed by id. May be
#     undef or omitted, which is treated the same as an empty hashref.
# return values:
#   -1 if no free id is available
#   otherwise the choosen id
sub first_avail_uid_gid {
    my ($min, $max, $pool_id, $reserved_uid_pool, $reserved_gid_pool) = @_;
    $reserved_uid_pool //= {};
    $reserved_gid_pool //= {};
    if (defined ($pool_id)) {
        return $pool_id if (!defined(getgrgid($pool_id)));
        return -1;
    }
    log_info( mtx("Selecting UID/GID from range %d to %d ..."), $min, $max );

    my $t = $min;
    while ($t <= $max) {
       return $t if (!exists($reserved_uid_pool->{$t}) && !exists($reserved_gid_pool->{$t}) &&
                     !defined(getgrgid($t)) && !defined(getpwuid($t)));
       $t++;
    }
    return -1; # nothing available
}


sub egetgrnam {
    my ($name) = @_;
    log_trace("egetgrnam called with %s", $name);
    $name = encode($charset, $name);
    return getgrnam($name);
}

sub egetpwnam {
    my ($name) = @_;
    log_trace("egetpwnam called with %s", $name);
    $name = encode($charset, $name);
    return getpwnam($name);
}

# parse the configuration file
# parameters:
#  -- filename of the configuration file
#  -- a hash for the configuration data
sub read_configfile {
    my $conf_file = shift;
    my %config = @_;
    my ($var, $lcvar, $val);

    $conf_file = sanitize_string( $conf_file, simplepathre );
    if (! -f $conf_file) {
        log_warn( mtx("`%s' does not exist. Using defaults."), $conf_file );
        return;
    }

    my $conffh;
    unless( open ($conffh, q{<}, $conf_file) ) {
       log_fatal( mtx("Cannot open configuration file %s: `%s'\n"), $conf_file, $! );
       exit( RET_CONFFILE );
    }
    while (<$conffh>) {
        chomp;
        $_ = decode($charset, $_);
        next if /^#/ || /^\s*$/;

        log_trace("read from config file: %s", $_);
        if ((($var, $val) = m/^\s*([_a-zA-Z0-9]+)\s*=\s*([-a-zA-Z0-9_\/\.^\$\]\[*?+\|@\\^":\)\(~,\s]*)/) != 2) {
            log_warn( mtx("Couldn't parse `%s', line %d."), $conf_file, $. );
            next;
        }
        $lcvar = lc $var;
        if (!exists($config{$lcvar})) {
            log_warn( mtx("Unknown variable `%s' at `%s', line %d."), $var, $conf_file, $. );
            next;
        }

        log_trace("lcvar, val: %s, %s", $lcvar, $val);
        if( $lcvar =~ /^(first|last).*_[ug]id$/ ) {
            $val = sanitize_string( $val, qr/[0-9]*/ );
        }

        $val =~ s/^"(.*)"$/$1/;
        $val =~ s/^'(.*)'$/$1/;

        log_debug("importing config value for %s: %s", $lcvar, $val);
        $config{$lcvar} = $val;
    }

    close $conffh || die "$!";
    return %config;
}

# read names and IDs from a pool file
# parameters:
#  -- filename of the pool file, or directory containing files
#  -- a hash for the pool data
sub read_pool {
    my ($pool_file, $type, $poolref) = @_;
    my ($name, $id, $comment, $home, $shell, $rest);
    my %ids = ();
    my %new;

    $pool_file = decode($charset, $pool_file);
    $pool_file =~ s{/?$}{};
    if (-d $pool_file) {
        my $dir;
        unless( opendir( $dir, $pool_file) ) {
            log_fatal( mtx("Cannot read directory `%s'"), $pool_file );
            exit( RET_POOLFILE );
        }
        my @files = readdir ($dir);
        closedir ($dir);
        foreach (sort @files) {
            next if (/^\./);
            next if (!/\.conf$/);
            my $file = "$pool_file/$_";
            next if (! -f $file);
            read_pool ($file, $type, $poolref);
        }
        return;
    }
    if (! -f $pool_file) {
        log_warn( mtx("`%s' does not exist."), $pool_file );
        return;
    }
    my $pool;
    unless( open( $pool, q{<}, $pool_file) ) {
        log_fatal( mtx("Cannot open pool file %s: `%s'"), $pool_file, $!);
        exit( RET_POOLFILE );
    }
    while (<$pool>) {
        chomp;
        $_ = decode($charset, $_);
        next if /^#/ || /^\s*$/;

        my $new;

        if ($type eq "uid") {
            ($name, $id, $comment, $home, $shell, $rest) = split (/:/);
            if (!$name || $name !~ /^([_a-zA-Z0-9-]+)$/ ||
                !defined($id) || $id !~ /^(\d+)$/) {
                    log_warn( mtx("Couldn't parse uid line `%s', line %d."), $pool_file, $.);
                next;
            }
            if( defined $name ) {
                $name = sanitize_string($name, namere);
            }
            if( defined $id ) {
                $id = sanitize_string($id, numberre);
            }
            if( defined $comment ) {
                $comment = sanitize_string($comment, commentre);
            }
            if( defined $home ) {
                $home = sanitize_string($home, simplepathre);
            }
            if( defined $shell ) {
                $shell = sanitize_string($shell, simplepathre);
            }
            $new = {
                'id' => $id,
                'comment' => $comment,
                'home' => $home,
                'shell' => $shell
            };
        } elsif ($type eq "gid") {
            ($name, $id, $rest) = split (/:/);
            if (!$name || $name !~ /^([_a-zA-Z0-9-]+)$/ ||
                !defined($id) || $id !~ /^(\d+)$/) {
                    log_warn( mtx("Couldn't parse gid line `%s', line %d."), $pool_file, $. );
                next;
            }
            if( defined $name ) {
                $name = sanitize_string($name, namere);
            }
            if( defined $id ) {
                $id = sanitize_string($id, numberre);
            }
            $new = {
                'id' => $id,
            };
        } else {
            log_fatal( mtx("Illegal pool type `%s' reading `%s'."), $type, $pool_file );
            exit( RET_POOLFILE_FORMAT );
        }
        if (defined($poolref->{$name})) {
            log_fatal( mtx("Duplicate name `%s' at `%s', line %d."), $name, $pool_file, $. );
            exit( RET_POOLFILE_FORMAT );
        }
        if (defined($ids{$id})) {
            log_fatal( mtx("Duplicate ID `%s' at `%s', line %d."), $id, $pool_file, $. );
            exit( RET_POOLFILE_FORMAT );
        }

        $poolref->{$name} = $new;
    }

    close $pool || die "$!";
}

sub get_group_members {
    my $group = shift;

    my @members;

    foreach my $member (split(/ /, (egetgrnam($group))[3])) {
        push(@members, $member) if defined(egetpwnam($member));
    }

    return @members;
}

sub systemcall_useradd {
    my $name_check_level = shift;
    my $command = join(' ', @_);
    my $ret;
    log_debug( "executing systemcall_useradd (%s): %s", $name_check_level, $command );
    $ret = system(@_);
    if ($ret != 0) {
        my $exitcode = $ret>>8;
        if ($exitcode != 0) {
            if ($exitcode == 19 ) {
                # we should never get here. It is our expectation that we catch
                # an invalid user name before useradd gets to reject it. So
                # we consider getting here a bug in our regexps. We can safely
                # bomb out here.
                if( $name_check_level == 2 ) {
                    log_warn( mtx("`%s' refused the given user name, but --allow-all-names is given. Continuing."), $command );
                    return( RET_INVALID_NAME_FROM_USERADD );
                } else {
                    log_err( mtx("`%s' refused the given user name. This is a bug in adduser. Please file a bug report."), $command );
                    exit( RET_INVALID_NAME_FROM_USERADD ); 
                };
            } else {
                log_fatal( mtx("`%s' returned error code %d. Exiting."), $command, $exitcode );
                exit( RET_SYSTEMCALL_ERROR );
            }
        }
        log_fatal( mtx("`%s' exited from signal %d. Exiting."), $command, $ret&127 );
        exit( RET_SYSTEMCALL_SIGNAL );
    }
    return 0;
}

sub systemcall {
    my $command = join(' ', @_);
    log_debug( "executing systemcall: %s", $command );
    if (system(@_)) {
        if ($?>>8) {
            log_fatal( mtx("`%s' returned error code %d. Exiting."), $command, $?>>8 );
            exit( RET_SYSTEMCALL_ERROR );
        }
        log_fatal( mtx("`%s' exited from signal %d. Exiting."), $command, $?&127 );
        exit( RET_SYSTEMCALL_SIGNAL );
    }
}

sub systemcall_or_warn {
    my $command = join(' ', @_);
    log_debug( "executing systemcall_or_warn: %s", $command );
    system(@_);
    my $ret = $?;

    if ($ret == -1) {
        log_warn( mtx("`%s' failed to execute. %s. Continuing."), $command, $! );
    } elsif ($? & 127) {
        log_warn( mtx("`%s' killed by signal %d. Continuing."), $command, ($ret & 127) );
    } elsif ($? >> 8) {
        log_warn( mtx("`%s' failed with status %d. Continuing."), $command, ($ret >> 8) );
    }

    return $ret;
}

sub systemcall_silent {
    my $command = join(' ', @_);
    log_debug( "executing systemcall_silent: %s", $command );
    my $pid = fork();

    if( !defined($pid) ) {
        return -1;
    }

    if ($pid) {
        wait;
        return $?;
    }

    open(STDOUT, '>>', '/dev/null');
    open(STDERR, '>>', '/dev/null');

    # TODO: report exec() failure to parent
    exec(@_) or exit(1);
}

sub systemcall_silent_error {
    my $command = join(' ', @_);
    log_debug( "executing systemcall_silent_error: %s", $command );
    my $output = `$command >/dev/null 2>&1`;
    return $?;
}

sub which {
    my ($progname, $nonfatal) = @_ ;
    for my $dir (split /:/, $ENV{"PATH"}) {
        if (-x "$dir/$progname" ) {
            return sanitize_string( "$dir/$progname", simplepathre );
        }
    }
    unless( $nonfatal ) {
        log_fatal( mtx("Could not find program named `%s' in \$PATH."), $progname );
        exit( RET_EXEC_NOT_FOUND );
    }
    return undef;
}


# preseed the configuration variables
# then read the config file /etc/adduser and overwrite the data hardcoded here
# we cannot give defaults for users_gid and users_group here since this will
# probably lead to double defined users_gid and users_group.
sub read_config {
    my @configfiles = @_;

    # Initialize configuration with defaults
    my %config = (
        system           => 0,
        only_if_empty    => 0,
        remove_home      => 0,
        home             => "",
        remove_all_files => 0,
        backup           => 0,
        backup_to        => ".",
        dshell           => "/bin/bash",
        first_system_uid => 100,
        last_system_uid  => 999,
        first_uid        => 1000,
        last_uid         => 59999,
        first_system_gid => 100,
        last_system_gid  => 999,
        first_gid        => 1000,
        last_gid         => 59999,
        dhome            => "/home",
        skel             => "/etc/skel",
        usergroups       => "yes",
        users_gid        => undef,
        users_group      => undef,
        dir_mode         => "0700",
        sys_dir_mode     => "0755",
        no_del_paths     => "^/bin\$ ^/boot\$ ^/dev\$ ^/etc\$ ^/initrd ^/lib ^/lost+found\$ ^/media\$ ^/mnt\$ ^/opt\$ ^/proc\$ ^/root\$ ^/run\$ ^/sbin\$ ^/srv\$ ^/sys\$ ^/tmp\$ ^/usr\$ ^/var\$ ^/vmlinu",
        name_regex       => def_name_regex,
        sys_name_regex   => def_sys_name_regex,
        sys_delete_action => "delete",
        exclude_fstypes  => "(proc|sysfs|usbfs|devpts|devtmpfs|devfs|afs)",
        skel_ignore_regex => "\.(dpkg|ucf)-(old|new|dist)\$",
        extra_groups     => "users",
        add_extra_groups => 0,
        uid_pool         => "",
        gid_pool         => "",
        reserve_uid_pool => "yes",
        reuse_ids        => "no",
        id_counter_init  => "first_free",
        reserve_gid_pool => "yes",
        loggerparms      => "",
        stdoutmsglevel   => "warn",
        stderrmsglevel   => "warn",
        logmsglevel      => "info",
    );

    # Read configuration files, overriding defaults
    foreach my $e (@configfiles) {
        my $configfile = sanitize_string($e, simplepathre);
        log_debug("read configuration file %s\n", $configfile);
        %config = read_configfile($configfile, %config);
    }

    $config{'dir_mode'} = check_octal($config{'dir_mode'}, '0700');
    $config{'sys_dir_mode'} = check_octal($config{'sys_dir_mode'}, '0755');

    return %config;
}

sub check_octal {
    my ($value, $default) = @_;

    # A valid octal is 0-7 digits only, optionally with leading zero
    if (defined $value && $value =~ /\A[0-7]+\z/) {
        return $value;
    } else {
        return $default;
    }
}


sub acquire_lock {
    # Drop a lock we still hold from an earlier acquire_lock first, as
    # reopening the handle always did.
    undef $lockfile;
    $lockfile = lock_file($lockfile_path);
}

sub release_lock {
    my $nonfatal = shift || 0;
    return if ($nonfatal && !$lockfile);
    unless( $lockfile ) {
        log_fatal( mtx("could not find lock file!") );
        exit( RET_LOCKFILE );
    }
    unlock_file($lockfile, $lockfile_path, $nonfatal);
}

END {
    release_lock(1);
}

# existing_user_status: check if there is already a user present
# on the system which satisfies the requirements
# parameter:
#   new_name: the name of the user to check
#   new_uid : the UID of the user
# return value:
#   bitwise combination of the EXISTING_ constants
sub existing_user_status {
    my ($config, $user_name,$user_uid) = @_;
    my $ret = EXISTING_NOT_FOUND;
    log_trace( "existing_user_status called with user_name %s, user_uid %s, first_system_uid %s, last_system_uid %s", $user_name, $user_uid, $config->{"first_system_uid"}, $config->{"last_system_uid"} );

    # collect user data
    my (
        $egpwn_name, $egpwn_passwd, $egpwn_uid, $egpwn_gid, $egpwn_quota,
        $egpwn_comment, $egpwn_gcos, $egpwn_dir, $egpwn_shell, $egpwn_expire,
        $egpwn_rest
    ) = egetpwnam($user_name);
    my $shadow_line = `getent shadow $user_name`;
    chomp $shadow_line;
    my @shadow_fields = split /:/, $shadow_line;
    if (defined $egpwn_uid) {
        # user with the name exists
        log_trace( "egetpwnam(%s) returns %s, %s, %s, %s", $user_name, $egpwn_passwd, $egpwn_uid, $egpwn_dir, $egpwn_shell );
        $ret |= EXISTING_FOUND;
        $ret |= EXISTING_ID_MISMATCH if (defined($user_uid) && $egpwn_uid != $user_uid);
        $ret |= EXISTING_SYSTEM if
            (($egpwn_uid >= $config->{"first_system_uid"}) && ($egpwn_uid <= $config->{"last_system_uid"}));
        $ret |= EXISTING_HAS_PASSWORD if
            (defined $egpwn_passwd && $egpwn_passwd ne '' && ($egpwn_passwd =~ s/^[!*]+//r ne ''));

        my $password_field = $shadow_fields[1] // '';
        if ($password_field =~ /^[!*]/) {
            my $locked = get_state_value($user_name, "locked");
            if (defined(state_errstr())) {
                log_fatal( mtx("Cannot read the lock record of user `%s': %s"), $user_name, state_errstr() );
                exit( RET_FILE_ERROR );
            }
            $ret |= EXISTING_LOCKED if ($locked // "") eq "1";
        }

        $ret |= EXISTING_NOLOGIN if ($egpwn_shell =~ /bin\/nologin/);

        my $acct_exp = $shadow_fields[7] // '';
        if ($acct_exp && $acct_exp > 0) {
            my $today_days = int(time / 86400);
            $ret |= EXISTING_EXPIRED if $acct_exp < $today_days;
        }

    } elsif (defined($user_uid) && getpwuid($user_uid)) {
        # user with the uid exists
        $ret |= EXISTING_ID_MISMATCH;
    }
    log_trace( "existing_user_status( %s, %s ) returns %s (%s)", $user_name, $user_uid, $ret, existing_value_desc($ret) );
    return $ret;
}

# existing_group_status: check if there is already a group which satisfies the requirements
# parameter:
#   new_name: the name of the group
#   new_gid : the GID of the group
# return value:
#   bitwise combination of these constants:
#       EXISTING_NOT_FOUND => 0
#       EXISTING_FOUND => 1
#       EXISTING_SYSTEM => 2
#       EXISTING_ID_MISMATCH => 4
sub existing_group_status {
    my ($config, $new_name,$new_gid) = @_;
    my ($gid);
    my $ret = EXISTING_NOT_FOUND;
    log_trace( "existing_group_status called with new_name %s, new_gid %s", $new_name, $new_gid );
    if ((undef,undef,$gid) = egetgrnam($new_name)) {
        # group with the name exists
        log_trace("egetgrnam %s returned successfully, gid = %s", $new_name, $gid);
        $ret |= EXISTING_FOUND;
        $ret |= EXISTING_ID_MISMATCH if (defined($new_gid) && $gid != $new_gid);
        $ret |= EXISTING_SYSTEM if
            (($gid >= $config->{"first_system_gid"}) && ($gid <= $config->{"last_system_gid"}));
    } elsif (defined($new_gid) && getgrgid($new_gid)) {
        $ret |= EXISTING_ID_MISMATCH;
    }
    log_trace( "existing_group_status( %s, %s ) returns %s (%s)", $new_name, $new_gid, $ret, existing_value_desc($ret) );
    return $ret;
}

sub existing_value_desc {
    my ($val) = @_;
    my @flags = ();
    push @flags, "found" if ($val & EXISTING_FOUND);
    push @flags, "wrongid" if $val & EXISTING_ID_MISMATCH;
    push @flags, "system" if ($val & EXISTING_SYSTEM);
    push @flags, "locked" if $val & EXISTING_LOCKED;
    push @flags, "haspass" if $val & EXISTING_HAS_PASSWORD;
    push @flags, "nologin" if $val & EXISTING_NOLOGIN;
    push @flags, "expired" if $val & EXISTING_EXPIRED;
    push @flags, "notfound" unless $#flags > 0;
    return join '|',@flags
}

1;

# Local Variables:
# mode:cperl
# End:

# vim: tabstop=4 shiftwidth=4 expandtab

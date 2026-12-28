package Debian::AdduserLock 3.162;
use 5.36.0;
use utf8;

# AdduserLock.pm: exclusive file locking shared by AdduserCommon (the
# global adduser/deluser lock) and AdduserStatefile (the state file lock).
#
# Moved out of AdduserCommon.pm, see there for the copyright holders.
#
# License: GPL-2+

use parent qw(Exporter);
use vars qw(@EXPORT);

use Fcntl qw(:flock SEEK_END);

use Debian::AdduserLogging 3.162;
use Debian::AdduserRetvalues 3.162;

@EXPORT = (
    'lock_file',
    'unlock_file',
);

# lock_file($path)
#
# Open $path (creating it if necessary) and take an exclusive flock on it.
# If another process holds the lock, wait for it for up to 30 seconds and
# warn the user while waiting. Exits with RET_LOCKFILE if the lock file
# cannot be opened or the lock cannot be obtained.
#
# Returns the locked file handle. Closing it releases the lock.
sub lock_file {
    my ($path) = @_;
    my @notify_secs = (1, 3, 8, 18, 28);
    my ($wait_secs, $timeout_secs) = (0, 30);

    my $fh;
    unless( open($fh, '>>', $path) ) {
        log_fatal( mtx("could not open lock file %s!"), $path );
        exit( RET_LOCKFILE );
    }

    while (!flock($fh, LOCK_EX | LOCK_NB)) {
        if ($wait_secs == $timeout_secs) {
            log_fatal( mtx("Could not obtain exclusive lock, please try again shortly!") );
            exit( RET_LOCKFILE );
        } elsif (grep { $_ == $wait_secs } @notify_secs) {
            log_warn( mtx("Waiting for lock to become available...") );
        }
        sleep 1;
        $wait_secs++;
    }

    unless( seek($fh, 0, SEEK_END) ) {
        log_fatal( mtx("could not seek - %s!"), $path );
        exit( RET_LOCKFILE );
    }
    return $fh;
}

# unlock_file($fh, $path, $nonfatal)
#
# Release the lock on $fh and close it. $path is only used in messages.
# Unless $nonfatal is true, exit with RET_LOCKFILE if that fails.
sub unlock_file {
    my ($fh, $path, $nonfatal) = @_;
    if( defined(fileno($fh)) ) {
        unless( flock($fh, LOCK_UN) or $nonfatal ) {
            log_fatal( mtx("could not unlock file %s: %s"), $path, $! );
            exit( RET_LOCKFILE );
        }
    }
    unless( close($fh) or $nonfatal ) {
        log_fatal( mtx("could not close lock file %s: %s"), $path, $! );
        exit( RET_LOCKFILE );
    }
}

1;

# Local Variables:
# mode:cperl
# cperl-indent-level: 4
# End:
# vim: tabstop=4 shiftwidth=4 expandtab

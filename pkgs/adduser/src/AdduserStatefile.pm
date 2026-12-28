package Debian::AdduserStatefile 3.162;
use 5.36.0;
use utf8;

# AdduserStatefile.pm: Manage persistent state for deleted user accounts
#
# This module provides a simple key-value store for tracking information
# about deleted user accounts. The state is stored in a text file at
# /var/lib/adduser/state in a format similar to /etc/passwd.
#
# File format: username:key1=value1:key2=value2:key3=value3
#
# Copyright (C) 2026 Marc Haber
#
# License: GPL-2+

use parent qw(Exporter);
use vars qw(@EXPORT);

@EXPORT = (
    'set_state_value',
    'get_state_value',
    'get_state_user_data',
    'delete_state_user',
    'set_global_value',
    'get_global_value',
    'state_errstr',
);

use strict;
use warnings;
use Fcntl qw(O_WRONLY O_CREAT O_EXCL);
use IO::Handle;     # flush, sync

use Debian::AdduserLock 3.162;

our $STATE_DIR = '/var/lib/adduser';
our $STATE_FILE = "$STATE_DIR/state";
our $LOCK_FILE = "$STATE_DIR/state.lock";
our $GLOBAL_RECORD = '@global';

my $errstr;

# state_errstr()
#
# Why the last get_state_value, get_global_value, set_state_value,
# set_global_value or delete_state_user call failed, undef if it succeeded.
# The getters return undef both for a missing value and on failure, so
# their callers have to check this.
sub state_errstr {
    return $errstr;
}

# _try($code): run $code, turning an exception into a false return value
# and the message for state_errstr()
sub _try {
    my ($code) = @_;
    local $@;
    $errstr = undef;
    return 1 if eval { $code->(); 1 };
    $errstr = $@ =~ s/ at \S+ line \d+\.?.*//sr;
    return 0;
}

# init_state_file()
#
# Initialize the state file and its parent directory if they don't exist.
# Creates /var/lib/adduser with mode 0755 and the state file with mode 0644.
# Dies on error.
sub init_state_file {
    # Create the directory if it doesn't exist
    unless (-d $STATE_DIR) {
        mkdir($STATE_DIR, 0755) or die "Cannot create $STATE_DIR: $!";
    }

    # Create the state file if it doesn't exist
    unless (-f $STATE_FILE) {
        open(my $fh, '>', $STATE_FILE) or die "Cannot create $STATE_FILE: $!";
        close($fh);
        chmod(0644, $STATE_FILE);
    }
}

# set_value($username, $key, $value)
#
# Set a key-value pair for the specified username in the state file.
# If the username doesn't exist, it will be created.
# If the key already exists for that user, it will be overwritten.
# If the value is empty or undefined, the key will be deleted instead.
#
# Parameters:
#   $username - The username to store data for
#   $key      - The key name (cannot contain '=', ':', or newlines)
#   $value    - The value to store (cannot contain ':' or newlines)
#               If empty or undef, the key is deleted
#
# Returns true on success, false if the state file cannot be written, see
# state_errstr(). Dies if the username or value are invalid.
sub set_state_value {
    my ($username, $key, $value) = @_;

    die "Invalid user name" if ($username eq $GLOBAL_RECORD);
    die "Invalid value" if defined $value && $value =~ /[:\n]/;

    return _try(sub {
        my $lock_fh = _acquire_lock();
        my ($data, $globals) = _read_state();

        $data->{$username} ||= {};
        if (!defined $value || $value eq '') {
            delete $data->{$username}{$key};
            if (keys %{$data->{$username}} == 0) {
                delete $data->{$username};
            }
        } else {
            $data->{$username}{$key} = $value;
        }

        _write_state($data, $globals);
        _release_lock($lock_fh);
    });
}

# get_value($username, $key)
#
# Retrieve a value for a given username and key (or all values if key is undef).
# This is a lock-free read operation. Due to atomic file replacement,
# readers will always see a consistent (though possibly slightly stale)
# version of the state file.
#
# Parameters:
#   $username - The username to look up
#   $key      - The key name to retrieve (optional)
#
# Returns:
#   If $key is provided: the value if found, undef otherwise
#   If $key is undef: a hash reference containing all key-value pairs for the user
sub get_state_value {
    my ($username, $key) = @_;

    $errstr = undef;

    # Return undef/empty hash if state file doesn't exist yet
    return undef unless -f $STATE_FILE;

    my ($data, $globals);
    return undef unless _try(sub { ($data, $globals) = _read_state() });
    # Return undef/empty hash if user doesn't exist
    if (!exists $data->{$username}) {
        return defined $key ? undef : {};
    }

    # Return specific key or all data
    return defined $key ? $data->{$username}{$key} : $data->{$username};
}

# delete_user($username)
#
# Remove all data for a user from the state file.
# This completely removes the user's entry from the state file.
#
# Parameters:
#   $username - The username to delete
#
# Returns true on success, also if the state file doesn't exist or the user
# isn't found. Returns false on failure, see state_errstr().
sub delete_state_user {
    my ($username) = @_;

    $errstr = undef;

    # Nothing to do if state file doesn't exist
    return 1 unless -f $STATE_FILE;

    # Acquire lock, read, modify, write, release lock
    return _try(sub {
        my $lock_fh = _acquire_lock();
        my ($data, $globals) = _read_state();
        delete $data->{$username};
        _write_state($data, $globals);
        _release_lock($lock_fh);
    });
}

# set_global_value($key, $value)
#
# Set a key-value pair that does not belong to any user account.
#
# Parameters:
#   $key   - The key name (cannot contain '=', ':', or newlines)
#   $value - The value to store (cannot contain ':' or newlines)
#            If empty or undefined, the key is deleted
#
# Returns true on success, false if the state file cannot be written, see
# state_errstr(). Dies if the key or value are invalid.
sub set_global_value {
    my ($key, $value) = @_;

    die "Invalid key" if (!defined($key) || $key =~ /[=:\n]/);

    die "Invalid value" if defined $value && $value =~ /[:\n]/;

    return _try(sub {
        my $lock_fh = _acquire_lock();
        my ($data, $globals) = _read_state();

        if (!defined $value || $value eq '') {
            delete $globals->{$key};
        } else {
            $globals->{$key} = $value;
        }

        _write_state($data, $globals);
        _release_lock($lock_fh);
    });
}

# get_global_value($key)
#
# Retrieve a value that does not belong to any user account.
#
# Parameters:
#   $key - The key name to retrieve
#
# Returns:
#   The value if found, undef otherwise
sub get_global_value {
    my ($key) = @_;

    $errstr = undef;
    return undef unless -f $STATE_FILE;

    my ($data, $globals);
    return undef unless _try(sub { ($data, $globals) = _read_state() });
    return $globals->{$key};
}

# _acquire_lock()
#
# Internal function to acquire an exclusive lock on the state file.
# Uses a separate lock file to avoid interfering with atomic renames.
#
# Returns:
#   File handle to the lock file (caller must pass to _release_lock)
#
# Dies if the state directory cannot be created. Exits with RET_LOCKFILE if
# the lock cannot be obtained, see lock_file() in AdduserLock.pm.
sub _acquire_lock {
    # Ensure the directory exists
    unless (-d $STATE_DIR) {
        mkdir($STATE_DIR, 0755) or die "Cannot create $STATE_DIR: $!";
    }

    return lock_file($LOCK_FILE);
}

# _release_lock($lock_fh)
#
# Internal function to release the lock and close the lock file.
#
# Parameters:
#   $lock_fh - File handle returned by _acquire_lock()
sub _release_lock {
    my ($lock_fh) = @_;

    unlock_file($lock_fh, $LOCK_FILE);
}

# _read_state()
#
# Internal function to read and parse the entire state file.
# For write operations, this MUST be called while holding the lock.
# For read-only operations, this can be called without a lock due to
# atomic file replacement via rename().
#
# File format: Each line contains:
#   username:key1=value1:key2=value2:...
#
# Empty lines and lines starting with '#' are ignored.
#
# Returns:
#   Two hash references: the first maps user names to their key-value
#   pairs, the second holds the values that belong to no user
#
# Dies if the file cannot be opened.
sub _read_state {
    my (%data, %globals);

    # Return empty hash if state file doesn't exist yet
    return (\%data, \%globals) unless -f $STATE_FILE;

    open(my $fh, '<', $STATE_FILE) or die "Cannot read $STATE_FILE: $!";

    while (my $line = <$fh>) {
        chomp $line;

        # Skip empty lines and comments
        next if $line =~ /^\s*$/;
        next if $line =~ /^\s*#/;

        # Split on colons - first field is username, rest are key=value pairs
        # Untaint the line by validating it matches our expected format
        next unless $line =~ /^([^:\n]+(?::[^:\n=]+=[^:\n]*)*?)$/;
        $line = $1;  # Now untainted
        my @fields = split(/:/, $line);
        next unless @fields >= 1;

        my $record = shift @fields;
        my %pairs;
        foreach my $pair (@fields) {
            my ($key, $value) = split(/=/, $pair, 2);
            $pairs{$key} = $value if defined $key && defined $value;
        }

        if ($record eq $GLOBAL_RECORD) {
            %globals = (%globals, %pairs);
        } else {
            $data{$record} = \%pairs;
        }
    }

    close($fh);

    return (\%data, \%globals);
}

# _write_state($data_ref, $globals_ref)
#
# Internal function to write the entire state file atomically.
# MUST be called while holding the lock via _acquire_lock().
# Uses a temporary file and rename() to ensure atomicity.
#
# Parameters:
#   $data_ref    - A hash reference mapping user names to their key-value pairs
#   $globals_ref - A hash reference with the values that belong to no user
#
# The output is sorted by username and by key within each username
# for consistent, diff-friendly output.
#
# Dies if the file cannot be written or renamed.
sub _write_state {
    my ($data_ref, $globals_ref) = @_;

    # Build the complete content first, so that nothing is written
    # unless it is all there.
    my $out = '';
    if (%$globals_ref) {
        $out .= "$GLOBAL_RECORD:"
              . join(':', map { "$_=$globals_ref->{$_}" } sort keys %$globals_ref)
              . "\n";
    }
    # Each user's data, sorted for consistent, diff-friendly output
    foreach my $username (sort keys %$data_ref) {
        my $rec = $data_ref->{$username};
        $out .= "$username:"
              . join(':', map { "$_=$rec->{$_}" } sort keys %$rec)
              . "\n";
    }

    # Use a process-specific temporary file name
    my $temp_file = "$STATE_FILE.tmp.$$";
    unlink($temp_file);     # leftover of a crashed process with a recycled pid
    sysopen(my $fh, $temp_file, O_WRONLY|O_CREAT|O_EXCL, 0644)
        or die "Cannot create $temp_file: $!";

    # Every step must succeed, or the old state file stays in place.
    # One statement per step: Perl's taint flag is scoped to the statement,
    # so tainted data in $out must not share a statement with chmod().
    my $ok = print {$fh} $out;
    $ok &&= $fh->flush;
    $ok &&= $fh->sync;
    $ok &&= chmod(0644, $fh);
    $ok &&= close($fh);
    unless ($ok) {
        my $err = "$!";
        close($fh);
        unlink($temp_file);
        die "Cannot write $temp_file: $err";
    }

    # Atomically replace the old state file with the new one
    # This happens while still holding the lock, so no race condition
    rename($temp_file, $STATE_FILE) or do {
        my $err = "$!";
        unlink($temp_file);
        die "Cannot rename $temp_file to $STATE_FILE: $err";
    };
}

# Module must return true
1;

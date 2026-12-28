#! /usr/bin/perl

# What the user sees on the console must keep printable non-ASCII text,
# while control characters (terminal escape sequences) are neutralized.

use strict;
use warnings;
use utf8;
use Encode qw(decode);
use Test::More;

use Debian::AdduserLogging;

# never write to syslog from this test
set_msglevel('error', 'error', 'fatal');

sub console {
    my ($fmt, @data) = @_;
    my $buf = '';
    {
        local *STDERR;
        open(STDERR, '>:encoding(UTF-8)', \$buf) or die "stderr: $!";
        log_err($fmt, @data);
        close(STDERR);
    }
    return decode('UTF-8', $buf);
}

my $fmt = mtx("The user `%s' already exists.");

is(console($fmt, 'drei'), "err: The user `drei' already exists.\n", 'plain');
is(console($fmt, "dr\x{fc}i \x{20ac}"), "err: The user `drüi €' already exists.\n",
   'printable non-ASCII is kept');
is(console($fmt, "x\e[31mred"), "err: [sanitized] The user `x_[31mred' already exists.\n",
   'escape character is neutralized');
is(console($fmt, "a\x{85}b"), "err: [sanitized] The user `a_b' already exists.\n",
   'C1 control character is neutralized');

# gettext may return characters, with the UTF-8 flag on, instead of bytes
{
    no warnings 'redefine';
    local *Debian::AdduserLogging::gettext = sub {
        return "Der Benutzer »%s« existiert bereits …";
    };
    is(console($fmt, 'drei'), "err: Der Benutzer »drei« existiert bereits …\n",
       'translation that is a character string');
    local *Debian::AdduserLogging::gettext = sub { return "Das Signal wurde empfangen …"; };
    is(console('Caught a signal'), "err: Das Signal wurde empfangen …\n",
       'the same for a message without data');
}

done_testing;

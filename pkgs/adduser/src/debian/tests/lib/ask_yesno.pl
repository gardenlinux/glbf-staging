#! /usr/bin/perl

# ask_yesno.pl LIBDIR [CHARSET]: ask one yes/no question and read the answers
# from standard input, in a perl that sees nothing but perl-base and LIBDIR,
# where the adduser modules are. This is how adduser looks on a minimal
# system. Exits with 0 for yes, 1 for no and 2 if there was no answer.

BEGIN {
    my $libdir = shift @ARGV;
    @INC = ($libdir, grep { m{/perl-base\z} } @INC);
}

use strict;
use warnings;

use Debian::AdduserYesNo;

die "Encode is loaded, this is not a minimal system\n" if $INC{'Encode.pm'};

my ($result) = ask_i18n_yesno('ok?', $ARGV[0] // 'UTF-8');
exit(defined $result ? ($result ? 0 : 1) : 2);

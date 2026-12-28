#! /usr/bin/perl -Idebian/tests/lib

# Unit test for ask_i18n_yesno() from Debian::AdduserYesNo. Input and
# output are in-memory handles, with the same :encoding layer on STDOUT
# that adduser sets up.

use strict;
use warnings;
use utf8;
use Test::More;

use AdduserYesNoTests;
use Debian::AdduserYesNo;

local $ENV{LC_ALL} = 'C.UTF-8';

my ($result, $out) = ask("no\n");
is_deeply($result, [0, undef], 'no');
like($out, qr/^Ça va\? \[/, 'question is encoded exactly once');

($result) = ask("  SÍ \n");
is_deeply($result, [1, undef], 'non-ASCII yes with whitespace and case folding');

($result, $out) = ask("vielleicht schön\nyes\n");
is_deeply($result, [1, undef], 'asks again after unrecognized answer');
like($out, qr/vielleicht schön/, 'unrecognized answer is echoed correctly');

# full words work in any locale, single letters only in their own
($result) = ask("oui\n");
is_deeply($result, [1, undef], 'foreign full word');
($result, $out) = ask("a\nn\n");
is_deeply($result, [0, undef], 'foreign single letter is not accepted');
like($out, qr/: a\n/, 'rejected letter is echoed');
{
    local $ENV{LC_ALL} = 'cs_CZ.UTF-8';
    local $ENV{LANGUAGE};
    ($result) = ask("a\n");
    is_deeply($result, [1, undef], 'single letter of the current language');
}

# a translation that contradicts the table must not be guessed at
{
    no warnings 'redefine';
    local *Debian::AdduserYesNo::gtx = sub {
        return $_[0] eq 'yes' ? 'non' : $_[0];
    };
    ($result, $out) = ask("non\ny\n");
    is_deeply($result, [1, undef], 'asks again after ambiguous answer');
    like($out, qr/: non\n/, 'ambiguous answer is echoed');
}

($result) = ask('');
is_deeply($result, [undef, 'eof'], 'end of input');

# gettext may return characters, with the UTF-8 flag on, instead of bytes
{
    no warnings 'redefine';
    my %label = (yes => 'ええ', no => 'いいえ');
    local *Debian::AdduserYesNo::gtx = sub { return $label{$_[0]} // "$_[0] …"; };
    ($result, $out) = ask("ええ\n");
    is_deeply($result, [1, undef], 'translated label that is a character string');
    like($out, qr/\[ええ\/いいえ\]/, 'and it is shown in the prompt');
    ($result, $out) = ask("hmm\nいいえ\n");
    is_deeply($result, [0, undef], 'asks again with translated messages that are characters');
    like($out, qr/Unrecognized answer: hmm …$/m, 'which are shown');
}

# UTF-8 input although the charset claims ASCII, and no layer on STDOUT
($result) = ask("sí\n", charset => 'ANSI_X3.4-1968', layer => '', question => 'ok?');
is_deeply($result, [1, undef], 'UTF-8 input although the charset claims ASCII');

# perl-base only: no Encode, no encoding layer, non-ASCII must still match
my ($libdir) = $INC{'Debian/AdduserYesNo.pm'} =~ m{\A(.*)/Debian/};
my $ask_minimal = 'debian/tests/lib/ask_yesno.pl';

my ($status) = run_command("sí\n", $^X, $ask_minimal, $libdir);
is($status, 0, 'non-ASCII yes with perl-base only');

# KOI8-R "da" cannot be decoded without Encode
($status, $out) = run_command("\xc4\xc1\nyes\n", $^X, $ask_minimal, $libdir, 'KOI8-R');
is($status, 0, 'asks again after undecodable answer');
like($out, qr/package perl .*answer in English/, 'explains how to get out');

done_testing;

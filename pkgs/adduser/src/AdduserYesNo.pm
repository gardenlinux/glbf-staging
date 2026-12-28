package Debian::AdduserYesNo 3.162;
use utf8;
use 5.36.0;
use feature 'fc';

# AdduserYesNo.pm: Ask a yes/no question and understand the answer in any
# language
#
# This module provides ask_i18n_yesno(), which prints a question followed by
# a "[yes/no]" prompt (with the labels taken from the gettext catalog, so
# they appear in the user's language) and reads one line from standard input.
# Matching is case-insensitive (Unicode case folding). Accepted are
#  - full words in all languages of the built-in table and in the words
#    generated from the translations at build time (generate_yesno_words.pl),
#    in any locale,
#  - single letters only for English and the user's current language,
#  - the translated labels shown in the prompt.
# A word with both meanings is rejected as ambiguous. Unrecognized and
# ambiguous answers are explained and the question is asked again. Returns
# (1, undef) for yes, (0, undef) for no, and (undef, $reason) if input ended
# or failed, where $reason is 'eof' or 'input-error'.
#
# Must work with perl-base only, where neither Encode nor gettext exist.
#
# Copyright (C) 2026 Marc Haber
#
# License: GPL-2+

use Debian::AdduserCommon 3.162;
use Debian::AdduserLogging 3.162;

# Encode is not part of perl-base, fall back to passing bytes through
my $have_encode;
BEGIN {
    local $ENV{PERL_DL_NONLAZY}=1;
    $have_encode = eval {
        require Encode;
        Encode->import(qw(encode decode));
        1;
    };
    if (!$have_encode) {
        *decode = sub { return $_[1]; };
    }
}

# Words from the translations. Generated at build time and installed next
# to this module, see generate_yesno_words.pl. If it is not there we have the
# built-in table only.
BEGIN {
    local $@;
    if (!eval { require Debian::AdduserYesNoWords; 1 }
        && $@ !~ m{\ACan't locate Debian/AdduserYesNoWords\.pm }) {
        die $@;
    }
}

use parent qw(Exporter);
use vars qw(@EXPORT $VAR1);


@EXPORT = (
    'ask_i18n_yesno',
);

# Accepted answers per language:
# [ yes words, no words, yes letters, no letters ], space separated.
my %languages = (
    en => [ 'yes',        'no',            'y', 'n' ],
    ca => [ 'sí si',      'no',            's', ''  ],
    cs => [ 'ano',        'ne',            'a', ''  ],
    da => [ 'ja',         'nej',           'j', ''  ],
    de => [ 'ja',         'nein',          'j', ''  ],
    el => [ 'ναι',        'όχι οχι',       '',  ''  ],
    es => [ 'sí si',      'no',            's', ''  ],
    eu => [ 'bai',        'ez',            'b', 'e' ],
    fi => [ 'kyllä kylla', 'ei',           'k', 'e' ],
    fr => [ 'oui',        'non',           'o', ''  ],
    gl => [ 'si sí',      'non',           's', ''  ],
    hu => [ 'igen',       'nem',           'i', ''  ],
    it => [ 'sì si',      'no',            's', ''  ],
    ja => [ 'はい',       'いいえ',        '',  ''  ],
    ka => [ 'კი',         'არა',           '',  ''  ],
    ko => [ '예 네',      '아니요 아니오', '',  ''  ],
    nb => [ 'ja',         'nei',           'j', ''  ],
    nl => [ 'ja',         'nee',           'j', ''  ],
    pl => [ 'tak',        'nie',           't', ''  ],
    pt => [ 'sim',        'não nao',       's', ''  ],
    ro => [ 'da',         'nu',            'd', ''  ],
    ru => [ 'да',         'нет',           'd', ''  ],
    sk => [ 'áno ano',    'nie',           'a', ''  ],
    sv => [ 'ja',         'nej',           'j', ''  ],
    tr => [ 'evet',       'hayır hayir',   'e', ''  ],
    uk => [ 'так',        'ні',            't', ''  ],
    vi => [ 'có',         'không',         'c', 'k' ],
    zh => [ '是',         '不是 否',       '',  ''  ],
);

# Language of the user's messages. Environment only, so that this works
# without POSIX locale support. LANGUAGE is ignored in the C locale, as
# gettext does.
sub _language {
    my $locale = $ENV{LC_ALL} || $ENV{LC_MESSAGES} || $ENV{LANG} || 'C';
    return 'en' if $locale =~ /\A(?:C|POSIX)(?:\.|\z)/;
    my $language = $ENV{LANGUAGE} || $locale;
    return $language =~ /\A([a-z]{2,3})/ ? $1 : 'en';
}

# Turn bytes from the terminal or from gettext into a key for matching.
# Without Encode, utf8::decode (built into the interpreter) has to do.
sub _key {
    my ($bytes, $charset) = @_;
    my $text = $bytes;
    unless (utf8::is_utf8($text)) {
        # An ASCII charset often means a missing or broken locale while the
        # terminal sends UTF-8. Encode would mangle that, so try UTF-8 first.
        my $ascii = $charset =~ /\A(?:ANSI_X3\.4-1968|(?:US-)?ASCII)\z/i;
        unless ($ascii && utf8::decode($text)) {
            $text = decode($charset, $bytes);
            utf8::decode($text) unless $have_encode;
        }
    }
    $text =~ s/\A\s+|\s+\z//g;
    return fc($text);
}

# Language codes of the built-in table, for tests.
sub _known_languages {
    return sort keys %languages;
}

# Build the reverse lookup table for a language.
# Bit 1 means yes, bit 2 means no. A value of 3 means ambiguous.
sub _build_lookup {
    my ($language) = @_;
    my %lookup;

    for my $entry (values %languages) {
        $lookup{fc($_)} |= 1 for split ' ', $entry->[0];
        $lookup{fc($_)} |= 2 for split ' ', $entry->[1];
    }
    {
        no warnings 'once';
        $lookup{fc($_)} |= 1 for @Debian::AdduserYesNoWords::YES;
        $lookup{fc($_)} |= 2 for @Debian::AdduserYesNoWords::NO;
    }
    for my $lang ('en', $language) {
        my $entry = $languages{$lang} or next;
        $lookup{$_} |= 1 for split ' ', $entry->[2];
        $lookup{$_} |= 2 for split ' ', $entry->[3];
    }
    return \%lookup;
}

sub ask_i18n_yesno {
    my ($question, $charset) = @_;

    # gettext returns bytes. With Encode, our caller has an :encoding layer
    # on STDOUT and we need to decode; without it, bytes pass through.
    $question = decode_text($charset, $question);

    # Localized canonical answer labels.
    # TRANSLATORS: Translate with the word users of your language would type
    # to answer a yes/no question affirmatively. It is shown in the prompt,
    # for example [yes/no], and accepted as an answer. It is also accepted by
    # adduser in all other languages, so it must be a single word of letters,
    # without spaces or punctuation, and must not mean "no" in any other
    # language. Otherwise the package will fail to build.
    my $yes_bytes = gtx('yes');
    # TRANSLATORS: Translate with the word users of your language would type
    # to answer a yes/no question negatively. It is shown in the prompt,
    # for example [yes/no], and accepted as an answer. It is also accepted by
    # adduser in all other languages, so it must be a single word of letters,
    # without spaces or punctuation, and must not mean "yes" in any other
    # language. Otherwise the package will fail to build.
    my $no_bytes = gtx('no');
    my $yes = decode_text($charset, $yes_bytes);
    my $no  = decode_text($charset, $no_bytes);

    my $lookup = _build_lookup(_language());
    my %lookup = %$lookup;
    $lookup{_key($yes_bytes, $charset)} |= 1;
    $lookup{_key($no_bytes, $charset)}  |= 2;

    # Construct the help answer list.
    # Include localized labels and universal English answers.

    my %seen;
    my @labels = grep {
        !$seen{fc($_)}++
    } ($yes, $no, 'yes', 'no');

    my $answer_list;

    if (@labels == 2) {
        $answer_list = sprintf(
            decode_text($charset, gtx('%s or %s')),
            @labels
        );
    }
    elsif (@labels == 3) {
        $answer_list = sprintf(
            decode_text($charset, gtx('%s, %s, or %s')),
            @labels
        );
    }
    else {
        $answer_list = sprintf(
            decode_text($charset, gtx('%s, %s, %s, or %s')),
            @labels
        );
    }

    while (1) {
        printf "%s [%s/%s] ", $question, $yes, $no;

        local $! = 0;
        my $answer = <STDIN>;

        if (!defined $answer) {
            return (undef, $! ? 'input-error' : 'eof');
        }

        chomp $answer;
        my $non_ascii = $answer =~ /[^\x00-\x7F]/;
        my $result = $lookup{_key($answer, $charset)} // 0;

        # for echoing; /a must not eat bytes of UTF-8 sequences
        $answer =~ s/\A\s+|\s+\z//ga;
        $answer = decode_text($charset, $answer);

        return (1, undef) if $result == 1;
        return (0, undef) if $result == 2;

        # without Encode, legacy charsets cannot be decoded
        if (!$result && $non_ascii && !$have_encode) {
            # TRANSLATORS: This is actually meant to ask the user to answer with
	    # English yes/no, so please do not translate this instances of "yes"
	    # and "no". This is our last fallback in minimal environments where
	    # i18n libs are not available if we are unable to process an
	    # international answer.
            printf decode_text($charset, gtx("Cannot understand non-ASCII answer: %s")) . "\n", $answer;
            printf decode_text($charset, gtx("Installing the package %s can allow this input. In this minimal setup, please answer in English: yes or no.")) . "\n", 'perl';
            next;
        }

        if ($result == 3) {
            printf decode_text($charset, gtx("Ambiguous answer: %s")) . "\n", $answer;
        }
        else {
            printf decode_text($charset, gtx("Unrecognized answer: %s")) . "\n", $answer;
        }

        printf decode_text($charset, gtx("Please answer with %s.")) . "\n", $answer_list;
    }
}

1;

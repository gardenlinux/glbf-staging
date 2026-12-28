#! /usr/bin/perl -Idebian/tests/lib

# Tests for generate_yesno_words.pl, which collects the translated words for
# "yes" and "no" from the po files, and for how AdduserYesNo.pm uses them.
# Has to run in the source tree.

use strict;
use warnings;
use utf8;
use feature 'fc';
use File::Temp qw(tempdir);
use Test::More;

use AdduserYesNoTests;
use Debian::AdduserYesNo;

my $generator = './generate_yesno_words.pl';
plan skip_all => 'generate_yesno_words.pl not found, not in the source tree'
    unless -f $generator;

local $ENV{LC_ALL} = 'C.UTF-8';

my $tmp = tempdir(CLEANUP => 1);

# po(lang => entry(...), ...) writes tmp/lang.po
sub po {
    my ($lang, @entries) = @_;
    my $file = "$tmp/$lang.po";
    open(my $fh, '>:encoding(UTF-8)', $file) or die "$file: $!";
    print $fh qq(msgid ""\nmsgstr "Content-Type: text/plain; charset=UTF-8\\n"\n\n);
    print $fh "$_\n\n" for @entries;
    close($fh);
    return $file;
}

sub entry {
    my ($id, $str, %option) = @_;
    my $prefix = $option{obsolete} ? '#~ ' : '';
    my $flags = $option{fuzzy} ? "#, fuzzy\n" : '';
    return "${flags}${prefix}msgid \"$id\"\n${prefix}msgstr \"$str\"";
}

# returns (exit status, generated module, error output)
sub generate { return run_command('', $^X, $generator, @_); }

# Installs the words of a generated module as Debian::AdduserYesNoWords
# would, returns ([yes words], [no words]), sorted.
sub words {
    my ($code) = @_;
    $code =~ s/DVERSION/3.162/;
    no warnings 'once';
    @Debian::AdduserYesNoWords::YES = ();
    @Debian::AdduserYesNoWords::NO = ();
    eval "$code; 1" or die "generated code does not compile: $@\n$code";
    return ([sort @Debian::AdduserYesNoWords::YES],
            [sort @Debian::AdduserYesNoWords::NO]);
}

# Runs $code while the words of the generated module are the only ones
# installed, none if $generated is undef.
sub with_words {
    my ($generated, $code) = @_;
    no warnings 'once';
    local @Debian::AdduserYesNoWords::YES;
    local @Debian::AdduserYesNoWords::NO;
    words($generated) if defined $generated;
    return $code->();
}

# ---- words that must stay accepted

# Every word listed here is accepted as an answer today, and users may have
# typed it for years. Some of them come from the translations (see
# generate_yesno_words.pl), some from the table in AdduserYesNo.pm. The
# test further down checks that the combination of both still accepts all
# of them. If a translator changes a word that is only covered by the
# translation, it fails, and you have to decide: add the old word to the
# table in AdduserYesNo.pm, or remove it from this list if dropping it is
# intended. That way the table can be reduced to what the translations
# cannot provide without losing answers by accident.
# Format: language => [ 'words meaning yes', 'words meaning no' ]
my %pinned = (
    en => [ 'yes', 'no' ],
    ca => [ 'sí si', 'no' ],
    cs => [ 'ano', 'ne' ],
    da => [ 'ja', 'nej' ],
    de => [ 'ja', 'nein' ],
    el => [ 'ναι', 'όχι οχι' ],
    es => [ 'sí si', 'no' ],
    eu => [ 'bai', 'ez' ],
    fi => [ 'kyllä kylla', 'ei' ],
    fr => [ 'oui', 'non' ],
    gl => [ 'si sí', 'non' ],
    hu => [ 'igen', 'nem' ],
    it => [ 'sì si', 'no' ],
    ja => [ 'はい', 'いいえ' ],
    ka => [ 'კი', 'არა' ],
    ko => [ '예 네', '아니요 아니오' ],
    nb => [ 'ja', 'nei' ],
    nl => [ 'ja', 'nee' ],
    pl => [ 'tak', 'nie' ],
    pt => [ 'sim', 'não nao' ],
    ro => [ 'da', 'nu' ],
    ru => [ 'да', 'нет' ],
    sk => [ 'áno ano', 'nie' ],
    sv => [ 'ja', 'nej' ],
    tr => [ 'evet', 'hayır hayir' ],
    uk => [ 'так', 'ні' ],
    vi => [ 'có', 'không' ],
    zh => [ '是', '不是 否' ],
);

# ---- extraction

my @files = (
    po(de => entry(yes => 'ja'), entry(no => 'nein')),
    po(fr => entry(yes => 'oui'), entry(no => 'non')),
    po(pt => entry(yes => 'sim'), entry(no => 'não')),
);
my ($rc, $out, $err) = generate(@files);
is($rc, 0, 'valid files are accepted');
is($err, '', 'and are silent');
my ($yes, $no) = words($out);
is_deeply($yes, [qw(ja oui sim)], 'yes words');
is_deeply($no, [qw(nao nein non não)], 'no words, with unaccented variant');
like($out, qr/^# de: ja \/ nein$/m, 'languages are listed in a comment');

my ($rc2, $out2) = generate(reverse @files);
is($out2, $out, 'output does not depend on the order of the files');

# ---- what is ignored

my $ignored = po(xx =>
    entry(yes => 'fuzzyyes', fuzzy => 1),
    entry(no => ''),
    entry(yes => 'obsoleteyes', obsolete => 1),
    entry('Yes please' => 'plainphrase'),
);
($rc, $out, $err) = generate($ignored);
is($rc, 0, 'fuzzy, untranslated, obsolete and other entries are fine');
($yes, $no) = words($out);
is_deeply([@$yes, @$no], [], 'and ignored');

# ---- parsing

my $multiline = "$tmp/ml.po";
open(my $fh, '>:encoding(UTF-8)', $multiline) or die;
print $fh qq(msgid ""\nmsgstr ""\n"Content-Type: text/plain; charset=UTF-8\\n"\n\n);
print $fh qq(#. TRANSLATORS: comment\n#: AdduserYesNo.pm:42\nmsgid "yes"\nmsgstr ""\n"kyllä"\n\n);
print $fh qq(msgid "no"\nmsgstr "ei"\n);
close($fh);
($rc, $out, $err) = generate($multiline);
is($rc, 0, 'multi-line msgstr and comments are parsed');
($yes, $no) = words($out);
is_deeply($yes, [qw(kylla kyllä)], 'with unaccented variant');
is_deeply($no, ['ei'], 'last entry without trailing blank line');

# no variants for scripts other than Latin
($rc, $out) = generate(po(ko => entry(yes => '네'), entry(no => '아니오')),
                       po(el => entry(yes => 'ναι'), entry(no => 'όχι')));
($yes, $no) = words($out);
is_deeply($yes, [sort('네', 'ναι')], 'non-Latin yes words as they are');
is_deeply($no, [sort('아니오', 'όχι')], 'non-Latin no words as they are');

# ---- errors

($rc, $out, $err) = generate(po(aa => entry(yes => 'nem')),
                             po(bb => entry(no => 'nem')));
isnt($rc, 0, 'a word that means yes and no is an error');
like($err, qr/"nem" means yes in aa but no in bb/, 'naming the languages');
is($out, '', 'and nothing is written');

for my $bad ('ja gerne', 'ja!', 'j a', 'ja,', 'sehrlangeswortdasnochlängerist') {
    ($rc, $out, $err) = generate(po(bad => entry(yes => $bad)));
    isnt($rc, 0, "\"$bad\" is not accepted");
    like($err, qr/bad\.po: .*"yes".*single word/, 'with a message that names file and msgid');
}

# ---- use by AdduserYesNo.pm

($rc, $out) = generate(po(xx => entry(yes => 'schwupp'), entry(no => 'nope')));
for my $case (['schwupp', 1], ['NOPE', 0], ['yes', 1], ['no', 0]) {
    my ($answer, $expected) = @$case;
    my ($result) = with_words($out, sub { ask("$answer\n") });
    is_deeply($result, [$expected, undef], "generated word \"$answer\" is understood");
}
my ($result, $output) = with_words(undef, sub { ask("schwupp\nyes\n") });
is_deeply($result, [1, undef], 'asks again if the word is not known');
like($output, qr/Unrecognized answer: schwupp/, 'because without generated words it is not');

# ---- the real translations

my @real = glob('po/*.po');
SKIP: {
    skip 'no po files', 6 unless @real;
    ($rc, $out, $err) = generate(@real);
    is($rc, 0, 'the po files of the package are accepted') or diag($err);

    my @ambiguous = with_words($out, sub {
        my @bad;
        for my $lang (Debian::AdduserYesNo::_known_languages(), 'xx') {
            my $lookup = Debian::AdduserYesNo::_build_lookup($lang);
            push @bad, "$lang: $_" for grep { $lookup->{$_} == 3 } sort keys %$lookup;
        }
        return @bad;
    });
    is_deeply(\@ambiguous, [], 'no word is ambiguous in the combined table');

    # each translated yes/no must be accepted
    my ($accepted, $total) = (0, 0);
    with_words($out, sub {
        for my $file (@real) {
            open(my $po, '<:encoding(UTF-8)', $file) or next;
            my $text = do { local $/; <$po> };
            for my $answer (qw(yes no)) {
                next unless $text =~ /^msgid "$answer"\nmsgstr "(.+)"$/m;
                my ($word, $expected) = ($1, $answer eq 'yes' ? 1 : 0);
                next if $text =~ /^#, .*fuzzy.*\n(?:#.*\n)*msgid "$answer"\n/m;
                $total++;
                my ($result) = ask("$word\n");
                $accepted++ if ($result->[0] // -1) == $expected;
            }
        }
    });
    is($accepted, $total, "all $total translated yes/no words are understood");
    cmp_ok($total, '>', 0, 'and there are some');

    # pinned words must still be understood, with the generated words of the
    # real translations. Returns the ones that are not: [language, answer, word]
    my $lost = sub {
        my @pins = @_;
        return with_words($out, sub {
            my (%lookup, @lost);
            for my $pin (@pins) {
                my ($lang, $answer, $word) = @$pin;
                $lookup{$lang} //= Debian::AdduserYesNo::_build_lookup($lang);
                my $wanted = $answer eq 'yes' ? 1 : 2;
                push @lost, $pin unless ($lookup{$lang}{fc($word)} // 0) == $wanted;
            }
            return @lost;
        });
    };

    my @pins;
    for my $lang (sort keys %pinned) {
        my ($yes_words, $no_words) = @{ $pinned{$lang} };
        push @pins, map { [$lang, 'yes', $_] } split ' ', $yes_words;
        push @pins, map { [$lang, 'no', $_] } split ' ', $no_words;
    }
    my @lost = map { join(' ', @$_) } $lost->(@pins);
    is_deeply(\@lost, [], 'all ' . scalar(@pins) . ' pinned words are still accepted')
        or diag("No longer accepted (language, answer, word). Was a translation changed? "
              . "Add the word to the table in AdduserYesNo.pm, or remove it from %pinned "
              . "if dropping it is intended:\n" . join("\n", @lost));

    # the check itself has to notice a word that is gone
    is_deeply([map { join(' ', @$_) } $lost->(['de', 'yes', 'vielleicht'],
                                              ['de', 'no', 'ja'],
                                              ['de', 'yes', 'ja'])],
              ['de yes vielleicht', 'de no ja'],
              'the check reports words that are not accepted, or accepted as the other answer');
}

done_testing;

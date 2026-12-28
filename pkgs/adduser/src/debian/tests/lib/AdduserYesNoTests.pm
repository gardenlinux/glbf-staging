package AdduserYesNoTests;

# Helpers for the tests of Debian::AdduserYesNo.

use strict;
use warnings;
use utf8;
use Exporter 'import';
use Encode qw(encode decode);
use IPC::Open3;
use Symbol qw(gensym);

use Debian::AdduserYesNo;

our @EXPORT = qw(ask run_command);

# ask($input, %option) calls ask_i18n_yesno() with $input on STDIN and
# collects STDOUT, which has the :encoding layer that adduser sets up.
# Returns (\@result, $output). Options:
#   charset  of the locale, default UTF-8
#   layer    on STDOUT, default :encoding(UTF-8), '' for none
#   question default "Ça va?"
sub ask {
    my ($input, %option) = @_;
    my $charset  = $option{charset}  // 'UTF-8';
    my $layer    = $option{layer}    // ':encoding(UTF-8)';
    my $question = $option{question} // 'Ça va?';

    my $in = encode('UTF-8', $input);
    my $out = '';
    my @result;
    {
        local *STDIN;
        local *STDOUT;
        open(STDIN, '<', \$in) or die "stdin: $!";
        open(STDOUT, ">$layer", \$out) or die "stdout: $!";
        @result = ask_i18n_yesno(encode('UTF-8', $question), $charset);
        close(STDOUT);
    }
    return (\@result, decode('UTF-8', $out));
}

# run_command($stdin, @command) runs a command with the bytes $stdin on its
# standard input. Returns (exit status, stdout, stderr), decoded from UTF-8.
sub run_command {
    my ($stdin, @command) = @_;
    my ($in, $out, $err);
    $err = gensym;
    my $pid = open3($in, $out, $err, @command);
    binmode($in);
    print $in $stdin;
    close($in);
    my $stdout = do { local $/; <$out> } // '';
    my $stderr = do { local $/; <$err> } // '';
    waitpid($pid, 0);
    return ($? >> 8, decode('UTF-8', $stdout), decode('UTF-8', $stderr));
}

1;

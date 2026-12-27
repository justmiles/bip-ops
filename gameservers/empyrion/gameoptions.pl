#!/usr/bin/perl
# Empyrion settings helper for start.sh.
#
#   gameoptions.pl <save>/gameoptions.yaml
#     Writes the world rules from EMPYRION_* variables into every dataset
#     ("- ValidFor: [...]" entry) of the save's gameoptions.yaml, so the rules
#     hold whichever dataset (SP/MP, Survival/Creative) the server picks. A
#     variable that is empty or "default" leaves the key as it is.
#
#   gameoptions.pl --admins <Saves>/adminconfig.yaml
#     Adds each SteamID64 in EMPYRION_ADMIN_STEAMIDS to the Elevated list with
#     permission 9 (Admin). Entries already in the file (set in game with
#     setrole, ban, ...) are kept as they are.
use strict;
use warnings;

sub slurp {
    my ($f) = @_;
    open(my $fh, '<', $f) or return undef;
    local $/;
    my $s = <$fh>;
    close $fh;
    return $s;
}

sub spew {
    my ($f, $s) = @_;
    open(my $fh, '>', "$f.tmp") or die "write $f.tmp: $!";
    print $fh $s;
    close $fh or die "close $f.tmp: $!";
    rename("$f.tmp", $f) or die "rename $f: $!";
}

# env var => [gameoptions key, allowed values (or "int:min:max" / "bool")]
my @RULES = (
    [ 'EMPYRION_ESCAPE_POD',     'DiffEscapePodContent',   [qw(Easy Medium Hard)] ],
    [ 'EMPYRION_PROGRESSION',    'DiffPlayerProgression',  [qw(Faster Normal Slower)] ],
    [ 'EMPYRION_DEGRADATION',    'DiffDegradationSpeed',   [qw(Off Low Normal High)] ],
    [ 'EMPYRION_BACKPACK_DROP',  'DiffPlayerBackpackDrop', [qw(DropEverything DropBagOnly DropNothing)] ],
    [ 'EMPYRION_ENEMY_STRENGTH', 'DiffAttackStrength',     [qw(Easy Medium Hard)] ],
    [ 'EMPYRION_ORE_AMOUNT',     'DiffAmountOfOre',        [qw(Rich Normal Poor)] ],
    [ 'EMPYRION_MAX_STRUCTURES', 'MaxStructures',          'int:10:1000' ],
);

sub rule_value {
    my ($env, $allowed) = @_;
    my $v = $ENV{$env};
    return undef if !defined $v;
    $v =~ s/^\s+|\s+$//g;
    return undef if $v eq '' || lc($v) eq 'default';
    if (ref $allowed) {
        for my $a (@$allowed) { return $a if lc($a) eq lc($v) }
    } elsif ($allowed eq 'bool') {
        return 'true'  if $v =~ /^(true|1|yes)$/i;
        return 'false' if $v =~ /^(false|0|no)$/i;
    } elsif ($allowed =~ /^int:/ && $v eq "0") {
        return undef;    # 0 = keep the world's value
    } elsif ($allowed =~ /^int:(-?\d+):(-?\d+)$/) {
        my ($min, $max) = ($1, $2);
        return $v + 0 if $v =~ /^-?\d+$/ && $v >= $min && $v <= $max;
    }
    my $what = ref $allowed ? join(', ', @$allowed) : $allowed;
    print STDERR "WARNING: $env='$v' is not valid ($what); leaving the world's value\n";
    return undef;
}

sub gameoptions {
    my ($file) = @_;
    my $text = slurp($file);
    if (!defined $text) {
        print STDERR "WARNING: $file is missing; world rules are left to the scenario\n";
        return;
    }
    my %set;
    for my $r (@RULES) {
        my $v = rule_value($r->[0], $r->[2]);
        $set{ $r->[1] } = $v if defined $v;
    }
    return unless %set;

    my $crlf = $text =~ /\r\n/;
    $text =~ s/\r\n/\n/g;
    my @out;
    my $entries = 0;
    my $indent;    # key indent of the current dataset entry
    for my $line (split /\n/, $text, -1) {
        if ($line =~ /^(\s*)-(\s+)ValidFor:/) {
            $indent = ' ' x (length($1) + 1 + length($2));
            push @out, $line;
            push @out, "$indent$_: $set{$_}" for sort keys %set;
            $entries++;
            next;
        }
        # A key left of the entry ends it. Comments (stock files have them in
        # column 0 inside an entry) and blank lines do not.
        if (defined $indent && $line =~ /^(\s*)[^\s#]/ && length($1) < length($indent) && $line !~ /^\s*-\s/) {
            undef $indent;
        }
        if (defined $indent && $line =~ /^\Q$indent\E(\w+):/ && exists $set{$1}) {
            next;    # replaced above
        }
        push @out, $line;
    }
    if (!$entries) {
        print STDERR "WARNING: $file has no ValidFor datasets; world rules are left as they are\n";
        return;
    }
    my $new = join("\n", @out);
    $new =~ s/\n/\r\n/g if $crlf;
    spew($file, $new);
    print "World rules: ", join(', ', map { "$_=$set{$_}" } sort keys %set), "\n";
}

sub admins {
    my ($file) = @_;
    my @ids;
    for my $id (split /[\s,;]+/, $ENV{EMPYRION_ADMIN_STEAMIDS} // '') {
        next if $id eq '';
        if ($id !~ /^7656\d{13}$/) {
            print "Ignoring EMPYRION_ADMIN_STEAMIDS entry '$id' (not a SteamID64)\n";
            next;
        }
        push @ids, $id;
    }
    return unless @ids;
    my $text = slurp($file) // '';
    my $crlf = $text =~ /\r\n/;
    $text =~ s/\r\n/\n/g;

    # Ids already in the Elevated list keep their entry (and permission).
    my %have;
    if ($text =~ /^Elevated:[^\n]*\n((?:[ \t-][^\n]*\n|[ \t]*\n)*)/m) {
        my $block = $1;
        $have{$1} = 1 while $block =~ /\bId:\s*['"]?(\d+)/g;
    }
    my @add = grep { !$have{$_} } @ids;
    return unless @add;
    my $entries = join('', map { "- Id: $_\n  Permission: 9\n" } @add);
    if ($text =~ /^Elevated:[ \t]*(\[\s*\])?[ \t]*$/m) {
        $text =~ s/^Elevated:[ \t]*(\[\s*\])?[ \t]*\n?/Elevated:\n$entries/m;
    } else {
        $text = "Elevated:\n$entries" . ($text eq '' ? '' : ($text =~ /\n\z/ ? $text : "$text\n"));
    }
    $text =~ s/\n/\r\n/g if $crlf;
    spew($file, $text);
    print "Admins added: ", join(', ', @add), "\n";
}

if (@ARGV == 2 && $ARGV[0] eq '--admins') {
    admins($ARGV[1]);
} elsif (@ARGV == 1) {
    gameoptions($ARGV[0]);
} else {
    die "usage: gameoptions.pl <gameoptions.yaml> | --admins <adminconfig.yaml>\n";
}

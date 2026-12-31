#!/usr/bin/perl
# Output filter for the Xonotic server (start.sh): stdin -> stdout.
#
#   xonotic-filter.pl <bans file>
#
# - A line "BIPOPSBANS <nonce> <ban list>" is the reply to the console command start.sh types
#   (echo BIPOPSBANS <nonce> $g_banned_list). It is not printed; the ban list is written to
#   <bans file> (temp file + rename) when it only holds ban list characters. The nonce is made
#   per launch and never shown to players, so chat or names cannot write the file.
# - Any other line starting with "[bipops" is indented by one space, so server output (chat
#   lines start with the player's name) can never fake start.sh's ready or player count lines.
#
# TERM, INT and HUP are ignored: the filter keeps draining while the server saves and quits.
use strict;
use warnings;
$| = 1;
$SIG{TERM} = $SIG{INT} = $SIG{HUP} = 'IGNORE';
my ($file) = @ARGV;
my $nonce = $ENV{XONOTIC_BANS_NONCE} // '';
my $tag = "BIPOPSBANS $nonce ";
while (my $line = <STDIN>) {
  if (length($nonce) >= 16 && index($line, $tag) == 0) {
    my $value = substr($line, length $tag);
    $value =~ s/[\r\n]+$//;
    $value =~ s/^\s+|\s+$//g;
    # Ban entries are IP addresses or ranges and crypto key ids, each followed by seconds left.
    if (defined $file && $value =~ m{^[A-Za-z0-9.:+/= -]*$} && length($value) < 8000) {
      if (open(my $fh, '>', "$file.tmp")) {
        print $fh "$value\n";
        close($fh);
        rename("$file.tmp", $file);
      }
    }
    next;
  }
  $line =~ s/^\[bipops/ [bipops/;
  print $line;
}

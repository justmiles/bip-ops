#!/usr/bin/perl
# Output filter for the Unvanquished server (start.sh): stdin -> stdout.
#
#   unvanquished-filter.pl <port file>
#
# - "Opening IP socket: <ip>:<port>": the engine moves to the next port on its own when the
#   configured one is taken. The port it really opened (the last such line before "--- Common
#   Initialization Complete ---") is written to <port file>, and start.sh stops the server when
#   it is not the configured one.
# - Any line starting with "[bipops" is indented by one space, so server output (chat lines
#   start with the player's name) can never fake start.sh's ready or player count lines.
#
# TERM, INT and HUP are ignored: the filter keeps draining while the server shuts down.
use strict;
use warnings;
$| = 1;
$SIG{TERM} = $SIG{INT} = $SIG{HUP} = 'IGNORE';
my ($port_file) = @ARGV;
my ($opened, $done) = ('', 0);
while (my $line = <STDIN>) {
  if (!$done) {
    # On a taken port the engine prints "Opening IP socket: ...:27960", a bind warning, then
    # "Opening IP socket: ...:27961": the last one before the end of its start-up is the port.
    $opened = $1 if $line =~ /^Opening IP socket: [0-9.]+:([0-9]+)\s*$/;
    if ($line =~ /^--- Common Initialization Complete ---/) {
      $done = 1;
      if (defined $port_file && open(my $fh, '>', "$port_file.tmp")) {
        print $fh "$opened\n";
        close($fh);
        rename("$port_file.tmp", $port_file);
      }
    }
  }
  $line =~ s/^\[bipops/ [bipops/;
  print $line;
}

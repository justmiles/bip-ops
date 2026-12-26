#!/usr/bin/perl
# Space Engineers settings writer, driven by SE_* environment variables.
#
#   se-config.pl cfg <SpaceEngineers-Dedicated.cfg>   write the server config
#   se-config.pl world <Saves/<world>/Sandbox_config.sbc>   patch an existing world
#   se-config.pl mods <premade>/Sandbox_config.sbc     set only the mod list
#
# Where the server reads each setting (decompiled from 01.211):
# - The .cfg is read at every start: server name, world name, port, password,
#   admins, bans, Steam group, and which world to load (LoadWorld) or create
#   (PremadeCheckpointPath). Its <SessionSettings> are used only when a new
#   world is created.
# - An existing world takes its session settings and mod list from its own
#   Sandbox_config.sbc. So the world mode patches the managed keys there.
#
# Values are checked here; a bad value prints a warning and falls back to the
# default. The password is never printed.
use strict;
use warnings;
use Digest::SHA qw(hmac_sha1);
use MIME::Base64 qw(encode_base64 decode_base64);

my ($mode, $file) = @ARGV;
die "usage: $0 cfg|world|mods <file>\n" unless $mode && $file;

sub warnf { print STDERR "WARNING: ", @_, "\n" }

sub esc {
  my $s = shift // '';
  $s =~ s/&/&amp;/g; $s =~ s/</&lt;/g; $s =~ s/>/&gt;/g; $s =~ s/"/&quot;/g; $s =~ s/'/&apos;/g;
  $s =~ s/[\x00-\x08\x0b\x0c\x0e-\x1f]//g;
  return $s;
}

sub env_str { my ($n, $d) = @_; my $v = $ENV{$n}; return (defined $v && $v ne '') ? $v : $d }

sub env_int {
  my ($n, $d, $min, $max) = @_;
  my $v = $ENV{$n};
  return $d if !defined $v || $v eq '';
  if ($v !~ /^\d+$/ || $v < $min || $v > $max) { warnf("$n='$v' is not a whole number from $min to $max; using $d"); return $d }
  return $v + 0;
}

sub env_num {
  my ($n, $d, $min, $max) = @_;
  my $v = $ENV{$n};
  return $d if !defined $v || $v eq '';
  if ($v !~ /^\d+(\.\d+)?$/ || $v < $min || $v > $max) { warnf("$n='$v' is not a number from $min to $max; using $d"); return $d }
  return $v + 0;
}

sub env_enum {
  my ($n, $d, %map) = @_;
  my $v = $ENV{$n};
  return $map{$d} if !defined $v || $v eq '';
  my $k = lc $v; $k =~ s/[\s-]/_/g;
  return $map{$k} if exists $map{$k};
  warnf("$n='$v' is not one of: " . join(', ', sort keys %map) . "; using $d");
  return $map{$d};
}

sub steam_ids {
  my $n = shift;
  my @ids;
  for my $id (split /[\s,;]+/, $ENV{$n} // '') {
    next if $id eq '';
    if ($id !~ /^7656\d{13}$/) { warnf("$n: ignoring '$id' (not a 17-digit SteamID64)"); next }
    push @ids, $id unless grep { $_ eq $id } @ids;
  }
  return @ids;
}

# Settings that apply to new and existing worlds (element name => value).
sub session_settings {
  my $limits = env_enum('SE_BLOCK_LIMITS', 'none',
    none => 'NONE', global => 'GLOBALLY', globally => 'GLOBALLY',
    per_faction => 'PER_FACTION', per_player => 'PER_PLAYER');
  return (
    GameMode                => env_enum('SE_GAME_MODE', 'survival', survival => 'Survival', creative => 'Creative'),
    MaxPlayers              => env_int('SE_MAX_PLAYERS', 8, 2, 64),
    AutoSaveInMinutes       => env_int('SE_AUTOSAVE_MINUTES', 5, 1, 1440),
    WorldSizeKm             => env_int('SE_WORLD_SIZE_KM', 0, 0, 1000000),
    BlockLimitsEnabled      => $limits,
    TotalPCU                => env_int('SE_TOTAL_PCU', 600000, 1000, 100000000),
    MaxBlocksPerPlayer      => env_int('SE_MAX_BLOCKS_PER_PLAYER', 100000, 0, 100000000),
    MaxGridSize             => env_int('SE_MAX_GRID_SIZE', 50000, 0, 100000000),
    InventorySizeMultiplier => env_num('SE_INVENTORY_MULTIPLIER', 3, 1, 100),
    RefinerySpeedMultiplier => env_num('SE_REFINERY_SPEED', 3, 1, 100),
    AssemblerSpeedMultiplier => env_num('SE_ASSEMBLER_SPEED', 3, 1, 100),
    EnableSaving            => 'true',
  );
}

# SE_MODS: Workshop ids, comma or space separated. Empty leaves the world's
# list alone; "none" clears it. Returns undef for "leave alone".
sub mods_xml {
  my $raw = $ENV{SE_MODS} // '';
  $raw =~ s/^\s+|\s+$//g;
  return undef if $raw eq '';
  return "  <Mods />\n" if lc $raw eq 'none';
  my @ids;
  for my $id (split /[\s,;]+/, $raw) {
    $id = $1 if $id =~ /[?&]id=(\d+)/;  # accept a pasted Workshop URL
    if ($id !~ /^\d{6,20}$/) { warnf("SE_MODS: ignoring '$id' (not a Workshop id)"); next }
    push @ids, $id unless grep { $_ eq $id } @ids;
  }
  return "  <Mods />\n" unless @ids;
  my $x = "  <Mods>\n";
  $x .= "    <ModItem FriendlyName=\"\">\n      <Name>$_.sbm</Name>\n      <PublishedFileId>$_</PublishedFileId>\n"
      . "      <PublishedServiceName>Steam</PublishedServiceName>\n    </ModItem>\n" for @ids;
  return $x . "  </Mods>\n";
}

sub slurp { my $f = shift; open(my $fh, '<:raw', $f) or return undef; local $/; my $s = <$fh>; close $fh; return $s }

sub spew {
  my ($f, $s) = @_;
  open(my $fh, '>:raw', "$f.tmp") or die "write $f.tmp: $!\n";
  print $fh $s; close $fh or die "close $f.tmp: $!\n";
  rename("$f.tmp", $f) or die "rename $f: $!\n";
}

# Set <key>value</key> inside $$region, adding it at the end when missing.
sub set_key {
  my ($region, $key, $value) = @_;
  my $v = esc($value);
  return if $$region =~ s{<\Q$key\E\s*/>|<\Q$key\E>[^<]*</\Q$key\E>}{<$key>$v</$key>};
  $$region =~ s{(\s*)$}{\n    <$key>$v</$key>$1};
}

# PBKDF2-HMAC-SHA1, 10000 rounds, 20 bytes: what MyConfigDedicated.SetPassword does.
sub pbkdf2_sha1 {
  my ($pass, $salt) = @_;
  my $u = hmac_sha1($salt . pack('N', 1), $pass);
  my $t = $u;
  for (2 .. 10000) { $u = hmac_sha1($u, $pass); $t ^= $u }
  return $t;
}

sub patch_settings {
  my ($xml) = @_;
  my %s = session_settings();
  $xml =~ s{(<Settings\b[^>]*>)(.*?)(</Settings>)}{
    my ($open, $body, $close) = ($1, $2, $3);
    set_key(\$body, $_, $s{$_}) for sort keys %s;
    $open . $body . $close
  }se or die "no <Settings> block in $file\n";
  return $xml;
}

sub patch_mods {
  my ($xml) = @_;
  my $mods = mods_xml();
  return $xml unless defined $mods;
  $xml =~ s{[ \t]*<Mods\s*/>\s*\n|[ \t]*<Mods>.*?</Mods>\s*\n}{$mods}s
    or $xml =~ s{(</Settings>\s*\n)}{$1$mods}s
    or die "cannot place <Mods> in $file\n";
  return $xml;
}

if ($mode eq 'world') {
  my $xml = slurp($file) // die "cannot read $file\n";
  spew($file, patch_mods(patch_settings($xml)));
  exit 0;
}

if ($mode eq 'mods') {
  my $xml = slurp($file) // die "cannot read $file\n";
  spew($file, patch_mods($xml));
  exit 0;
}

die "unknown mode '$mode'\n" unless $mode eq 'cfg';

my $old = slurp($file) // '';
# Bans and reserved slots are written by the server (in-game ban); keep them.
my ($banned)   = $old =~ m{(<Banned\s*/>|<Banned>.*?</Banned>)}s;
my ($reserved) = $old =~ m{(<Reserved\s*/>|<Reserved>.*?</Reserved>)}s;
$banned   //= '<Banned />';
$reserved //= '<Reserved />';

my %s = session_settings();
my $settings = join '', map { "    <$_>" . esc($s{$_}) . "</$_>\n" } sort keys %s;

my @admins = steam_ids('SE_ADMIN_STEAMIDS');
my $admins = @admins
  ? "<Administrators>\n" . join('', map { "    <unsignedLong>$_</unsignedLong>\n" } @admins) . "  </Administrators>"
  : '<Administrators />';

my $password = $ENV{SE_PASSWORD} // '';
my $pw = '';
if ($password ne '') {
  open(my $r, '<:raw', '/dev/urandom') or die "urandom: $!\n";
  read($r, my $salt, 16) == 16 or die "urandom: short read\n";
  close $r;
  utf8::encode($password) if utf8::is_utf8($password);
  my $hash = pbkdf2_sha1($password, $salt);
  $pw = "  <ServerPasswordHash>" . encode_base64($hash, '') . "</ServerPasswordHash>\n"
      . "  <ServerPasswordSalt>" . encode_base64($salt, '') . "</ServerPasswordSalt>\n";
}

my $group = env_str('SE_STEAM_GROUP_ID', '0');
if ($group !~ /^\d{1,20}$/) { warnf("SE_STEAM_GROUP_ID='$group' is not a numeric Steam group id; using none"); $group = 0 }

my $world   = $ENV{SE_WORLD_NAME} or die "SE_WORLD_NAME is not set\n";
my $premade = $ENV{SE_PREMADE_PATH} // '';
my $port    = env_int('SE_PORT', 27016, 1, 65535);

my $cfg = <<"XML";
<?xml version="1.0"?>
<MyConfigDedicated xmlns:xsd="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <SessionSettings>
$settings  </SessionSettings>
  <LoadWorld>Z:\\game\\se-data\\Saves\\${\ esc($world)}</LoadWorld>
  <IP>0.0.0.0</IP>
  <SteamPort>8766</SteamPort>
  <ServerPort>$port</ServerPort>
  $admins
  $banned
  <GroupID>$group</GroupID>
  <ServerName>${\ esc(env_str('SE_SERVER_NAME', 'BipOps Space Engineers Server'))}</ServerName>
  <WorldName>${\ esc($world)}</WorldName>
  <ServerDescription>${\ esc(env_str('SE_DESCRIPTION', ''))}</ServerDescription>
  <MessageOfTheDay>${\ esc(env_str('SE_MOTD', ''))}</MessageOfTheDay>
  <PauseGameWhenEmpty>false</PauseGameWhenEmpty>
  <AutoRestartEnabled>false</AutoRestartEnabled>
  <AutoUpdateEnabled>false</AutoUpdateEnabled>
  <IgnoreLastSession>true</IgnoreLastSession>
  <PremadeCheckpointPath>${\ esc($premade)}</PremadeCheckpointPath>
$pw  $reserved
  <RemoteApiEnabled>false</RemoteApiEnabled>
  <NetworkType>steam</NetworkType>
</MyConfigDedicated>
XML
spew($file, $cfg);

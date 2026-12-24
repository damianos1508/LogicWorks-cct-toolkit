#!/usr/bin/perl
# lw-offen: Pins ohne Verbindung und Netze mit nur einem Anschluss finden - in allen Ebenen (oberste + Bausteine)
#   perl lw-offen.pl <datei.cct> [weitere.cct ...]      Exit-Code 1, wenn etwas offen ist
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use LWcct;
use List::Util qw(uniq);

LWcct::options('perl lw-offen.pl <datei.cct> [weitere.cct ...]', [1]);

my $total = 0;
for my $file (@ARGV) {
  my @findings = open_pins(LWcct::load($file));
  $total += @findings;
  printf "%-28s %s\n", $file =~ s{.*/}{}r, @findings ? @findings . ' offen' : 'alles angeschlossen';
  print "    $_\n" for @findings;
}
exit($total ? 1 : 0);

sub open_pins {
  my ($m) = @_;
  my @findings;
  for my $circuit (grep { $_->{owner} !~ /^inst:/ } @{ $m->{circuits} }) {
    my $level = level_name($m, $circuit);
    for my $device (LWcct::devices($circuit)) {
      my $type = LWcct::type_of($m, $device) or next;
      next if $type->{name} eq 'Breakout';
      push @findings, map { "$level: $_" }
        map { pin_finding($circuit, $device, $type, $_) } 1 .. @{ $type->{pins} };
    }
  }
  return uniq(@findings);
}

sub level_name {
  my ($m, $circuit) = @_;
  my ($key) = $circuit->{owner} =~ /^type:(.*)/ or return 'oben';
  return "Baustein $m->{types}{$key}{name}";
}

sub pin_finding {
  my ($circuit, $device, $type, $number) = @_;
  my $label = "$type->{name} " . LWcct::dev_name($device) . ".$type->{pins}[ $number - 1 ]{name}";
  my $net   = $circuit->{pin2net}{"$device->{id}.$number"} or return "$label ohne Verbindung";
  return @{ $net->{pins} } == 1 ? 'Netz ' . LWcct::net_name($net) . " hat nur den Pin $label" : ();
}

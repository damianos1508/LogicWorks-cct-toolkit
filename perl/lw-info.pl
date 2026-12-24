#!/usr/bin/perl
# lw-info: Bauteile und Netzliste einer LogicWorks-Schaltung ausgeben
#   perl lw-info.pl <datei.cct> [--types] [--all]
#   --types  Bauteiltypen mit Pins auflisten
#   --all    auch Unterschaltungen (Typ-Definitionen und Instanzkopien) ausgeben
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use LWcct;

my %option = LWcct::options('perl lw-info.pl <datei.cct> [--types] [--all]', 1, 'types', 'all');
my $m      = LWcct::load($ARGV[0]);

print_types() if $option{types};
for my $circuit (@{ $m->{circuits} }) {
  next unless $option{all} || $circuit->{owner} eq 'top';
  my @devices = LWcct::devices($circuit);
  printf "\n== Schaltung: %s  (%d Bauteile, %d Netze)\n", $circuit->{owner}, scalar @devices, scalar @{ $circuit->{nets} };
  print "-- Bauteile\n";
  print_device($_) for @devices;
  print "-- Netze\n";
  print_net($circuit, $_) for @{ $circuit->{nets} };
  next unless @{ $circuit->{buses} };
  print "-- Busse (die Signale sind ueber ihre Netznamen verbunden; der Bus buendelt sie nur zeichnerisch)\n";
  print_bus($circuit, $_) for @{ $circuit->{buses} };
}

sub print_types {
  print "== Typen\n";
  for my $type (sort { $a->{name} cmp $b->{name} } LWcct::types($m)) {
    my @pins = map { $_->{name} . ($_->{out} ? '(aus)' : '') } @{ $type->{pins} };
    printf "  %-26s [%s]  %s\n", $type->{name}, $type->{key}, "@pins";
  }
  return;
}

sub print_device {
  my ($device) = @_;
  printf "  #%-4s %-24s %-8s W(%s)%s\n", $device->{id}, $device->{tname}, $device->{name} // '',
    LWcct::hex_list($device->{x}, $device->{y}), $device->{flags} ? " I$device->{flags}" : '';
  return;
}

sub print_net {
  my ($circuit, $net) = @_;
  my $level = defined $net->{level} ? "   [Pegel $net->{level}]" : '';
  printf "  N%-4s %-10s %s%s\n", $net->{id}, $net->{name} // '-',
    join('  ', map { pin_label($circuit, $_) } @{ $net->{pins} }), $level;
  return;
}

# Anschluss als "#id[Name](Typ).Pin", bei Breakouts mit dem Signalnamen statt des Pinnamens
sub pin_label {
  my ($circuit, $pin) = @_;
  my $device = $circuit->{dev}{ $pin->{dev} } or return "?#$pin->{dev}.p$pin->{pin}";
  my $name   = LWcct::pin_name($m, $device, $pin->{pin});
  $name = $pin->{label} // $name if $device->{tname} eq 'Breakout';
  return LWcct::dev_label($device) . "($device->{tname}).$name";
}

sub print_bus {
  my ($circuit, $bus) = @_;
  my @breakouts = map { $circuit->{dev}{ $_->{dev} } // { id => "?$_->{dev}" } } @{ $bus->{pins} };
  printf "  Bus%-3s Signale: %s\n         Breakouts: %s\n", $bus->{id},
    join(' ', map { LWcct::net_name($_) } @{ $bus->{members} }), join('  ', map { LWcct::dev_label($_) } @breakouts);
  return;
}

#!/usr/bin/perl
# lw-info: Bauteile und Netzliste einer LogicWorks-Schaltung ausgeben
#   perl lw-info.pl <datei.cct> [--types] [--all]
#   --types  Bauteiltypen mit Pins auflisten
#   --all    auch Unterschaltungen (Typ-Definitionen und Instanzkopien) ausgeben
use strict; use warnings; use FindBin; use lib $FindBin::Bin; use LWcct;
my $file = shift or die "Aufruf: perl lw-info.pl <datei.cct> [--types] [--all]\n";
my %o = map { $_ => 1 } @ARGV;
my $m = LWcct::load($file);
if ($o{'--types'}) {
  print "== Typen\n";
  for my $t (sort { $a->{name} cmp $b->{name} } values %{ $m->{types} }) {
    printf "  %-26s [%s]  %s\n", $t->{name}, $t->{key}, join(" ", map { $_->{name} . ($_->{out} ? "(aus)" : "") } @{ $t->{pins} });
  }
}
for my $c (@{ $m->{circuits} }) {
  next unless $o{'--all'} || $c->{owner} eq 'top';
  print "\n== Schaltung: $c->{owner}  (", scalar(@{ $c->{devorder} }), " Bauteile, ", scalar(@{ $c->{nets} }), " Netze)\n";
  print "-- Bauteile\n";
  for my $id (@{ $c->{devorder} }) { my $d = $c->{dev}{$id};
    printf "  #%-4s %-24s %-8s W(%s %s)%s\n", $id, $d->{tname}, ($d->{name} // ''), LWcct::hxs($d->{x}), LWcct::hxs($d->{y}), ($d->{flags} ? " I$d->{flags}" : ''); }
  print "-- Netze\n";
  for my $n (@{ $c->{nets} }) {
    my @p = map { my $d = $c->{dev}{ $_->{dev} }; my $pn = $d ? LWcct::pin_name($m, $d, $_->{pin}) : "p$_->{pin}";
      ($d ? LWcct::dev_label($d) . "(" . $d->{tname} . ")" : "?#$_->{dev}") . "." . ($d && $d->{tname} eq 'Breakout' && defined $_->{label} ? $_->{label} : $pn) } @{ $n->{pins} };
    printf "  N%-4s %-10s %s%s\n", $n->{id}, ($n->{name} // '-'), join("  ", @p), (defined $n->{level} ? "   [Pegel $n->{level}]" : '');
  }
  if (@{ $c->{buses} }) {
    print "-- Busse (die Signale sind ueber ihre Netznamen verbunden; der Bus buendelt sie nur zeichnerisch)\n";
    for my $b (@{ $c->{buses} }) {
      printf "  Bus%-3s Signale: %s\n         Breakouts: %s\n", $b->{id}, join(' ', map { $_->{name} // "N$_->{id}" } @{ $b->{members} }),
        join('  ', map { my $d = $c->{dev}{ $_->{dev} }; $d ? LWcct::dev_label($d) : "?#$_->{dev}" } @{ $b->{pins} });
    }
  }
}

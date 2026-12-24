#!/usr/bin/perl
# lw-funk: "Funkverbindungen" finden - Pins, die nur ueber den Netznamen (oder gar nicht sichtbar) verbunden sind.
#   perl lw-funk.pl <datei.cct> [--all] [--inst]
#   --all   auch Netze mit Bus/Breakout einzeln auflisten
#   --inst  auch die Instanzkopien in den Bauteilen pruefen
# Je Netz und Ebene: Gruppen (= gezeichnete Teilstuecke) zaehlen und in jeder Gruppe pruefen, ob alle Pin-Enden
# ueber Leitungsstuecke zusammenhaengen. Ein Netz mit mehr als einer Gruppe ist per Namen verbunden ("Funk").
# Netze an Breakouts gelten als Bus-Signale (LogicWorks verbindet sie ueber den gezeichneten Bus) und werden getrennt
# gezaehlt. Ein Teilstueck eines Bus-Signals ohne eigenen Breakout ist dagegen nur per Namen verbunden.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use LWcct;
use LWdrawing;
use LWunion;
use List::Util qw(uniq);

my %option = LWcct::options('perl lw-funk.pl <datei.cct> [--all] [--inst]', 1, 'all', 'inst');
my $m      = LWcct::load($ARGV[0]);
my %count  = (by_name => 0, split => 0, bus => 0);

for my $circuit (@{ $m->{circuits} }) {
  next if $circuit->{owner} =~ /^inst:/ && !$option{inst};
  my @findings = map { check_net($circuit, $_) } @{ $circuit->{nets} };
  print "== $circuit->{owner}", @findings ? '' : ': alles gezeichnet', "\n", map { "  $_\n" } @findings;
}
printf "Summe: %d Netze per Namen verbunden, %d nicht zusammenhaengend, %d Bus-Signale (ueber Breakouts)\n",
  @count{qw(by_name split bus)};

sub check_net {
  my ($circuit, $net) = @_;
  my $pins = @{ $net->{pins} };
  return if $pins < 2;
  my $name   = LWcct::net_name($net);
  my @groups = @{ $net->{groups} };
  my @findings;
  if (my $broken = grep { !is_connected($_) } @groups) {
    $count{split}++;
    push @findings, "NICHT ZUSAMMENHAENGEND  $name ($broken Gruppe(n) mit getrennten Teilen)";
  }
  my @without_breakout = grep { !has_breakout($circuit, $_) } @groups;
  my $is_bus           = @without_breakout < @groups;
  my $loose            = grep { @{ $_->{pins} } } @without_breakout;
  if ($is_bus && $loose) {
    $count{by_name}++;
    push @findings, "PER NAMEN (Funk)      $name: $loose Teilstueck(e) ohne Leitung zum Bus";
  }
  elsif ($is_bus && @groups > 1) {
    $count{bus}++;
    push @findings, "Bus-Signal            $name (" . @groups . ' Gruppen)' if $option{all};
  }
  elsif (@groups > 1) {
    $count{by_name}++;
    push @findings, "PER NAMEN (Funk)      $name: " . @groups . " Gruppen, $pins Pins";
  }
  return @findings;
}

sub has_breakout {
  my ($circuit, $group) = @_;
  return grep { $_ && $_->{tname} eq 'Breakout' } map { $circuit->{dev}{ $_->{dev} } } @{ $group->{pins} };
}

# Haengen alle Pins der Gruppe ueber Leitungsstuecke oder direkt ueber ihre Stummel zusammen?
sub is_connected {
  my ($group) = @_;
  my @entries = LWcct::split_entries(LWcct::raw($m, $group->{node}));
  my @wires   = map { LWcct::segments($_) } grep { /^\(=/ } @entries;
  my @stubs   = map { LWcct::segments($_) } grep { /^\(>/ } @entries;
  my $sets    = LWunion->new;
  join_touching($sets, \@wires, \@stubs);
  return 1 >= uniq map { $sets->find("stub$_") } 0 .. $#stubs;
}

sub join_touching {
  my ($sets, $wires, $stubs) = @_;
  for my $i (0 .. $#$wires) {
    for my $j ($i + 1 .. $#$wires) {
      $sets->join_sets("wire$i", "wire$j") if touch($wires->[$i], $wires->[$j]);
    }
  }
  for my $k (0 .. $#$stubs) {
    for my $i (0 .. $#$wires) {
      $sets->join_sets("stub$k", "wire$i") if grep { LWdrawing::lies_on($_, $wires->[$i]) } LWdrawing::ends($stubs->[$k]);
    }
    for my $l ($k + 1 .. $#$stubs) {
      $sets->join_sets("stub$k", "stub$l") if share_end($stubs->[$k], $stubs->[$l]);
    }
  }
  return;
}

# ein Ende des einen Stuecks liegt auf dem anderen
sub touch {
  my ($first, $second) = @_;
  return grep({ LWdrawing::lies_on($_, $second) } LWdrawing::ends($first))
    || grep({ LWdrawing::lies_on($_, $first) } LWdrawing::ends($second));
}

sub share_end {
  my ($first, $second) = @_;
  my %end = map { ("@$_" => 1) } LWdrawing::ends($first);
  return grep { $end{"@$_"} } LWdrawing::ends($second);
}

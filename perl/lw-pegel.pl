#!/usr/bin/perl
# lw-pegel: Anfangszustand in eine .cct schreiben (gespeicherte Netzpegel)
#
#   perl lw-pegel.pl <ein.cct> <aus.cct> --time T [--set ... und weitere Optionen von lw-sim]
#
# LogicWorks rechnet beim Oeffnen nichts neu aus: Jedes Netz behaelt den gespeicherten Pegel, ein Gatter wird erst
# neu berechnet, wenn sich einer seiner Eingaenge aendert. Eine frisch mit lw-build erzeugte Datei hat keine Pegel,
# deshalb zeigen alle Anzeigen "Z", bis jeder Schalter einmal umgelegt wurde.
# Dieses Skript simuliert die Schaltung mit lw-sim bis zur Zeit T und speichert den Pegel jedes benannten Netzes
# der obersten Ebene als (`3 L L 3 L 3).
# L: 0, 1, 2 = Z (nie getrieben). Ein Netz, das bei T unbekannt (X) ist,
# bleibt unveraendert und wird gemeldet.
# Die --set-Werte zur Zeit T werden als Schalterstellung gespeichert (Schalter zeigen den Pegel ihres Netzes).
#
# Nur die oberste Ebene: Pegel in Bausteinen haelt LogicWorks nicht. Es baut jede Instanz beim Oeffnen neu, ihre
# Flipflops starten als X (geprueft 2026-12-12, auch mit vollstaendiger Instanzkopie samt Pegeln). Deshalb brauchen
# Bausteine mit Speicher einen CLR- bzw. Reset-Eingang, den man nach dem Oeffnen einmal betaetigt.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use LWcct;
use List::Util qw(uniq);

my %LEVEL = (0 => 0, 1 => 1, Z => 2);

my ($in, $out, @sim_options) = @ARGV;
die "Aufruf: perl lw-pegel.pl <ein.cct> <aus.cct> --time T [--set REF=V\@T,...]\n" unless @sim_options;
LWcct::refuse_overwrite($out, $in);
my ($time) = "@sim_options" =~ /--time (\d+)/ or die "--time T fehlt\n";

my $m     = LWcct::load($in);
my @named = grep { defined $_->{name} } @{ $m->{top}{nets} };
my @nets  = grep { $_->{name} !~ /[\s,]/ } @named;    # lw-sim trennt Namen mit Komma und Spalten mit Leerzeichen
my @names = uniq map { $_->{name} } @nets;
my %value = simulated_values(@names);
my @known   = grep { exists $LEVEL{ $value{ $_->{name} } } } @nets;
my @unknown = grep { !exists $LEVEL{ $value{ $_->{name} } } } @nets;
LWcct::save($out, LWcct::apply_edits($m->{raw}, map { level_edit($_, $LEVEL{ $value{ $_->{name} } }) } @known));

printf "%d Netzpegel gespeichert (Zustand bei t=%d): %s\n", scalar @known, $time, join(' ', map { "$_=$value{$_}" } @names);
print 'unbekannt (X), nicht gespeichert: ', join(' ', map { $_->{name} } @unknown), "\n" if @unknown;
my @skipped = uniq map { $_->{name} } grep { $_->{name} =~ /[\s,]/ } @named;
print 'Name mit Leerzeichen oder Komma, nicht gespeichert: ', join(', ', @skipped), "\n" if @skipped;
print "geschrieben: $out\n";

# Werte der Netze zur Zeit $time aus der Tabelle von lw-sim
sub simulated_values {
  my (@names) = @_;
  # eigene Namen zuerst: ein --watch oder --bus des Nutzers haengt weitere Spalten an
  my @command = ($^X, "$FindBin::Bin/lw-sim.pl", $in, '--watch', join(',', @names), @sim_options, '--sample', "$time,$time");
  open my $sim, '-|', @command or die "lw-sim: $!\n";
  my @lines = <$sim>;
  close $sim or die "lw-sim fehlgeschlagen\n";
  my ($last) = grep { /^\s*$time\s/ } @lines;
  die "lw-sim lieferte keine Zeile fuer t=$time\n" unless $last;
  my (undef, @values) = split ' ', $last;
  my %value;
  @value{@names} = @values;
  return %value;
}

# Pegel-Eintrag eines Netzes ersetzen oder vor seiner Zeichnung einfuegen (ueber die Stelle in der Datei, nie ueber
# die Netznummer: die gibt es je Ebene)
sub level_edit {
  my ($net, $level) = @_;
  my $entry = LWcct::entry('`', "3 $level $level 3 $level 3");
  my $old   = LWcct::kid($net->{node}, '`');
  return $old ? LWcct::replace_node($old, $entry) : [ $net->{atnode}{start}, 0, $entry ];
}

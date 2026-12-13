#!/usr/bin/perl
# lw-pegel: Anfangszustand in eine .cct schreiben (gespeicherte Netzpegel)
#
#   perl lw-pegel.pl <ein.cct> <aus.cct> --time T [--set ... wie lw-sim]
#
# LogicWorks rechnet beim Oeffnen nichts neu aus: Jedes Netz behaelt den gespeicherten Pegel, ein Gatter wird erst
# neu berechnet, wenn sich einer seiner Eingaenge aendert. Eine frisch mit lw-build erzeugte Datei hat keine Pegel,
# deshalb zeigen alle Anzeigen "Z", bis jeder Schalter einmal umgelegt wurde.
# Dieses Skript simuliert die Schaltung mit lw-sim bis zur Zeit T und speichert den Pegel jedes benannten Netzes
# der obersten Ebene als (`3 L L 3 L 3).
# L: 0, 1, 2 = Z (nie getrieben). Ein Netz, das bei T unbekannt (X) ist,
# bleibt unveraendert und wird gemeldet.
# Die --set-Werte zur Zeit T werden als Schalterstellung gespeichert (Schalter zeigen den Pegel ihres Netzes).
use strict; use warnings; use FindBin; use lib $FindBin::Bin; use LWcct;
my ($in, $out, @opt) = @ARGV;
die "Aufruf: perl lw-pegel.pl <ein.cct> <aus.cct> --time T [--set REF=V\@T,...]\n" unless $in && $out && @opt;
LWcct::nicht_ueberschreiben($out, $in);
my ($T) = join(' ', @opt) =~ /--time (\d+)/ or die "--time T fehlt\n";

my $m = LWcct::load($in); my $raw = $m->{raw};
# Nur die oberste Ebene: Pegel in Bausteinen haelt LogicWorks nicht. Es baut jede Instanz beim Oeffnen neu, ihre
# Flipflops starten als X (geprueft 2026-12-12, auch mit vollstaendiger Instanzkopie samt Pegeln). Deshalb brauchen
# Bausteine mit Speicher einen CLR- bzw. Reset-Eingang, den man nach dem Oeffnen einmal betaetigt.
my @ziel = map { [ $_, $_->{name} ] } grep { defined $_->{name} } @{ $m->{top}{nets} };
my @keys = do { my %s; grep { !$s{$_}++ } map { $_->[1] } @ziel };
my @cmd = ($^X, "$FindBin::Bin/lw-sim.pl", $in, @opt, '--watch', join(',', @keys), '--sample', "$T,$T");
open my $p, '-|', @cmd or die "lw-sim: $!\n"; my @lines = <$p>; close $p;
my ($head) = grep { /^\s+t\s/ } @lines; my ($last) = grep { /^\s*$T\s/ } @lines;
die "lw-sim lieferte keine Zeile fuer t=$T\n" unless $head && $last;
my @h = split ' ', $head; my @v = split ' ', $last; my %val; @val{ @h[1 .. $#h] } = @v[1 .. $#v];

my (@patch, @x);
for my $z (@ziel) { my ($n, $k) = @$z; my $s = $val{$k} // next;
  my $l = $s eq '0' ? 0 : $s eq '1' ? 1 : $s eq 'Z' ? 2 : undef;
  unless (defined $l) { push @x, $k; next }
  my $bt = LWcct::kid($n->{node}, '`');   # Netz ueber seine Stelle in der Datei, nie ueber die Nummer: die gibt es je Ebene
  push @patch, $bt ? [ $bt->{start}, $bt->{end} - $bt->{start} ] : [ $n->{atnode}{start}, 0 ]; push @{ $patch[-1] }, "(`3 $l $l 3 $l 3)" }
substr($raw, $_->[0], $_->[1]) = $_->[2] for sort { $b->[0] <=> $a->[0] } @patch;
LWcct::load_raw($raw);
open my $o, '>:raw', $out or die "$out: $!\n"; print $o $raw; close $o;
printf "%d Netzpegel gespeichert (Zustand bei t=%d): %s\n", scalar @patch, $T, join(' ', map { "$_=$val{$_}" } grep { defined $val{$_} } @keys);
print "unbekannt (X), nicht gespeichert: @x\n" if @x;
print "geschrieben: $out\n";

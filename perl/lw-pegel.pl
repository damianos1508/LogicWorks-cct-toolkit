#!/usr/bin/perl
# lw-pegel: Anfangszustand in eine .cct schreiben (gespeicherte Netzpegel)
#
#   perl lw-pegel.pl <ein.cct> <aus.cct> --time T [--set ... wie lw-sim]
#
# LogicWorks rechnet beim Oeffnen nichts neu aus: Jedes Netz behaelt den gespeicherten Pegel, ein Gatter wird erst
# neu berechnet, wenn sich einer seiner Eingaenge aendert. Eine frisch mit lw-build erzeugte Datei hat keine Pegel,
# deshalb zeigen alle Anzeigen "Z", bis jeder Schalter einmal umgelegt wurde.
# Dieses Skript simuliert die Schaltung mit lw-sim bis zur Zeit T und speichert den Pegel jedes benannten Netzes
# der obersten Ebene als (`3 L L 3 L 3). L: 0, 1, 2 = Z (nie getrieben). Ein Netz, das bei T unbekannt (X) ist,
# bleibt unveraendert und wird gemeldet.
# Die --set-Werte zur Zeit T werden als Schalterstellung gespeichert (Schalter zeigen den Pegel ihres Netzes).
use strict; use warnings; use FindBin; use lib $FindBin::Bin; use LWcct;
my ($in, $out, @opt) = @ARGV;
die "Aufruf: perl lw-pegel.pl <ein.cct> <aus.cct> --time T [--set REF=V\@T,...]\n" unless $in && $out && @opt;
my ($T) = join(' ', @opt) =~ /--time (\d+)/ or die "--time T fehlt\n";

my $m = LWcct::load($in); my $raw = $m->{raw};
my @names = do { my %s; grep { !$s{$_}++ } map { $_->{name} // () } @{ $m->{top}{nets} } };
my @cmd = ($^X, "$FindBin::Bin/lw-sim.pl", $in, @opt, '--watch', join(',', @names), '--sample', "$T,$T");
open my $p, '-|', @cmd or die "lw-sim: $!\n"; my @lines = <$p>; close $p;
my ($head) = grep { /^\s+t\s/ } @lines; my ($last) = grep { /^\s*$T\s/ } @lines;
die "lw-sim lieferte keine Zeile fuer t=$T\n" unless $head && $last;
my @h = split ' ', $head; my @v = split ' ', $last; my %val; @val{ @h[1 .. $#h] } = @v[1 .. $#v];

my (@patch, @x);
for my $n (@{ $m->{top}{nets} }) {
  next unless defined $n->{name}; my $s = $val{ $n->{name} } // next;
  my $l = $s eq '0' ? 0 : $s eq '1' ? 1 : $s eq 'Z' ? 2 : undef;
  unless (defined $l) { push @x, $n->{name}; next }
  pos($raw) = 0; $raw =~ /\(B$n->{id}(?=[(])/g or die "Netz $n->{name} (B$n->{id}) nicht gefunden\n"; my $at = pos($raw);
  my $len = substr($raw, $at, 2) eq '(`' ? index($raw, ')', $at) + 1 - $at : 0;
  push @patch, [ $at, $len, "(`3 $l $l 3 $l 3)" ];
}
substr($raw, $_->[0], $_->[1]) = $_->[2] for sort { $b->[0] <=> $a->[0] } @patch;
LWcct::load_raw($raw);
open my $o, '>:raw', $out or die "$out: $!\n"; print $o $raw; close $o;
printf "%d Netzpegel gespeichert (Zustand bei t=%d): %s\n", scalar @patch, $T, join(' ', map { "$_=$val{$_}" } grep { defined $val{$_} } @names);
print "unbekannt (X), nicht gespeichert: @x\n" if @x;
print "geschrieben: $out\n";

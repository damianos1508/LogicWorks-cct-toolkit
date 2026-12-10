#!/usr/bin/perl
# lw-teil: Bauplan auf das Innere einer Unterschaltung anwenden (statt auf die oberste Ebene)
#
#   perl lw-teil.pl <ein.cct> <Typname der Unterschaltung> <bauplan.txt> <aus.cct>
#
# Ablauf: Die Schaltung in der Typdefinition wird voruebergehend zur obersten Ebene gemacht, lw-build wendet
# den Bauplan an, das Ergebnis kommt zurueck in die Typdefinition. Instanzkopien der Unterschaltung (die
# LogicWorks beim Speichern zusaetzlich im Bauteil ablegt) werden entfernt; LogicWorks erzeugt sie beim
# naechsten Speichern neu aus der Typdefinition (so sahen auch aeltere, von LogicWorks gespeicherte Dateien aus).
# Achtung: Die Anschluesse (Ports) der Unterschaltung duerfen nicht veraendert werden - das Symbol bleibt gleich.
use strict; use warnings; use FindBin; use lib $FindBin::Bin; use LWcct; use File::Temp qw(tempfile);

my ($in, $typ, $plan, $out) = @ARGV;
die "Aufruf: perl lw-teil.pl <ein.cct> <Typname> <bauplan.txt> <aus.cct>\n" unless $out;
die "Ausgabe darf nicht die Eingabe sein\n" if lc $in eq lc $out;
my $m = LWcct::load($in);
my ($t) = grep { $_->{name} eq $typ } values %{ $m->{types} } or die "Typ '$typ' nicht gefunden\n";
my $tE = LWcct::kid($t->{node}, 'E') or die "Typ '$typ' enthaelt keine Schaltung\n";
my $F = $m->{root}{kids}[0]; my ($topE) = grep { $_->{tag} eq 'E' } @{ $F->{kids} };
my $raw = $m->{raw};

# 1. Hilfsdatei: oberste Schaltung := Schaltung der Unterschaltung
my $tmp = $raw; substr($tmp, $topE->{start}, $topE->{end} - $topE->{start}) = LWcct::raw($m, $tE);
my ($fh1, $f1) = tempfile(SUFFIX => '.cct', UNLINK => 1); binmode $fh1; print $fh1 $tmp; close $fh1;
my ($fh2, $f2) = tempfile(SUFFIX => '.cct', UNLINK => 1); close $fh2;
if ($plan =~ /^(busbau|gen):(.*)$/s) {   # Plan erst hier aus der Innenschaltung erzeugen: "busbau:OPTIONEN" (lw-busbau) bzw. "gen:SKRIPT OPTIONEN"
  my ($art, @arg) = ($1, split ' ', $2); my $skript = $art eq 'busbau' ? "$FindBin::Bin/lw-busbau.pl" : shift @arg;
  my ($fh3, $f3) = tempfile(SUFFIX => '.txt', UNLINK => 1); close $fh3;
  system($^X, $skript, $f1, $f2, @arg, '--plan', $f3, '--plan-only', 1) == 0 or die "Plan-Erzeugung fehlgeschlagen\n"; $plan = $f3 }
system($^X, "$FindBin::Bin/lw-build.pl", $f1, $plan, $f2) == 0 or die "lw-build fehlgeschlagen\n";

# 2. Ergebnis zurueckspielen
my $m2 = LWcct::load($f2); my $r2 = $m2->{raw};
my $F2 = $m2->{root}{kids}[0]; my ($newE) = grep { $_->{tag} eq 'E' } @{ $F2->{kids} };
my $newtxt = LWcct::raw($m2, $newE);
my ($t2) = grep { $_->{name} eq $typ } values %{ $m2->{types} }; my $tE2 = LWcct::kid($t2->{node}, 'E');
# alte oberste Schaltung, ohne Instanzkopien des Typs
my $top = LWcct::raw($m, $topE); my @cut;
for my $d (values %{ $m->{top}{dev} }) { next unless $d->{type} eq $t->{key}; my $e = LWcct::kid($d->{node}, 'E') or next; push @cut, [ $e->{start} - $topE->{start}, $e->{end} - $e->{start} ] }
substr($top, $_->[0], $_->[1]) = '' for sort { $b->[0] <=> $a->[0] } @cut;
die "Reihenfolge unerwartet\n" unless $tE2->{end} <= $newE->{start};
substr($r2, $newE->{start}, $newE->{end} - $newE->{start}) = $top;      # hinten zuerst
substr($r2, $tE2->{start}, $tE2->{end} - $tE2->{start}) = $newtxt;
open my $o, '>:raw', $out or die "$out: $!\n"; print $o $r2; close $o;
printf "geschrieben: %s  (Unterschaltung %s neu, %d Instanzkopie(n) entfernt)\n", $out, $typ, scalar @cut;
system($^X, "$FindBin::Bin/lw-check.pl", $out, '--all');

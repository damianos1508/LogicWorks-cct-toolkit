#!/usr/bin/perl
# lw-teil: Bauplan auf das Innere einer Unterschaltung anwenden (statt auf die oberste Ebene)
#
#   perl lw-teil.pl <ein.cct> <Typname der Unterschaltung> <bauplan.txt> <aus.cct>
#
# Statt einer Datei kann der Bauplan auch aus der Innenschaltung erzeugt werden:
#   "busbau:OPTIONEN"        mit lw-busbau
#   "gen:SKRIPT OPTIONEN"    mit einem eigenen Perl-Skript, Aufruf: SKRIPT ein.cct aus.cct OPTIONEN --plan DATEI --plan-only 1
#
# Ablauf: Die Schaltung in der Typdefinition wird voruebergehend zur obersten Ebene gemacht, lw-build wendet
# den Bauplan an, das Ergebnis kommt zurueck in die Typdefinition. Instanzkopien der Unterschaltung (die
# LogicWorks beim Speichern zusaetzlich im Bauteil ablegt) werden entfernt; LogicWorks erzeugt sie beim
# naechsten Speichern neu aus der Typdefinition (so sahen auch aeltere, von LogicWorks gespeicherte Dateien aus).
# Achtung: Die Anschluesse (Ports) der Unterschaltung duerfen nicht veraendert werden - das Symbol bleibt gleich.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use LWcct;

LWcct::options('perl lw-teil.pl <ein.cct> <Typname> <bauplan.txt> <aus.cct>', 4);
my ($in, $name, $plan, $out) = @ARGV;
LWcct::refuse_overwrite($out, $in, $plan);

my $m     = LWcct::load($in);
my $type  = LWcct::type_named($m, $name) or die "Typ '$name' nicht gefunden\n";
my $inner = LWcct::kid($type->{node}, 'E') or die "Typ '$name' enthaelt keine Schaltung\n";
my $top   = LWcct::circuit_entry($m);

# 1. Hilfsdatei, in der die Innenschaltung oberste Ebene ist, mit dem Bauplan aendern
my $work = LWcct::temp_file('.cct', LWcct::apply_edits($m->{raw}, LWcct::replace_node($top, LWcct::raw($m, $inner))));
my $built = LWcct::temp_file('.cct');
$plan = generated_plan($1, split ' ', $2) if $plan =~ /^(busbau|gen):(.*)$/s;
LWcct::run_tool('lw-build.pl', $work, $plan, $built);

# 2. Ergebnis in die Typdefinition, alte oberste Ebene wieder nach oben (ohne Instanzkopien des Typs)
my $result = LWcct::load($built);
my @copies = LWcct::drop_instance_copies($type->{key}, $m->{top});
my $old_top = LWcct::apply_edits(LWcct::raw($m, $top), map { [ $_->[0] - $top->{start}, @$_[ 1, 2 ] ] } @copies);
my $new_top = LWcct::circuit_entry($result);
LWcct::save($out, LWcct::apply_edits($result->{raw},
  LWcct::replace_node($new_top, $old_top),
  LWcct::replace_node(LWcct::kid(LWcct::type_named($result, $name)->{node}, 'E'), LWcct::raw($result, $new_top))));
printf "geschrieben: %s  (Unterschaltung %s neu, %d Instanzkopie(n) entfernt)\n", $out, $name, scalar @copies;
system $^X, "$FindBin::Bin/lw-check.pl", $out, '--all';    # nur Hinweise, der Exit-Code zaehlt nicht

sub generated_plan {
  my ($kind, @args) = @_;
  my $script = $kind eq 'busbau' ? "$FindBin::Bin/lw-busbau.pl" : shift @args;
  my $file   = LWcct::temp_file('.txt');
  system($^X, $script, $work, $built, @args, '--plan', $file, '--plan-only', 1) == 0 or die "Plan-Erzeugung fehlgeschlagen\n";
  return $file;
}

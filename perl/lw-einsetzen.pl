#!/usr/bin/perl
# lw-einsetzen: Innenschaltung eines Bausteins durch die oberste Ebene einer anderen Datei ersetzen
#
#   perl lw-einsetzen.pl <huelle.cct> <Typname> <innen.cct> <aus.cct>
#
# Beispiel: eine von Hand neu gezeichnete Innenschaltung in eine Huelle mit fertigem Pruefstand einsetzen, damit der
# Pruefstand genau diese Zeichnung testet.
# Das Symbol des Bausteins bleibt gleich (Pins werden ueber die Port-Namen zugeordnet). Die Typen, die die innen-Datei
# benutzt, werden den Typen der Huelle zugeordnet:
#   - gleicher Typ-Text (ohne Nummer und Datum) -> derselbe Typ (z. B. Port In, Breakouts mit gleichen Signalen),
#   - Unterschaltung (Baustein mit eigener Schaltung) -> gleichnamiger Typ der Huelle (deren Innenleben gilt!),
#   - sonst wird der Typ mit neuer Nummer in die Huelle kopiert (z. B. Breakouts mit anderen Signalen).
# Instanzkopien des Bausteins in der Huelle werden entfernt; danach lw-build mit leerem Plan, das legt sie neu an.
use strict; use warnings; use FindBin; use lib $FindBin::Bin; use LWcct; use LWlib; use File::Temp qw(tempfile);

my ($hf, $typ, $xf, $out) = @ARGV;
die "Aufruf: perl lw-einsetzen.pl <huelle.cct> <Typname> <innen.cct> <aus.cct>\n" unless $out;
LWcct::nicht_ueberschreiben($out, $hf, $xf);
die "Ausgabe darf keine Eingabe sein\n" if grep { lc $_ eq lc $out } $hf, $xf;
my $H = LWcct::load($hf); my $X = LWcct::load($xf);
my ($T) = grep { $_->{name} eq $typ } values %{ $H->{types} } or die "Typ '$typ' nicht in $hf\n";
my $tE = LWcct::kid($T->{node}, 'E') or die "Typ '$typ' hat keine Schaltung\n";
my ($xE) = grep { $_->{tag} eq 'E' } @{ $X->{root}{kids}[0]{kids} } or die "$xf: keine Schaltung\n";

my $norm = sub { my ($m, $t) = @_; my $r = LWcct::raw($m, $t->{node}); $r =~ s/\(U[0-9A-F]+ [0-9A-F]+\)//; $r =~ s/\(l[0-9A-F]+\)//; $r };
my %hnorm; for my $t (values %{ $H->{types} }) { next if LWcct::kid($t->{node}, 'E'); push @{ $hnorm{ $norm->($H, $t) } }, $t->{key} }
my %used = LWlib::used_keys($H);

# Typen der innen-Datei (oberste Ebene) zuordnen
my (%map, $neu, %stat);
for my $d (values %{ $X->{top}{dev} }) {
  my $k = $d->{type}; next if exists $map{$k}; my $t = $X->{types}{$k} or die "Typ $k fehlt in $xf\n";
  if (LWcct::kid($t->{node}, 'E')) {                      # Unterschaltung: gleichnamiger Typ der Huelle
    my @h = grep { $_->{name} eq $t->{name} && LWcct::kid($_->{node}, 'E') } values %{ $H->{types} };
    die "Unterschaltung '$t->{name}' fehlt in der Huelle (oder mehrfach)\n" unless @h == 1;
    my $pa = join ',', map { "$_->{name}:$_->{x},$_->{y},$_->{dir}" } @{ $t->{pins} }; my $pb = join ',', map { "$_->{name}:$_->{x},$_->{y},$_->{dir}" } @{ $h[0]{pins} };
    die "Unterschaltung '$t->{name}': Pins in Huelle und innen-Datei verschieden\n" unless $pa eq $pb;
    $map{$k} = $h[0]{key}; $stat{Unterschaltung}++; next }
  if (my $h = $hnorm{ $norm->($X, $t) }) { $map{$k} = $h->[0]; $stat{gleich}++; next }
  my ($g) = split ' ', $k; my $i = 1; $i++ while $used{$g}{$i}; $used{$g}{$i} = 1; my $nk = "$g " . sprintf("%X", $i);
  (my $txt = LWcct::raw($X, $t->{node})) =~ s/\(U[0-9A-F]+ [0-9A-F]+\)/(U$nk)/ or die "Typ $k ohne (U)\n";
  $neu .= $txt; $map{$k} = $nk; $hnorm{ $norm->($X, $t) } = [$nk]; $stat{kopiert}++ }

# Schaltung der innen-Datei: Typ-Verweise umschreiben, Instanzkopien in Bauteilen weglassen (lw-build legt sie neu an)
my $base = $xE->{start}; my $txt = LWcct::raw($X, $xE); my @ed;
for my $d (values %{ $X->{top}{dev} }) {
  my $x = LWcct::kid($d->{node}, 'X'); push @ed, [ $x->{start} - $base, $x->{end} - $x->{start}, "(X$map{ $d->{type} })" ];
  my $e = LWcct::kid($d->{node}, 'E'); push @ed, [ $e->{start} - $base, $e->{end} - $e->{start}, '' ] if $e }
# Kopf wie bei einer Unterschaltung: (G0), (2(GC0)), ohne Fenster-Eintrag (b ...). Sonst oeffnet LogicWorks die Datei in
# dieser Ebene (die innen-Datei war beim Speichern das offene Fenster: (G400)/(G4400), (2(GC8)), (b Fensterlage)).
for my $k (@{ $xE->{kids} }) {
  if    ($k->{tag} eq 'G') { push @ed, [ $k->{start} - $base, $k->{end} - $k->{start}, '(G0)' ] }
  elsif ($k->{tag} eq '2') { push @ed, [ $k->{start} - $base, $k->{end} - $k->{start}, '(2(GC0))' ] }
  elsif ($k->{tag} eq 'b') { push @ed, [ $k->{start} - $base, $k->{end} - $k->{start}, '' ] }
  elsif ($k->{tag} eq '1') {   # Ansicht: Fensterdaten ({ offen, [ \ ] _ Fensterrechtecke) weg, wie bei einer Unterschaltung
    (my $v = LWcct::raw($X, $k)) =~ s/\(\{[0-9A-F]+\)//; $v =~ s/\((?:\[|\\|\]|_)-?[0-9A-F]+ -?[0-9A-F]+ -?[0-9A-F]+ -?[0-9A-F]+\)//g;
    $v =~ s/\(\^-?[0-9A-F]+ -?[0-9A-F]+ -?[0-9A-F]+ -?[0-9A-F]+\)\(H64\)/(^0 0 0 0)(H64)/; $v =~ s/\(\xA0[0-9A-F]+ [0-9A-F]+\)\)+$/"(\xA00 0)" . (substr($&, index($&, ')') + 1))/e;
    push @ed, [ $k->{start} - $base, $k->{end} - $k->{start}, $v ] } }
# Ebenen-Attribute (Name .1B mit Kennung G41810, Pfad .1C, Zeitstempel ...) aus der bisherigen Typ-Schaltung uebernehmen
my @xa = grep { $_->{tag} eq "\x83" } @{ $xE->{kids} }; my @ha = grep { $_->{tag} eq "\x83" } @{ $tE->{kids} };
if (@xa) { push @ed, [ $xa[0]{start} - $base, $xa[-1]{end} - $xa[0]{start}, join('', map { LWcct::raw($H, $_) } @ha) ];
  die "Attribute der innen-Schaltung liegen nicht am Stueck\n" if grep { $_->{start} > $xa[0]{start} && $_->{end} < $xa[-1]{end} && $_->{tag} ne "\x83" } @{ $xE->{kids} } }
substr($txt, $_->[0], $_->[1]) = $_->[2] for sort { $b->[0] <=> $a->[0] } @ed;

# in die Huelle: Typ-Schaltung ersetzen, Instanzkopien des Typs auf allen Ebenen entfernen, neue Typen vorne einfuegen
my $raw = $H->{raw}; my @cut = ([ $tE->{start}, $tE->{end} - $tE->{start}, $txt ]);
for my $c (@{ $H->{circuits} }) { next if $c->{owner} =~ /^inst:/; for my $d (values %{ $c->{dev} }) { next unless $d->{type} eq $T->{key};
  my $e = LWcct::kid($d->{node}, 'E') or next; push @cut, [ $e->{start}, $e->{end} - $e->{start}, '' ] } }
substr($raw, $_->[0], $_->[1]) = $_->[2] for sort { $b->[0] <=> $a->[0] } @cut;
if ($neu) { my $m2 = LWcct::load_raw($raw, $hf); $raw = LWlib::insert_raw($m2, $neu) }
my ($fh, $tmp) = tempfile(SUFFIX => '.cct', UNLINK => 1); binmode $fh; print $fh $raw; close $fh;
my ($fp, $leer) = tempfile(SUFFIX => '.txt', UNLINK => 1); close $fp;
system($^X, "$FindBin::Bin/lw-build.pl", $tmp, $leer, $out) == 0 or die "lw-build (Instanzkopien) fehlgeschlagen\n";
printf "eingesetzt: %s -> %s in %s; Typen: %s\n", $xf, $typ, $out, join(', ', map { "$_ $stat{$_}" } sort keys %stat);

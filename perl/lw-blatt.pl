#!/usr/bin/perl
# lw-blatt: Zeichenblatt (Seitenraster) so setzen, dass die ganze oberste Schaltung auf dem Blatt liegt.
#   perl lw-blatt.pl <ein.cct> <aus.cct> [--margin 700]
# LogicWorks speichert das Blatt im Ansichts-Eintrag (K1(0 ..)): ([ Blattflaeche)(\ Scrollflaeche)(] Fenster)(_ sichtbarer
# Ausschnitt) ... (^ eine Seite, A4 hoch: 8260 x 11760)(\xA0 Spalten Zeilen). Von lw-build erzeugte Dateien haben dort
# "(\xA00 0)" (kein Blatt), dann ragt eine grosse Schaltung ueber den Rand. Geprueft 2026-11-04: LogicWorks oeffnet die
# so gesetzten Werte (7 x 2 Seiten); aufgebaut wie in von LogicWorks gespeicherten Dateien.
use strict; use warnings; use FindBin; use lib $FindBin::Bin; use LWcct;
my @a = grep { !/^--/ } @ARGV; my $rand = 700; for (my $i = 0; $i < @ARGV; $i++) { $rand = $ARGV[$i + 1] if $ARGV[$i] eq '--margin' }
@a = (); for (my $i = 0; $i < @ARGV; $i++) { if ($ARGV[$i] eq '--margin') { $i++; next } push @a, $ARGV[$i] }
my ($in, $out) = @a; die "Aufruf: perl lw-blatt.pl <ein.cct> <aus.cct> [--margin 700]\n" unless $out; die "Ausgabe darf nicht die Eingabe sein\n" if lc $in eq lc $out;
my $m = LWcct::load($in); my $c = $m->{top}; my $s = $m->{raw};
my ($x0, $y0, $x1, $y1) = (1e9, 1e9, -1e9, -1e9);
my $grow = sub { my ($x, $y) = @_; $x0 = $x if $x < $x0; $x1 = $x if $x > $x1; $y0 = $y if $y < $y0; $y1 = $y if $y > $y1 };
for my $d (values %{ $c->{dev} }) { my $t = LWcct::type_of($m, $d); $grow->($d->{x}, $d->{y});
  for my $p (@{ $t ? $t->{pins} : [] }) { $grow->($d->{x} + $p->{x}, $d->{y} + $p->{y}) } $grow->($d->{x} + 700, $d->{y} + 300) }
my $craw = LWcct::raw($m, $c->{node});                                   # Leitungen der obersten Ebene (ohne Typ-Schaltungen)
while ($craw =~ /\(=(?:\(G[0-9A-F]+\))?(-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+)\)/g) { $grow->(LWcct::hx($1), LWcct::hx($2)); $grow->(LWcct::hx($3), LWcct::hx($4)) }
die "leere Schaltung\n" if $x0 > $x1;
my ($pw, $ph) = (0x2044, 0x2DF0);
$x0 -= $rand; $y0 -= $rand; $x1 += $rand; $y1 += $rand;
my $cols = int(($x1 - $x0 + $pw - 1) / $pw); my $rows = int(($y1 - $y0 + $ph - 1) / $ph);
my $cx = ($x0 + $x1) / 2; my $cy = ($y0 + $y1) / 2;                      # Blatt mittig um die Schaltung, auf 70 gerundet
my $bx0 = 70 * int(($cx - $cols * $pw / 2) / 70); my $by0 = 70 * int(($cy - $rows * $ph / 2) / 70);
my ($bx1, $by1) = ($bx0 + $cols * $pw, $by0 + $rows * $ph);
my $H = \&LWcct::hxs; my $r4 = sub { join ' ', map { $H->(int $_) } @_ };
my $BS = chr 92;
my $A = $r4->($bx0, $by0, $bx1, $by1); my $S = $r4->($bx0 - $pw / 2, $by0 - $ph / 2, $bx1 + $pw / 2, $by1 + $ph / 2); my $V = $r4->($bx0, $by0, $bx0 + $pw, $by0 + $ph);
my $i = index($s, '(K1(0'); die "Ansichts-Eintrag (K1(0 nicht gefunden\n" if $i < 0;
my $j = index($s, '(a(G5A)', $i); die "(a(G5A) nicht gefunden\n" if $j < 0;
my $pre = substr($s, $i, $j - $i);
$pre =~ s/\((?:\[|\Q$BS\E|\]|_)-?[0-9A-F]+ -?[0-9A-F]+ -?[0-9A-F]+ -?[0-9A-F]+\)//g;  # alte Blattangaben entfernen
$pre .= "([$A)($BS$S)(]0 0 3820 1669)(_$V)";
substr($s, $i, $j - $i) = $pre;
my $k = index($s, '(^0 0 0 0)', $i); substr($s, $k, 10) = '(^-1022 -16F8 1022 16F8)' if $k >= 0 && $k < $i + 600;
$s =~ s/\(\xA0[0-9A-F]+ [0-9A-F]+\)/(\xA0$cols $rows)/ or die "(\\xA0 ..) nicht gefunden\n";
open my $o, '>:raw', $out or die "$out: $!\n"; print $o $s; close $o; LWcct::load($out);
printf "geschrieben: %s  (Blatt %d x %d Seiten A4 hoch, Inhalt x %d..%d, y %d..%d)\n", $out, $cols, $rows, $x0 + $rand, $x1 - $rand, $y0 + $rand, $y1 - $rand;

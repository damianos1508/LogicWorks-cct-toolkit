#!/usr/bin/perl
# lw-blatt: Zeichenblatt (Seitenraster) so setzen, dass die ganze oberste Schaltung auf dem Blatt liegt.
#   perl lw-blatt.pl <ein.cct> <aus.cct> [--margin 700]
# LogicWorks speichert das Blatt im Ansichts-Eintrag (K1(0 ..)): ([ Blattflaeche)(\ Scrollflaeche)(] Fenster)(_ sichtbarer
# Ausschnitt) ... (^ eine Seite, A4 hoch: 8260 x 11760)(\xA0 Spalten Zeilen). Von lw-build erzeugte Dateien haben dort
# "(\xA00 0)" (kein Blatt), dann ragt eine grosse Schaltung ueber den Rand. Geprueft 2026-11-04: LogicWorks oeffnet die
# so gesetzten Werte (7 x 2 Seiten); aufgebaut wie in von LogicWorks gespeicherten Dateien.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use LWcct;
use List::Util qw(max min);
use POSIX qw(ceil);

use constant {
  PAGE_WIDTH   => 0x2044,    # A4 hoch
  PAGE_HEIGHT  => 0x2DF0,
  PART_WIDTH   => 700,       # Platz fuer Koerper und Namen rechts unterhalb des Ankers
  PART_HEIGHT  => 300,
  SHEET_COUNT  => "\xA0",
};

my %option = LWcct::options('perl lw-blatt.pl <ein.cct> <aus.cct> [--margin 700]', 2, 'margin=i');
my ($in, $out) = @ARGV;
LWcct::refuse_overwrite($out, $in);
my $margin = $option{margin} // 700;

my $m = LWcct::load($in);
my ($left, $top, $right, $bottom) = extent($m);
my $columns = ceil(($right - $left + 2 * $margin) / PAGE_WIDTH);
my $rows    = ceil(($bottom - $top + 2 * $margin) / PAGE_HEIGHT);
LWcct::save($out, with_sheet($m->{raw}, ($left + $right) / 2, ($top + $bottom) / 2, $columns, $rows));
printf "geschrieben: %s  (Blatt %d x %d Seiten A4 hoch, Inhalt x %d..%d, y %d..%d)\n",
  $out, $columns, $rows, $left, $right, $top, $bottom;

# Rechteck um Bauteile, Pins und Leitungen der obersten Ebene
sub extent {
  my ($m) = @_;
  my (@x, @y);
  for my $device (LWcct::devices($m->{top})) {
    my $type = LWcct::type_of($m, $device);
    my @pins = $type ? @{ $type->{pins} } : ();
    push @x, map { $device->{x} + $_ } 0, PART_WIDTH,  map { $_->{x} } @pins;
    push @y, map { $device->{y} + $_ } 0, PART_HEIGHT, map { $_->{y} } @pins;
  }
  for my $wire (LWcct::segments(LWcct::raw($m, $m->{top}{node}))) {
    push @x, @$wire[ 0, 2 ];
    push @y, @$wire[ 1, 3 ];
  }
  die "leere Schaltung\n" unless @x;
  return (min(@x), min(@y), max(@x), max(@y));
}

# Blatt aus ganzen Seiten mittig um (cx, cy) in den Ansichts-Eintrag schreiben
sub with_sheet {
  my ($raw, $cx, $cy, $columns, $rows) = @_;
  my $view = index $raw, '(K1(0';
  die "Ansichts-Eintrag (K1(0 nicht gefunden\n" if $view < 0;
  my $view_end = index $raw, '(a(G5A)', $view;
  die "(a(G5A) nicht gefunden\n" if $view_end < 0;

  my ($width, $height) = ($columns * PAGE_WIDTH, $rows * PAGE_HEIGHT);
  my $x = LWcct::GRID * int(($cx - $width / 2) / LWcct::GRID);
  my $y = LWcct::GRID * int(($cy - $height / 2) / LWcct::GRID);
  my ($half_x, $half_y) = (PAGE_WIDTH / 2, PAGE_HEIGHT / 2);
  my $entries = substr $raw, $view, $view_end - $view;
  $entries =~ s/\([\[\\\]_](?:-?[0-9A-F]+ ){3}-?[0-9A-F]+\)//g;    # alte Blattangaben
  $entries .= LWcct::entry('[', LWcct::hex_list($x, $y, $x + $width, $y + $height))
    . LWcct::entry('\\', LWcct::hex_list($x - $half_x, $y - $half_y, $x + $width + $half_x, $y + $height + $half_y))
    . '(]0 0 3820 1669)'
    . LWcct::entry('_', LWcct::hex_list($x, $y, $x + PAGE_WIDTH, $y + PAGE_HEIGHT));
  substr($raw, $view, $view_end - $view) = $entries;

  my $page = index $raw, '(^0 0 0 0)', $view;
  substr($raw, $page, 10) = '(^-1022 -16F8 1022 16F8)' if $page >= 0 && $page < $view + 600;
  my $sheets = SHEET_COUNT;
  $raw =~ s/\($sheets[0-9A-F]+ [0-9A-F]+\)/($sheets$columns $rows)/ or die "(\\xA0 ..) nicht gefunden\n";
  return $raw;
}

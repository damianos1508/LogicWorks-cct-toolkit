#!/usr/bin/perl
# lw-svg: Uebersichtsbild der obersten Ebene einer .cct als SVG (Bauteilkoerper, Pins, Leitungen, Busse, Namen)
#   perl lw-svg.pl X.cct bild.svg [--png bild.png] [--breite 2400] [--bereich x0,y0,x1,y1]
# Keine Kopie von LogicWorks: Koerper = Rechteck um die inneren Pin-Enden, Leitungen = alle (= x1 y1 x2 y2)-Stuecke.
# --png druckt das SVG mit Edge headless als Bildschirmfoto.
use strict; use warnings; use FindBin; use lib $FindBin::Bin; use LWcct;
my ($in, $out, %o) = (shift, shift); while (@ARGV) { my $a = shift; if ($a eq '--png') { $o{png} = shift } elsif ($a eq q{--breite}) { $o{w} = shift } elsif ($a eq q{--bereich}) { $o{b} = [ split q{,}, shift ] } else { die "unbekannt: $a\n" } }
die "perl lw-svg.pl X.cct bild.svg [--png bild.png]\n" unless $in && $out;
my $m = LWcct::load($in); my $c = $m->{top};
my (@seg, @bus, @box, @pin, @txt, @dot); my ($x0, $y0, $x1, $y1) = (1e9, 1e9, -1e9, -1e9);
sub ext { for (my $i = 0; $i < @_; $i += 2) { $x0 = $_[$i] if $_[$i] < $x0; $x1 = $_[$i] if $_[$i] > $x1; $y0 = $_[$i + 1] if $_[$i + 1] < $y0; $y1 = $_[$i + 1] if $_[$i + 1] > $y1 } }
my %D = ('R' => [1, 0], '0' => [1, 0], '1' => [0, 1], '2' => [-1, 0], '3' => [0, -1]);
for my $id (@{ $c->{devorder} }) {
  my $d = $c->{dev}{$id}; my $t = LWcct::type_of($m, $d) or next; my @p = @{ $t->{pins} }; next unless @p;
  my $mir = $d->{flags} =~ /A/; my ($mn, $mx) = (1e9, -1e9); for (@p) { $mn = $_->{x} if $_->{x} < $mn; $mx = $_->{x} if $_->{x} > $mx }
  my ($bx0, $by0, $bx1, $by1) = (1e9, 1e9, -1e9, -1e9);
  for my $p (@p) { my $px = $p->{x}; my $v = $D{ $p->{dir} } // [1, 0];
    if ($mir) { $px = ($t->{name} eq 'Breakout' ? 0x8C : LWcct::mirror_w($t)) - $px; $v = [ -$v->[0], $v->[1] ] }
    my ($ax, $ay) = ($d->{x} + $px, $d->{y} + $p->{y}); my ($ex, $ey) = ($ax + $v->[0] * $p->{len}, $ay + $v->[1] * $p->{len});
    if ($t->{name} eq 'Breakout' && $p->{name} eq 'Bus') { push @bus, [ $ax, $ay, $ex, $ey ] } else { push @pin, [ $ax, $ay, $ex, $ey ] }
    ext($ax, $ay, $ex, $ey); next if $t->{name} eq 'Breakout';
    $bx0 = $ax if $ax < $bx0; $bx1 = $ax if $ax > $bx1; $by0 = $ay if $ay < $by0; $by1 = $ay if $ay > $by1 }
  next if $t->{name} eq 'Breakout';
  $by0 -= 70; $by1 += 70; if ($bx1 - $bx0 < 140) { $bx0 -= 70; $bx1 += 70 }
  push @box, [ $bx0, $by0, $bx1, $by1 ]; push @txt, [ $bx0, $by0 - 30, $d->{name} // $t->{name}, 1 ];
  if ($bx1 - $bx0 >= 700 && $d->{name}) { push @txt, [ ($bx0 + $bx1) / 2, ($by0 + $by1) / 2, $t->{name}, 2 ] } }
for my $n (@{ $c->{nets} }) { my $r = LWcct::raw($m, $n->{atnode});
  while ($r =~ /\(=(?:\(G([0-9A-F]+)\))?(-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+)\)/g) { my @v = map { LWcct::hx($_) } $2, $3, $4, $5; push @seg, [@v, $1 // '']; ext(@v) } }
for my $b (@{ $c->{buses} }) { my $r = LWcct::raw($m, $b->{node});
  while ($r =~ /\(=(?:\(G[0-9A-F]+\))?(-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+)\)/g) { my @v = map { LWcct::hx($_) } $1, $2, $3, $4; push @bus, \@v; ext(@v) } }
my $pad = 400; ($x0, $y0, $x1, $y1) = $o{b} ? @{ $o{b} } : ($x0 - $pad, $y0 - $pad, $x1 + $pad, $y1 + $pad); my ($W, $Hh) = ($x1 - $x0, $y1 - $y0);
my $pw = $o{w} // 2400; my $ph = int($pw * $Hh / $W + 0.5);
open my $h, '>:encoding(UTF-8)', $out or die "$out: $!\n";
print $h qq{<svg xmlns="http://www.w3.org/2000/svg" width="$pw" height="$ph" viewBox="$x0 $y0 $W $Hh" style="background:#fff">\n};
print $h qq{<g stroke="#d00" stroke-width="14" fill="none">\n}; printf $h qq{<line x1="%d" y1="%d" x2="%d" y2="%d"/>\n}, @$_[0 .. 3] for @seg; print $h "</g>\n";
print $h qq{<g stroke="#06c" stroke-width="60" stroke-linecap="butt">\n}; printf $h qq{<line x1="%d" y1="%d" x2="%d" y2="%d"/>\n}, @$_ for @bus; print $h "</g>\n";
print $h qq{<g stroke="#000" stroke-width="12">\n}; printf $h qq{<line x1="%d" y1="%d" x2="%d" y2="%d"/>\n}, @$_ for @pin; print $h "</g>\n";
print $h qq{<g stroke="#000" stroke-width="16" fill="#f4f4f4">\n}; printf $h qq{<rect x="%d" y="%d" width="%d" height="%d"/>\n}, $_->[0], $_->[1], $_->[2] - $_->[0], $_->[3] - $_->[1] for @box; print $h "</g>\n";
for (@txt) { my ($x, $y, $s, $k) = @$_; $s =~ s/&/&amp;/g; $s =~ s/</&lt;/g;
  printf $h qq{<text x="%d" y="%d" font-family="Arial" font-size="%d" fill="%s"%s>%s</text>\n}, $x, $y, $k == 2 ? 260 : 150, $k == 2 ? '#555' : '#a0a', $k == 2 ? ' text-anchor="middle"' : '', $s }
print $h "</svg>\n"; close $h; printf "%s: %d Bauteile, %d Leitungsstuecke, %d Busstuecke, Bereich %d..%d x %d..%d\n", $out, scalar @box, scalar @seg, scalar @bus, $x0, $x1, $y0, $y1;
if ($o{png}) {
  my ($edge) = grep { -e } ('C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe', 'C:/Program Files/Microsoft/Edge/Application/msedge.exe') or die "Edge nicht gefunden\n";
  my $win = sub { my $f = shift; $f =~ s{\\}{/}g; $f = File::Spec->rel2abs($f) if $f !~ m{^[A-Za-z]:} && eval { require File::Spec; 1 }; $f =~ s{^/([a-zA-Z])/}{\U$1\E:/}; $f };
  (my $url = "file:///" . $win->($out)) =~ s/ /%20/g; (my $png = $win->($o{png})) =~ s{/}{\\}g; unlink $png;
  system($edge, '--headless', '--disable-gpu', '--hide-scrollbars', "--window-size=$pw,$ph", "--screenshot=$png", $url) == 0 or warn "Edge-Aufruf fehlgeschlagen\n";
  for (1 .. 40) { last if -s $png; select(undef, undef, undef, 0.25) }   # Edge schreibt das Bild verzoegert
  print -s $png ? "  $o{png}\n" : "  (kein Bild entstanden)\n" }

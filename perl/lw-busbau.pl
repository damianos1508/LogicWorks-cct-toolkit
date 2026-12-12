#!/usr/bin/perl
# lw-busbau: oberste Ebene einer Schaltung mit einem Bus neu zeichnen (gleiche Netzliste)
#
#   perl lw-busbau.pl EIN.cct AUS.cct [--columns N] [--order NAME,NAME,...] [--plan DATEI]
#
# Aufbau (Kamm-Bus): N Spalten mit Bausteinen, zwischen und neben den Spalten senkrechte Buslinien V0..VN,
# unten waagrecht zu EINEM Bus verbunden. Jeder Pin bekommt einen Breakout genau auf seiner Hoehe:
#   - Pins links am Baustein  -> Breakout an der Linie links der Spalte (gerade Leitung),
#   - Pins rechts             -> Breakout an der Linie rechts der Spalte,
#   - Pins oben/unten         -> Leitung nach oben/unten, dann waagrecht zur linken Linie (verschachtelt, ohne Kreuzung).
# Port In / Port Bidir stehen links aussen an V0, Port Out und Binary Probes rechts aussen an VN (bzw. links
# weiter unten, wenn rechts der Platz nicht reicht). Unbenannte Netze heissen wie ihr Port oder N<Nr>,
# unbenannte Bauteile bekommen Namen (Typkuerzel + Nummer). Gedrehte Bauteile werden ungedreht neu gesetzt.
# --order legt die Reihenfolge der Bausteine fest (Namen bzw. #id der Eingabe, Rest danach); Spalten werden der
# Reihe nach gleichmaessig gefuellt. "/" in --order setzt feste Spaltengrenzen (A,B/C/D,E = 3 Spalten).
# --output-line 1: Port Out/Proben an eigener Buslinie ganz rechts, Ports auf beiden Seiten. --port-spacing N (Standard 490).
use strict; use warnings; use FindBin; use lib $FindBin::Bin; use LWcct;

my ($in, $out, @a) = @ARGV; die "Aufruf: perl lw-busbau.pl EIN.cct AUS.cct [--columns N] [--order A,B,..] [--plan DATEI]\n" unless $in && $out;
my %o = (columns => 1); while (@a) { my $k = shift @a; $k =~ s/^--// or die "Option $k?\n"; $o{$k} = shift @a }
my $m = LWcct::load($in); my ($c) = grep { $_->{owner} eq 'top' } @{ $m->{circuits} };
my $G = 70; my $r70 = sub { my $v = shift; $G * int(($v + ($v >= 0 ? $G / 2 : -$G / 2)) / $G) };

# ---- Netze: Name je Pin
my (%pnet, %used);
$used{ $_->{name} }++ for grep { defined $_->{name} && $_->{name} ne '' } @{ $c->{nets} };
for my $n (@{ $c->{nets} }) {
  my $nm = $n->{name}; $nm = undef if defined $nm && ($nm eq '' || $nm eq '-');
  unless (defined $nm) {
    my ($port) = grep { my $t = LWcct::type_of($m, $c->{dev}{ $_->{dev} }); $t && $t->{name} =~ /^Port / } @{ $n->{pins} };
    my $cand = $port ? $c->{dev}{ $port->{dev} }{name} : undef; $cand = "N$n->{id}" if !defined $cand || $used{$cand};
    $nm = $cand; $used{$nm}++ }
  die "Netzname '$nm' mit Leerzeichen\n" if $nm =~ /\s/;
  $pnet{"$_->{dev}.$_->{pin}"} = $nm for @{ $n->{pins} } }

# ---- Bauteile
my %vec = (R => [1, 0], 2 => [-1, 0], 1 => [0, 1], 0 => [0, -1]);
my (%dname, %cnt, %taken); $taken{ $_->{name} }++ for grep { defined $_->{name} && $_->{name} ne '' } values %{ $c->{dev} };
my %kurz = ('Binary Probe' => 'P', 'AND-2' => 'AND', 'OR-2' => 'OR', 'NOT' => 'NOT', 'Ground' => 'GND', '+5V' => 'VCC');
my @devs = sort { hex $a->{id} <=> hex $b->{id} } values %{ $c->{dev} };
for my $d (@devs) { my $t = LWcct::type_of($m, $d) or die "Typ fehlt (#$d->{id})\n"; next if $t->{name} eq 'Breakout';
  my $n = $d->{name}; $n = undef if defined $n && $n eq '';
  if (defined $n && $n =~ /\s/) { (my $x = $n) =~ s/\s+/_/g; $n = $taken{$x} ? undef : $x }
  if (!defined $n && !$kurz{ $t->{name} } && 1 == grep { LWcct::type_of($m, $_) == $t } @devs) {   # einziger seines Typs: Typname
    (my $x = $t->{name}) =~ s/[^A-Za-z0-9_+-]+/_/g; $n = $x unless $taken{$x} }
  unless (defined $n) { (my $k = $kurz{ $t->{name} } // $t->{name}) =~ s/[^A-Za-z0-9_]//g; $k = 'U' if $k eq '';
    $k = 'U' . $k if $k =~ /^\d/; do { $n = $k . ++$cnt{$k} } while $taken{$n} }
  $taken{$n}++; $dname{ $d->{id} } = $n }
sub geo {                                   # Pin-Enden relativ (ungespiegelt) und Seite
  my $t = shift; my @p;
  for my $i (0 .. $#{ $t->{pins} }) { my $p = $t->{pins}[$i]; my $v = $vec{ $p->{dir} } or die "$t->{name}: Pin-Richtung $p->{dir}\n";
    my $side = $p->{dir} eq '2' ? 'L' : $p->{dir} eq 'R' ? 'R' : $p->{dir} eq '1' ? 'U' : 'O';
    push @p, { no => $i + 1, name => $p->{name}, x => $p->{x} + $v->[0] * $p->{len}, y => $p->{y} + $v->[1] * $p->{len}, px => $p->{x}, py => $p->{y}, side => $side } }
  return @p }

# +5V und Ground: kein Baustein in den Spalten, ihre Netze nicht auf den Bus. Jeder Pin daran bekommt ein eigenes
# Symbol mit kurzer Leitung (Netz PWR_<Bauteil>_<Pin>), so wie man es von Hand zeichnet.
my %pwr;
for my $d (@devs) { my $t = LWcct::type_of($m, $d); next unless $t->{name} =~ /^(\+5V|Ground)$/;
  for my $i (1 .. @{ $t->{pins} }) { my $n = $pnet{"$d->{id}.$i"} or next; $pwr{$n} = $t->{name} } }
my (@inner, @portl, @outr);
for my $d (@devs) { my $t = LWcct::type_of($m, $d); next if $t->{name} eq 'Breakout' || $t->{name} =~ /^(\+5V|Ground)$/;
  if ($t->{name} =~ /^Port (In|Bidir)$/) { push @portl, $d } elsif ($t->{name} eq 'Port Out' || $t->{name} eq 'Binary Probe') { push @outr, $d } else { push @inner, $d } }
my %spalte;   # "/" in --order trennt feste Spalten: --order A,B/C/D,E
if ($o{order}) { my %rk; my $i = 0; my $g = 0;
  for my $grp (split m{/}, $o{order}) {
    for my $r (split /,/, $grp) { my ($d) = grep { $r =~ /^#(\w+)$/ ? $_->{id} eq uc $1 : ($dname{ $_->{id} } eq $r || ($_->{name} // '') eq $r) } @inner; die "--order: $r unbekannt\n" unless $d; $rk{ $d->{id} } = ++$i; $spalte{ $d->{id} } = $g }
    $g++ }
  $o{columns} = $g if $o{order} =~ m{/};
  @inner = sort { ($rk{ $a->{id} } // 1e6 + hex $a->{id}) <=> ($rk{ $b->{id} } // 1e6 + hex $b->{id}) } @inner }

# ---- Maße der Bausteine
my %M;
for my $d (@inner) { my $t = LWcct::type_of($m, $d); my @p = grep { $pnet{"$d->{id}.$_->{no}"} } geo($t); my @all = geo($t);
  my @xs = map { $_->{x} } @all; my @ys = map { ($_->{y}, $_->{py}) } @all;
  my ($xl, $xr) = ((sort { $a <=> $b } @xs)[0], (sort { $b <=> $a } @xs)[0]);
  my ($yt, $yb) = ((sort { $a <=> $b } @ys)[0] - 210, (sort { $b <=> $a } @ys)[0] + 210);
  my @top = sort { $a->{x} <=> $b->{x} } grep { $_->{side} eq 'O' } @p; my @bot = sort { $a->{x} <=> $b->{x} } grep { $_->{side} eq 'U' } @p;
  my $above = @top ? 280 + @top * 140 : 0; my $below = @bot ? 280 + @bot * 140 : 0;
  my %np; $np{ $pwr{ $pnet{"$d->{id}.$_->{no}"} } // '' }++ for @p;   # Platz fuer eigene +5V-Symbole oben, Ground unten
  $above += 700 if $np{'+5V'}; $below += 700 if $np{Ground};
  $M{ $d->{id} } = { p => \@p, xl => $xl, xr => $xr, yt => $yt, yb => $yb, top => \@top, bot => \@bot, h => ($yb - $yt) + $above + $below + 490, above => $above, below => $below } }

# ---- Spalten fuellen
my $K = $o{columns}; my $H = 0; $H += $M{ $_->{id} }{h} for @inner; my $ziel = $H / $K;
my @col = ([]); my $acc = 0;
if ($o{order} && $o{order} =~ m{/}) { @col = map { [] } 1 .. $K; push @{ $col[ $spalte{ $_->{id} } // $K - 1 ] }, $_ for @inner }
else { for my $d (@inner) { if (@col < $K && $acc > 0 && $acc + $M{ $d->{id} }{h} / 2 > $ziel * @col) { push @col, [] } push @{ $col[-1] }, $d; $acc += $M{ $d->{id} }{h} } }
my @V = (0); my @W;
for my $k (0 .. $#col) { my ($w) = sort { $b <=> $a } map { $M{ $_->{id} }{xr} - $M{ $_->{id} }{xl} } @{ $col[$k] }; push @W, $w; push @V, $r70->($V[-1] + 350 + 490 + $w + 490 + 350) }
push @V, $r70->($V[-1] + 1750) if $o{'output-line'};   # eigene Buslinie fuer Port Out/Proben, Ports auf beiden Seiten
my $PA = $o{'port-spacing'} // 490;                    # Abstand der Ports untereinander

my $p = "# erzeugt von lw-busbau.pl aus " . ($in =~ s{.*[/\\]}{}r) . "\n" . join('', map { "#= #$_ $dname{$_}\n" } sort { hex $a <=> hex $b } keys %dname) . "delete alle\n" . join('', map { "bus V$_ $V[$_]\n" } 0 .. $#V);
my $ymax = 0; my %side = ();
my $gate = sub { my ($d, $x, $y, $mir) = @_; my $t = LWcct::type_of($m, $d); my %nm; $nm{ $_->{name} }++ for @{ $t->{pins} };
  my @c = map { my $no = $_; my $net = $pnet{"$d->{id}.$no"}; defined $net ? (($nm{ $t->{pins}[ $no - 1 ]{name} } > 1 || $t->{name} =~ /^Port / ? $no : $t->{pins}[ $no - 1 ]{name}) . "=$net") : () } 1 .. @{ $t->{pins} };
  my $same = grep { $_->{name} eq $t->{name} } values %{ $m->{types} };   # gleichnamige Typen: Schluessel mitgeben
  "gate $dname{ $d->{id} } $t->{name}" . ($same > 1 ? " {" . LWcct::normkey($t->{key}) . "}" : '') . " @c \@$x,$y" . ($mir ? ',s' : '') . "\n" };
my $brk = sub { my ($bus, $sig, $links) = @_;   # aufeinanderfolgende Pins (Abstand 140, ohne doppelte Signale) zu Breakouts
  my @r; for my $i (0 .. $#$sig) { if (@r && $sig->[$i][1] == $r[-1][-1][1] + 140 && !grep { $_->[0] eq $sig->[$i][0] } @{ $r[-1] }) { push @{ $r[-1] }, $sig->[$i] } else { push @r, [ $sig->[$i] ] } }
  join '', map { "breakout $bus " . join(',', map { $_->[0] } @$_) . " \@$_->[0][1]" . ($links ? ' links' : '') . "\n" } @r };
for my $k (0 .. $#col) {
  my $y = 0; my $x0 = $V[$k] + 350 + 490;
  for my $d (@{ $col[$k] }) { my $g = $M{ $d->{id} }; my $dx = $r70->($x0 - $g->{xl}); my $dy = $r70->($y + $g->{above} - $g->{yt});
    # Pins an +5V/Ground: eigenes Symbol ueber (+5V) bzw. unter (Ground) dem Baustein, neben der Pin-Spalte versetzt.
    # Im Kanal zwischen Bus und Baustein wuerde sein Pin-Stummel die Leitungen der Nachbarpins sperren.
    my (%lokal, %nth);
    for my $q (grep { $pwr{ $pnet{"$d->{id}.$_->{no}"} // '' } } @{ $g->{p} }) {
      my $k2 = "$d->{id}.$q->{no}"; my $typ = $pwr{ $pnet{$k2} }; (my $pn = $q->{name}) =~ s/[^A-Za-z0-9_]//g;
      my $nn = "PWR_$dname{ $d->{id} }_$pn"; $pnet{$k2} = $nn; $lokal{ $q->{no} } = 1; my $i = $nth{"$typ$q->{side}"}++;
      my $ex = $dx + $q->{x}; my $sx = $q->{side} eq 'R' ? $ex + 140 + 140 * $i : $ex - 140 - 140 * $i;
      my $sy = $typ eq 'Ground' ? $dy + $g->{yb} + $g->{below} - 560 : $dy + $g->{yt} - $g->{above};
      $p .= "gate " . ($typ eq 'Ground' ? 'GND' : 'VCC') . "_$dname{ $d->{id} }_$pn $typ $typ=$nn \@$sx,$sy\n" }
    $g = { %$g, map { ($_ => [ grep { !$lokal{ $_->{no} } } @{ $g->{$_} } ]) } qw(p bot top) } if %lokal;
    $p .= $gate->($d, $dx, $dy);
    my $net = sub { $pnet{"$d->{id}.$_[0]{no}"} };
    my @L = sort { $a->[1] <=> $b->[1] } map { [ $net->($_), $dy + $_->{y} ] } grep { $_->{side} eq 'L' } @{ $g->{p} };
    my @R = sort { $a->[1] <=> $b->[1] } map { [ $net->($_), $dy + $_->{y} ] } grep { $_->{side} eq 'R' } @{ $g->{p} };
    $p .= $brk->("V$k", \@L) if @L; $p .= $brk->("V" . ($k + 1), \@R, 1) if @R;
    my @bot = @{ $g->{bot} }; my $yb0 = $dy + $g->{yb} + 280;
    $p .= $brk->("V$k", [ map { [ $net->($bot[$_]), $yb0 + 140 * $_ ] } 0 .. $#bot ]) if @bot;
    my @top = @{ $g->{top} }; my $yt0 = $dy + $g->{yt} - 280;   # linkester Pin = naechste Reihe
    $p .= $brk->("V$k", [ map { [ $net->($top[$_]), $yt0 - 140 * $_ ] } reverse 0 .. $#top ]) if @top;
    $y += $g->{h} }
  $ymax = $y if $y > $ymax }
# Aussen: Ports links, Port Out und Proben rechts (Abstand 490); passt rechts nicht alles hin, Rest links
my $outer = sub { my ($d, $bus, $bx, $yy, $links) = @_; my $t = LWcct::type_of($m, $d); my ($pp) = geo($t);
  my $mir = ($links && $pp->{side} eq 'L') || (!$links && $pp->{side} eq 'R');   # Pin muss zum Bus zeigen: sonst spiegeln
  my ($ex, $ey) = ($pp->{x}, $pp->{y}); if ($mir) { $ex = LWcct::mirror_w($t) - $pp->{x} }   # gespiegelt: Pin-Ende x' = mirror_w - x
  my $tx = $links ? $bx - 350 - 490 : $bx + 350 + 490; my $net = $pnet{"$d->{id}.1"} // return '';
  my $s = $gate->($d, $r70->($tx - $ex), $r70->($yy - $ey), $mir); $s .= "breakout $bus $net \@$yy" . ($links ? ' links' : '') . "\n"; $s };
my $yl = 0; my $yr = 0;
for my $d (@portl) { $p .= $outer->($d, 'V0', $V[0], $yl, 1); $yl += $PA }
if ($o{'output-line'}) {   # erste Haelfte links an der Ausgangslinie, zweite Haelfte rechts davon
  my $half = int((@outr + 1) / 2); my $ya = 0;
  for my $i (0 .. $#outr) { if ($i == $half) { $yr = $ya; $ya = 0 } $p .= $outer->($outr[$i], "V$#V", $V[-1], $ya, $i < $half ? 1 : 0); $ya += $PA }
  $yr = $ya if $ya > $yr }
else {
for my $d (@outr) { if ($yr > $ymax && $yl < $yr) { my $t = LWcct::type_of($m, $d); if ($t->{name} eq 'Binary Probe') { $p .= $outer->($d, 'V0', $V[0], $yl, 1); $yl += $PA; next } }
  $p .= $outer->($d, "V$K", $V[-1], $yr, 0); $yr += $PA } }
my ($jy) = sort { $b <=> $a } $ymax, $yl, $yr; $jy = $r70->($jy + 700);
die sprintf("Aufbau zu gross fuer LogicWorks (Hoehe %d, Breite %d, Grenze 32767): mehr Spalten (--columns) bzw. --order anders aufteilen\n", $jy, $V[-1]) if $jy > 32000 || $V[-1] > 32000;
my %voll = map { ($_ => 1) } $p =~ /^breakout (V\d+) /mg;   # Buslinie ohne Breakout (z. B. Spalte nur mit Quellen) weglassen
$p =~ s/^bus (V\d+) .*\n/$voll{$1} ? $& : ""/mge; my @J = grep { $voll{"V$_"} } 0 .. $#V;
$p .= (@J > 1 ? "busjoin " . join(" ", map { "V$_" } @J) . " $jy\n" : "") . "wire alle\nwire anbinden alle\n";
my $plan = $o{plan} // "$out.plan.txt"; open my $h, '>', $plan or die "$plan: $!\n"; print $h $p; close $h;
printf "Plan: %s (%d Bausteine in %d Spalten, %d Ports/Proben, Hoehe %d)\n", $plan, scalar @inner, $K, @portl + @outr, $jy;
exit 0 if $o{'plan-only'};
system($^X, "$FindBin::Bin/lw-build.pl", $in, $plan, $out) == 0 or die "lw-build fehlgeschlagen\n";

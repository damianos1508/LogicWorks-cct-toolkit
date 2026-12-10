package LWroute;
# Leitungsfuehrung (Router) auf dem LogicWorks-Raster (70 Einheiten).
# Jede Leitung wird mit einer Wegsuche (Dijkstra) gelegt:
#   - Bauteilkoerper und Anschlussstummel fremder Pins sind gesperrt,
#   - zwei verschiedene Netze duerfen nie auf derselben Linie liegen (nur senkrechtes Kreuzen ist erlaubt),
#   - an einer Kreuzung darf keine der beiden Leitungen abknicken (sonst saehe es wie eine Verbindung aus),
#   - jeder Knick kostet extra, damit die Leitungen gerade und uebersichtlich werden.
# Mehrpolige Netze: vom Ausgang aus wird jeder weitere Pin an den schon gelegten Baum angeschlossen (T-Abzweig).
use strict; use warnings;

our $G = 70;
my @DIR = ([1, 0], [-1, 0], [0, 1], [0, -1]);   # 0,1 waagerecht; 2,3 senkrecht
sub ori { $_[0] < 2 ? 'h' : 'v' }

sub new {
  my ($class) = @_;
  return bless { blk => {}, occ => {}, term => {} }, $class;
}
sub key { "$_[0],$_[1]" }
sub cell { my ($x, $y) = @_; (int(($x >= 0 ? $x + $G / 2 : $x - $G / 2) / $G), int(($y >= 0 ? $y + $G / 2 : $y - $G / 2) / $G)) }

# Rechteck (in Einheiten) sperren
sub block_rect { my ($s, $x0, $y0, $x1, $y1) = @_; my ($i0, $j0) = cell($x0, $y0); my ($i1, $j1) = cell($x1, $y1);
  for my $i ($i0 .. $i1) { for my $j ($j0 .. $j1) { $s->{blk}{ key($i, $j) } = 1 } } }
# Anschluss: Stummel-Zellen sperren, Endpunkt gehoert dem Netz
sub terminal { my ($s, $net, $px, $py, $ox, $oy) = @_; my ($pi, $pj) = cell($px, $py); my ($oi, $oj) = cell($ox, $oy);
  my ($di, $dj) = ($oi <=> $pi, $oj <=> $pj); my ($i, $j) = ($pi, $pj);
  while ($i != $oi || $j != $oj) { $s->{blk}{ key($i, $j) } = 1; $i += $di; $j += $dj }
  $s->{term}{ key($oi, $oj) } = $net; delete $s->{blk}{ key($oi, $oj) } }
# vorhandenes Leitungsstueck eines fremden (nicht neu gelegten) Netzes eintragen
sub existing { my ($s, $net, $x1, $y1, $x2, $y2) = @_; my ($i1, $j1) = cell($x1, $y1); my ($i2, $j2) = cell($x2, $y2);
  my $o = $i1 == $i2 ? 'v' : $j1 == $j2 ? 'h' : return; my ($di, $dj) = ($i2 <=> $i1, $j2 <=> $j1); my ($i, $j) = ($i1, $j1);
  while (1) { my $c = $s->{occ}{ key($i, $j) } //= { net => $net }; $c->{net} = $net if $c->{net} ne $net; $c->{$o} = 1;
    $c->{node} = 1 if $i == $i1 && $j == $j1 || $i == $i2 && $j == $j2; last if $i == $i2 && $j == $j2; $i += $di; $j += $dj } }

# Weg von (si,sj) zu einer beliebigen Zelle in %$goal suchen
sub search {
  my ($s, $net, $si, $sj, $goal, $box) = @_;
  my ($bi0, $bj0, $bi1, $bj1) = @$box;
  my %best; my @q;   # Eimer-Warteschlange nach Kosten
  my $push = sub { my ($c, @st) = @_; push @{ $q[$c] }, [@st] };
  for my $d (0 .. 3) { $push->(0, $si, $sj, $d, undef) }
  my %prev; my $found;
  for (my $c = 0; $c <= $#q; $c++) {
    next unless $q[$c];
    while (my $e = shift @{ $q[$c] }) {
      my ($i, $j, $d, $pk) = @$e; my $k = "$i,$j,$d";
      next if defined $best{$k} && $best{$k} <= $c; $best{$k} = $c; $prev{$k} = $pk;
      if ($goal->{"$i,$j"} && !($i == $si && $j == $sj)) { $found = $k; last }
      my $here = $s->{occ}{"$i,$j"};
      for my $nd (0 .. 3) {
        next if ($nd ^ 1) == $d && defined $pk;               # nicht umkehren
        my $turn = defined $pk && $nd != $d;
        next if $turn && $here && $here->{net} ne $net;       # nie auf fremder Leitung abknicken
        my ($ni, $nj) = ($i + $DIR[$nd][0], $j + $DIR[$nd][1]);
        next if $ni < $bi0 || $ni > $bi1 || $nj < $bj0 || $nj > $bj1;
        my $nk = "$ni,$nj";
        next if $s->{blk}{$nk};
        next if $nd >= 2 && $s->{nov}{$nk};               # neben einer Buslinie nicht senkrecht laufen
        next if $nd < 2 && $s->{noh} && $s->{noh}{$nk};   # neben einer waagrechten Buslinie nicht waagrecht laufen
        my $t = $s->{term}{$nk}; next if defined $t && $t ne $net;
        my $o = $s->{occ}{$nk}; my $cost = 1 + ($turn ? 6 : 0);
        if ($o && $o->{net} ne $net) {
          next if $o->{node} || $o->{ ori($nd) } || $goal->{$nk};   # fremder Knoten oder gleiche Richtung: verboten
          $cost += 3;                                               # Kreuzung: erlaubt, aber teurer
        }
        $push->($c + $cost, $ni, $nj, $nd, $k);
      }
    }
    last if $found;
  }
  return unless $found;
  my @path; my $k = $found;
  while (defined $k) { my ($i, $j, $d) = split /,/, $k; unshift @path, [$i, $j, $d]; $k = $prev{$k} }
  return \@path;
}

# Netz legen: @pins = ([x,y] der Stummel-Enden), erster = Startpunkt (Ausgang). Liefert Kanten-Liste oder undef.
sub route_net {
  my ($s, $net, $pins, $margin) = @_;
  # ohne Vorgabe: erst im engen Rahmen (12 Raster) suchen, bei Misserfolg mit groesserem Rahmen (Umwege um Bloecke)
  unless (defined $margin) { for my $mg (12, 60, 200) { my $r = $s->route_net($net, $pins, $mg); return $r if $r } return }
  my @c = map { [ cell(@$_) ] } @$pins;
  my @is = map { $_->[0] } @c; my @js = map { $_->[1] } @c;
  my $box = [ (sort { $a <=> $b } @is)[0] - $margin, (sort { $a <=> $b } @js)[0] - $margin, (sort { $b <=> $a } @is)[0] + $margin, (sort { $b <=> $a } @js)[0] + $margin ];
  my %tree = (key(@{ $c[0] }) => 1); my %edge;
  my @rest = sort { abs($c[$a][0] - $c[0][0]) + abs($c[$a][1] - $c[0][1]) <=> abs($c[$b][0] - $c[0][0]) + abs($c[$b][1] - $c[0][1]) } 1 .. $#c;
  for my $p (@rest) {
    next if $tree{ key(@{ $c[$p] }) };
    if ($ENV{LW_ROUTE_DEBUG} && $net =~ /$ENV{LW_ROUTE_DEBUG}/) { my ($pi, $pj) = @{ $c[$p] }; my ($ti, $tj) = @{ $c[0] };
      print STDERR "DBG $net $pi,$pj -> $ti,$tj: ", join(' ', map { my $k = "$_,$pj"; my $o = $s->{occ}{$k};
        "$_:" . ($s->{blk}{$k} ? 'B' : '') . (defined $s->{term}{$k} ? "T($s->{term}{$k})" : '') . ($o ? "O($o->{net}" . ($o->{node} ? ',n' : '') . join('', grep { $o->{$_} } qw(h v)) . ')' : '') . ($s->{noh} && $s->{noh}{$k} ? 'H' : '') } ($pi < $ti ? $pi .. $ti : $ti .. $pi)), "\n" }
    my $path = $s->search($net, @{ $c[$p] }, \%tree, $box) or return;
    for my $n (0 .. $#$path) { my ($i, $j) = @{ $path->[$n] }; $tree{"$i,$j"} = 1;
      if ($n) { my ($pi, $pj) = @{ $path->[ $n - 1 ] }; my $e = join ',', sort { $a cmp $b } "$pi,$pj", "$i,$j"; $edge{$e} = 1 } }
  }
  # Belegung eintragen
  my %deg; my %oris;
  for my $e (keys %edge) { my ($a, $b) = split /,(?=-?\d+,-?\d+$)/, $e; my ($i1, $j1) = split /,/, $a; my ($i2, $j2) = split /,/, $b;
    my $o = $i1 == $i2 ? 'v' : 'h'; for my $q ($a, $b) { $deg{$q}++; $oris{$q}{$o} = 1 } }
  for my $q (keys %deg) { my $c = $s->{occ}{$q} //= { net => $net }; $c->{net} = $net; $c->{$_} = 1 for keys %{ $oris{$q} };
    $c->{node} = 1 if $deg{$q} != 2 || keys %{ $oris{$q} } > 1 }
  $s->{occ}{ key(@$_) }{node} = 1 for @c;
  return [ map { [ map { [ split /,/ ] } split /,(?=-?\d+,-?\d+$)/ ] } keys %edge ];
}

# Pins an eine schon gezeichnete Leitung desselben Netzes anschliessen ("wire anbinden"):
# $seeds = Rasterzellen der vorhandenen Leitung (und Pin-Enden); jeder Pin wird an den naechsten Punkt des wachsenden
# Baums gelegt. Liefert (Kanten, Anschlusspunkte auf der alten Leitung als Zellen) oder () wenn kein Weg gefunden wurde.
sub route_tree {
  my ($s, $net, $pins, $seeds, $margin) = @_;
  unless (defined $margin) { for my $mg (12, 60, 200) { my @r = $s->route_tree($net, $pins, $seeds, $mg); return @r if @r } return }
  my @c = map { [ cell(@$_) ] } @$pins; return unless @c && @$seeds;
  my @all = (@c, @$seeds); my @is = sort { $a <=> $b } map { $_->[0] } @all; my @js = sort { $a <=> $b } map { $_->[1] } @all;
  my $box = [ $is[0] - $margin, $js[0] - $margin, $is[-1] + $margin, $js[-1] + $margin ];
  my %seed = map { (key(@$_) => 1) } @$seeds; my %tree = %seed; my (%edge, @joins);
  my $dist = sub { my $p = shift; my $b = 1e9; for my $q (@$seeds) { my $d = abs($p->[0] - $q->[0]) + abs($p->[1] - $q->[1]); $b = $d if $d < $b } $b };
  my %dd = map { ($_ => $dist->($c[$_])) } 0 .. $#c;
  for my $p (sort { $dd{$a} <=> $dd{$b} } 0 .. $#c) {
    next if $tree{ key(@{ $c[$p] }) };
    my $path = $s->search($net, @{ $c[$p] }, \%tree, $box) or return;
    my ($ei, $ej) = @{ $path->[-1] }; push @joins, [ $ei, $ej ] if $seed{"$ei,$ej"};
    for my $n (0 .. $#$path) { my ($i, $j) = @{ $path->[$n] }; $tree{"$i,$j"} = 1;
      if ($n) { my ($pi, $pj) = @{ $path->[ $n - 1 ] }; my $e = join ',', sort { $a cmp $b } "$pi,$pj", "$i,$j"; $edge{$e} = 1 } }
  }
  my %deg; my %oris;
  for my $e (keys %edge) { my ($a, $b) = split /,(?=-?\d+,-?\d+$)/, $e; my ($i1, $j1) = split /,/, $a; my ($i2, $j2) = split /,/, $b;
    my $o = $i1 == $i2 ? 'v' : 'h'; for my $q ($a, $b) { $deg{$q}++; $oris{$q}{$o} = 1 } }
  for my $q (keys %deg) { my $cc = $s->{occ}{$q} //= { net => $net }; $cc->{net} = $net; $cc->{$_} = 1 for keys %{ $oris{$q} };
    $cc->{node} = 1 if $deg{$q} != 2 || keys %{ $oris{$q} } > 1 }
  $s->{occ}{ key(@$_) }{node} = 1 for @c, @joins;
  return ([ map { [ map { [ split /,/ ] } split /,(?=-?\d+,-?\d+$)/ ] } keys %edge ], \@joins);
}

# Kanten (Rasterzellen-Paare) zu Leitungsstuecken in Einheiten zusammenfassen; Knoten = Pin-Enden, Knicke, Abzweige
sub segments {
  my ($edges, $pins) = @_;
  my %adj; for my $e (@$edges) { my ($p, $q) = @$e; push @{ $adj{"@$p"} }, $q; push @{ $adj{"@$q"} }, $p }
  my %pin = map { join(' ', cell(@$_)) => 1 } @$pins;
  my $vertex = sub { my $k = shift; my @n = @{ $adj{$k} || [] }; return 1 if @n != 2 || $pin{$k}; my ($i, $j) = split ' ', $k;
    my $h = grep { $_->[1] == $j } @n; return $h == 1 };   # Knick
  my (%used, @seg);
  for my $k (keys %adj) { next unless $vertex->($k); my ($i, $j) = split ' ', $k;
    for my $n (@{ $adj{$k} }) { my $ek = join '|', sort ("$i $j", "@$n"); next if $used{$ek};
      my ($ci, $cj) = ($i, $j); my ($ni, $nj) = @$n; my ($di, $dj) = ($ni - $ci, $nj - $cj);
      while (1) { $used{ join '|', sort ("$ci $cj", "$ni $nj") } = 1; ($ci, $cj) = ($ni, $nj); last if $vertex->("$ci $cj");
        ($ni, $nj) = ($ci + $di, $cj + $dj); last unless grep { $_->[0] == $ni && $_->[1] == $nj } @{ $adj{"$ci $cj"} } }
      push @seg, [ map { $_ * $G } $i, $j, $ci, $cj ] } }
  @seg = map { my ($x1, $y1, $x2, $y2) = @$_; ($x1 > $x2 || $y1 > $y2) ? [ $x2, $y2, $x1, $y1 ] : $_ } @seg;
  return \@seg;
}

1;

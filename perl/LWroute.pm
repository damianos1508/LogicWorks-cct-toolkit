package LWroute;
# Leitungsfuehrung (Router) auf dem LogicWorks-Raster (70 Einheiten).
# Jede Leitung wird mit einer Wegsuche (Dijkstra) gelegt:
#   - Bauteilkoerper und Anschlussstummel fremder Pins sind gesperrt,
#   - zwei verschiedene Netze duerfen nie auf derselben Linie liegen (nur senkrechtes Kreuzen ist erlaubt),
#   - an einer Kreuzung darf keine der beiden Leitungen abknicken (sonst saehe es wie eine Verbindung aus),
#   - jeder Knick kostet extra, damit die Leitungen gerade und uebersichtlich werden.
# Mehrpolige Netze: jeder weitere Pin wird an den schon gelegten Baum angeschlossen (T-Abzweig).
use strict;
use warnings;
use LWcct;
use List::Util qw(max min);

use constant {
  GRID       => LWcct::GRID,
  TURN_COST  => 6,
  CROSS_COST => 3,
  BUS_MARGIN => 2,             # Rasterfelder neben einer Buslinie, in denen nichts parallel laufen darf
};
my @STEP    = ([ 1, 0 ], [ -1, 0 ], [ 0, 1 ], [ 0, -1 ]);    # 0,1 waagerecht; 2,3 senkrecht
my @MARGINS = (12, 60, 200);    # Suchrahmen in Rasterfeldern: erst eng, bei Misserfolg weiter (Umwege um Bloecke)

# blocked:  gesperrte Zellen               terminal: Zelle -> Netz, dem das Pin-Ende gehoert
# occupied: Zelle -> { net, h, v, node }   no_v, no_h: Zellen ohne senkrechte bzw. waagrechte Leitungen
sub new {
  my ($class) = @_;
  return bless { blocked => {}, occupied => {}, terminal => {}, no_v => {}, no_h => {} }, $class;
}

sub key { return "$_[0],$_[1]" }

# Einheiten -> Rasterzelle
sub cell { return map { int(($_ + ($_ < 0 ? -GRID : GRID) / 2) / GRID) } @_[ 0, 1 ] }

# Zellen von (i1,j1) bis (i2,j2) auf einer Geraden
sub cells_between {
  my ($i1, $j1, $i2, $j2) = @_;
  my ($di, $dj) = ($i2 <=> $i1, $j2 <=> $j1);
  return map { [ $i1 + $_ * $di, $j1 + $_ * $dj ] } 0 .. max(abs($i2 - $i1), abs($j2 - $j1));
}

# ---------------------------------------------------------------- Hindernisse (Koordinaten in Einheiten)
sub block_rect {
  my ($self, $x0, $y0, $x1, $y1) = @_;
  my ($i0, $j0) = cell($x0, $y0);
  my ($i1, $j1) = cell($x1, $y1);
  for my $i ($i0 .. $i1) {
    $self->{blocked}{ key($i, $_) } = 1 for $j0 .. $j1;
  }
  return;
}

# Anschluss: Stummel vom Koerper (px,py) zum Ende (ox,oy) sperren, das Ende gehoert dem Netz
sub terminal {
  my ($self, $net, $px, $py, $ox, $oy) = @_;
  my @end = cell($ox, $oy);
  $self->{blocked}{ key(@$_) } = 1 for cells_between(cell($px, $py), @end);
  delete $self->{blocked}{ key(@end) };
  $self->{terminal}{ key(@end) } = $net;
  return;
}

# vorhandenes Leitungsstueck eines Netzes eintragen, das nicht neu gelegt wird
sub existing {
  my ($self, $net, $x1, $y1, $x2, $y2) = @_;
  my @from = cell($x1, $y1);
  my @to   = cell($x2, $y2);
  my $orientation = orientation(@from, @to) or return;
  $self->occupy($net, $orientation, @$_) for cells_between(@from, @to);
  $self->{occupied}{ key(@$_) }{node} = 1 for \@from, \@to;
  return;
}

# Buslinie: neben ihr keine parallelen Leitungen, sie saehen aus wie ein Teil des Busses
sub bus_line {
  my ($self, $net, $x1, $y1, $x2, $y2) = @_;
  $self->existing($net, $x1, $y1, $x2, $y2);
  my $vertical = $x1 == $x2;
  my $keep_out = $self->{ $vertical ? 'no_v' : 'no_h' };
  for my $cell (cells_between(cell($x1, $y1), cell($x2, $y2))) {
    my ($i, $j) = @$cell;
    for my $offset (map { (-$_, $_) } 1 .. BUS_MARGIN) {
      $keep_out->{ $vertical ? key($i + $offset, $j) : key($i, $j + $offset) } = 1;
    }
  }
  return;
}

sub orientation {
  my ($i1, $j1, $i2, $j2) = @_;
  return $i1 == $i2 ? 'v' : $j1 == $j2 ? 'h' : undef;
}

sub occupy {
  my ($self, $net, $orientation, $i, $j) = @_;
  my $cell = $self->{occupied}{ key($i, $j) } //= {};
  $cell->{net} = $net;
  $cell->{$orientation} = 1;
  return;
}

# ---------------------------------------------------------------- Wegsuche
# Weg von Zelle $start zu einer Zelle in %$goal -> [[i,j], ..] oder undef. $box = [i0, j0, i1, j1] begrenzt die Suche.
# Zustand = Zelle und Laufrichtung; die Warteschlange hat je Kostenstufe ein Fach.
sub search {
  my ($self, $net, $start, $goal, $box) = @_;
  my ($i0, $j0, $i1, $j1) = @$box;
  my $start_key = key(@$start);
  my @queue     = ([ map { [ @$start, $_, undef ] } 0 .. $#STEP ]);
  my %previous;    # Zustand -> Vorgaenger; jeder Zustand wird zuerst mit seinen kleinsten Kosten erreicht
  for (my $cost = 0; $cost <= $#queue; $cost++) {
    while (my $state = shift @{ $queue[$cost] }) {
      my ($i, $j, $direction, $from) = @$state;
      my $here  = key($i, $j);
      my $state_key = "$here,$direction";
      next if exists $previous{$state_key};
      $previous{$state_key} = $from;
      return path_to($state_key, \%previous) if $goal->{$here} && $here ne $start_key;

      my $foreign = $self->{occupied}{$here};
      $foreign = undef if $foreign && $foreign->{net} eq $net;
      for my $next (0 .. $#STEP) {
        next if defined $from && $next == ($direction ^ 1);    # nicht umkehren
        my $turn = defined $from && $next != $direction;
        next if $turn && $foreign;                             # nie auf fremder Leitung abknicken
        my ($ni, $nj) = ($i + $STEP[$next][0], $j + $STEP[$next][1]);
        next if $ni < $i0 || $ni > $i1 || $nj < $j0 || $nj > $j1;
        my $step = $self->step_cost($net, "$ni,$nj", $next < 2 ? 'h' : 'v', $goal) // next;
        push @{ $queue[ $cost + $step + ($turn ? TURN_COST : 0) ] }, [ $ni, $nj, $next, $state_key ];
      }
    }
  }
  return;
}

# Kosten, die Zelle $key in Richtung $orientation zu betreten; undef = verboten
sub step_cost {
  my ($self, $net, $key, $orientation, $goal) = @_;
  return if $self->{blocked}{$key} || $self->{"no_$orientation"}{$key};
  my $owner = $self->{terminal}{$key};
  return if defined $owner && $owner ne $net;
  my $other = $self->{occupied}{$key};
  return 1 if !$other || $other->{net} eq $net;
  return if $other->{node} || $other->{$orientation} || $goal->{$key};    # fremder Knoten oder gleiche Richtung
  return 1 + CROSS_COST;
}

sub path_to {
  my ($state, $previous) = @_;
  my @path;
  while (defined $state) {
    my ($i, $j) = split /,/, $state;
    unshift @path, [ $i, $j ];
    $state = $previous->{$state};
  }
  return \@path;
}

# ---------------------------------------------------------------- Netze legen
# Netz legen: $pins = Pin-Enden [x,y] in Einheiten. Jeder Pin wird an den wachsenden Baum angeschlossen; der Baum
# beginnt bei $seeds (Rasterzellen einer vorhandenen Leitung), sonst beim ersten Pin.
# -> (Kanten [[i,j],[i,j]], Anschlusspunkte auf $seeds als Zellen) oder (), wenn kein Weg gefunden wurde.
sub route {
  my ($self, $net, $pins, $seeds) = @_;
  my @cells = map { [ cell(@$_) ] } @$pins;
  $seeds //= [ $cells[0] ];
  return unless @cells && @$seeds;
  for my $margin (@MARGINS) {
    my @result = $self->route_within($net, \@cells, $seeds, $margin);
    return @result if @result;
  }
  return;
}

sub route_within {
  my ($self, $net, $cells, $seeds, $margin) = @_;
  my @i   = map { $_->[0] } @$cells, @$seeds;
  my @j   = map { $_->[1] } @$cells, @$seeds;
  my $box = [ min(@i) - $margin, min(@j) - $margin, max(@i) + $margin, max(@j) + $margin ];
  my %seed = map { key(@$_) => 1 } @$seeds;
  my %tree = %seed;
  my (%edges, @joins);
  my @distance = map { distance($_, $seeds) } @$cells;
  for my $cell (@$cells[ sort { $distance[$a] <=> $distance[$b] } 0 .. $#$cells ]) {
    if ($tree{ key(@$cell) }) {
      push @joins, $cell if $seed{ key(@$cell) };
      next;
    }
    my $path = $self->search($net, $cell, \%tree, $box) or return;
    push @joins, $path->[-1] if $seed{ key(@{ $path->[-1] }) };
    $tree{ key(@$_) } = 1 for @$path;
    $edges{ edge_key(@$path[ $_ - 1, $_ ]) } = 1 for 1 .. $#$path;
  }
  my @edges = map { my @c = split /,/; [ [ @c[ 0, 1 ] ], [ @c[ 2, 3 ] ] ] } sort keys %edges;
  $self->occupy_edges($net, \@edges);
  $self->{occupied}{ key(@$_) }{node} = 1 for @$cells, @joins;
  return (\@edges, \@joins);
}

sub distance {
  my ($cell, $others) = @_;
  return min(map { abs($cell->[0] - $_->[0]) + abs($cell->[1] - $_->[1]) } @$others);
}

sub edge_key { return join ',', sort map { key(@$_) } @_ }

# Kanten als belegt eintragen; Enden, Abzweige und Knicke sind Knoten, die niemand kreuzen darf
sub occupy_edges {
  my ($self, $net, $edges) = @_;
  my (%degree, %orientations);
  for my $edge (@$edges) {
    my $orientation = orientation(map { @$_ } @$edge);
    for my $cell (@$edge) {
      $self->occupy($net, $orientation, @$cell);
      $degree{ key(@$cell) }++;
      $orientations{ key(@$cell) }{$orientation} = 1;
    }
  }
  for my $key (keys %degree) {
    $self->{occupied}{$key}{node} = 1 if $degree{$key} != 2 || keys %{ $orientations{$key} } > 1;
  }
  return;
}

# Kanten zu Leitungsstuecken [x1,y1,x2,y2] in Einheiten zusammenfassen; geteilt wird an Pin-Enden, Knicken und Abzweigen
sub segments {
  my ($edges, $pins) = @_;
  my %neighbours;
  for my $edge (@$edges) {
    my ($from, $to) = @$edge;
    push @{ $neighbours{ key(@$from) } }, $to;
    push @{ $neighbours{ key(@$to) } },   $from;
  }
  my %is_pin = map { key(cell(@$_)) => 1 } @$pins;
  my (%used, @segments);
  for my $start (sort grep { $is_pin{$_} || !is_straight($_, $neighbours{$_}) } keys %neighbours) {
    my @from = split /,/, $start;
    for my $next (@{ $neighbours{$start} }) {
      next if $used{ edge_key(\@from, $next) };
      my @step = ($next->[0] - $from[0], $next->[1] - $from[1]);
      my @end  = @from;
      do {
        my @ahead = ($end[0] + $step[0], $end[1] + $step[1]);
        $used{ edge_key(\@end, \@ahead) } = 1;
        @end = @ahead;
      } until $is_pin{ key(@end) } || !is_straight(key(@end), $neighbours{ key(@end) });
      my @ends = $step[0] < 0 || $step[1] < 0 ? (@end, @from) : (@from, @end);
      push @segments, [ map { $_ * GRID } @ends ];
    }
  }
  return \@segments;
}

# laeuft die Leitung durch diese Zelle geradeaus?
sub is_straight {
  my ($key, $neighbours) = @_;
  return 0 if @$neighbours != 2;
  my (undef, $row) = split /,/, $key;
  return 1 != grep { $_->[1] == $row } @$neighbours;
}

1;

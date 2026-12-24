package LWlayout;
# Bauteile nach Signalfluss in Spalten anordnen ("anordnen" in lw-build): Spalte = laengster Weg von den Quellen, ohne
# Rueckkopplungen; Bauteile ohne Ausgang (Anzeigen) in die letzte Spalte. Innerhalb einer Spalte nach der mittleren Hoehe
# der Vorgaenger sortiert (weniger Kreuzungen). Zwischen den Spalten bleibt ein Kanal, breit genug fuer eine senkrechte
# Leitung je Netz, das dort beginnt.
use strict;
use warnings;
use LWcct;
use List::Util qw(max min sum);

use constant {
  MAX_X       => 30000,    # LogicWorks speichert Koordinaten mit 16 Bit; weiter rechts beginnt eine neue Reihe
  ROW_GAP     => 1400,
  DEVICE_GAP  => 630,
  STUB        => 140,
  TRACK       => 140,      # Platz je senkrechter Leitung im Kanal
  UNCONNECTED => 1e6,      # Bauteile ohne platzierten Vorgaenger ans Ende der Spalte
};

# Alle ohne Koordinaten gesetzten Bauteile anordnen; linke obere Ecke bei $x0, $y0
sub arrange {
  my ($edit, $x0, $y0) = @_;
  my @devices = grep { $_->{auto} && $edit->pins($_) } $edit->devices or return;
  my $graph   = signal_graph($edit, @devices);
  my $column  = columns($edit, $graph, @devices);
  mirror_sinks($edit, @devices);

  my ($x, $y, $lowest) = ($x0, $y0, $y0);
  my %height;    # Bauteil -> y; gesetzt, sobald seine Spalte angeordnet ist
  my $last = max(values %$column);
  for my $number (0 .. $last) {
    my @members = by_predecessors($graph, \%height, grep { $column->{ $_->{id} } == $number } @devices) or next;
    my %box     = map { ($_->{id} => body_box($edit, $_)) } @members;
    my $width   = max(map { $_->{right} - $_->{left} } values %box);
    if ($x > $x0 && $x + STUB + $width > MAX_X) { ($x, $y) = ($x0, $lowest + ROW_GAP) }
    my $next_y = $y;
    for my $device (@members) {
      my $box = $box{ $device->{id} };
      @$device{qw(x y)} = ($x + STUB - $box->{left}, $next_y - $box->{top});
      $height{ $device->{id} } = $next_y;
      $next_y += $box->{bottom} - $box->{top} + DEVICE_GAP;
    }
    $lowest = max($lowest, $next_y);
    my $tracks = 1 + sum(map { $graph->{driven}{ $_->{id} } // 0 } @members);
    $x += $width + 2 * STUB + TRACK * $tracks;
  }
  $edit->redraw_stubs(@devices);
  printf "  angeordnet: %d Bauteile in %d Spalten\n", scalar @devices, $last + 1;
  return;
}

# { next, previous: Bauteil -> { Bauteil }, driven: Bauteil -> Zahl der Netze, die es treibt }
sub signal_graph {
  my ($edit, @devices) = @_;
  my %included = map { ($_->{id} => 1) } @devices;
  my %graph    = (next => { map { ($_->{id} => {}) } @devices }, previous => { map { ($_->{id} => {}) } @devices });
  for my $net (@{ $edit->{nets} }) {
    my (@sources, @targets);
    for my $pin ($edit->net_pins($net)) {
      my $id = $edit->device_of($pin)->{id};
      next unless $included{$id};
      push @{ $edit->pin_info($pin)->{out} ? \@sources : \@targets }, $id;
    }
    for my $source (@sources) {
      $graph{driven}{$source}++;
      for my $target (grep { $_ ne $source } @targets) {
        $graph{next}{$source}{$target}     = 1;
        $graph{previous}{$target}{$source} = 1;
      }
    }
  }
  return \%graph;
}

# Bauteil -> Spalte
sub columns {
  my ($edit, $graph, @devices) = @_;
  my ($order, $forward) = signal_order($graph, map { $_->{id} } @devices);
  my %column = map { ($_ => 0) } @$order;
  for my $id (@$order) {
    $column{$_} = max($column{$_}, $column{$id} + 1) for @{ $forward->{$id} };
  }
  my $last  = max(values %column);
  my %drives = map { ($_->{id} => has_output($edit, $_)) } @devices;
  my @inner  = grep { %{ $graph->{previous}{$_} } } map { $_->{id} } @devices;
  $column{$_} = $last for grep { !$drives{$_} } @inner;
  # so spaet wie moeglich, direkt vor den ersten Verbraucher (kuerzere Leitungen); Eingabebauteile bleiben in Spalte 0
  for my $id (sort { $column{$b} <=> $column{$a} } @inner) {
    my @consumers = grep { $drives{$_} } @{ $forward->{$id} } or next;
    $column{$id} = max($column{$id}, min(map { $column{$_} } @consumers) - 1);
  }
  return \%column;
}

# Tiefensuche -> (Bauteile in Signalrichtung, Bauteil -> Nachfolger ohne Rueckkopplungen)
sub signal_order {
  my ($graph, @ids) = @_;
  my (%state, %forward, @finished);
  my $visit;
  $visit = sub {
    my ($id) = @_;
    $state{$id} = 'offen';
    for my $next (sort keys %{ $graph->{next}{$id} }) {
      next if ($state{$next} // '') eq 'offen';    # Rueckkopplung
      push @{ $forward{$id} }, $next;
      $visit->($next) unless $state{$next};
    }
    $state{$id} = 'fertig';
    unshift @finished, $id;
  };
  my @sources = grep { !%{ $graph->{previous}{$_} } } @ids;
  for my $id (@sources, @ids) {
    $visit->($id) unless $state{$id};
  }
  return (\@finished, \%forward);
}

sub has_output {
  my ($edit, $device) = @_;
  return scalar grep { $_->{out} } @{ $edit->type_of($device)->{pins} };
}

# Senken mit Pins rechts (Port Out) spiegeln: Sie stehen rechts, ihr Pin muss nach links zum Signal zeigen
sub mirror_sinks {
  my ($edit, @devices) = @_;
  for my $device (grep { !has_output($edit, $_) } @devices) {
    my $type = $edit->type_of($device);
    $device->{flags} = 'A' unless grep { $_->{x} * 2 <= LWcct::mirror_w($type) } @{ $type->{pins} };
  }
  return;
}

sub by_predecessors {
  my ($graph, $height, @devices) = @_;
  my %mean;
  for my $id (map { $_->{id} } @devices) {
    my @placed = grep { defined } map { $height->{$_} } keys %{ $graph->{previous}{$id} };
    $mean{$id} = @placed ? sum(@placed) / @placed : UNCONNECTED;
  }
  return sort { $mean{ $a->{id} } <=> $mean{ $b->{id} } } @devices;
}

# Rechteck der Pin-Ansatzpunkte, relativ zur Lage des Bauteils
sub body_box {
  my ($edit, $device) = @_;
  my $type  = $edit->type_of($device);
  my @lines = map { [ LWcct::pin_line($type, { %$device, x => 0, y => 0 }, $_) ] } @{ $type->{pins} };
  my @x     = map { $_->[0] } @lines;
  my @y     = map { $_->[1] } @lines;
  return { left => min(@x), right => max(@x), top => min(@y), bottom => max(@y) };
}

1;

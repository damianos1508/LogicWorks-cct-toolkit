package LWdrawing;
# Gezeichnetes Teilstueck eines Netzes: (?(z..)(Z Rahmen)[Name](= x1 y1 x2 y2)..(>(Y Bauteil Pin)(=(G..) Stummel)..)..)
# als { head => [Texte vor den Leitungen], wires => [[x1, y1, x2, y2, Flags]], pins => [{ text, pin, stub }] };
# pin = "Bauteil.Nummer", stub = Leitungsstueck des Anschlusses. Punkte sind [x, y].
use strict;
use warnings;
use LWcct;
use List::Util qw(max min);

use constant {
  END_FIRST    => 0x14,    # Flags eines Stummels, dessen erster Punkt das aeussere Ende ist
  BODY_FIRST   => 0xC,
  DOT_AT_FIRST => 1,       # Abzweigpunkt am 1. bzw. 2. Endpunkt eines Leitungsstuecks
  DOT_AT_LAST  => 2,
  FRAME_MARGIN => 0x5B,
};

# ---------------------------------------------------------------- lesen und schreiben
sub parse {
  my ($text) = @_;
  my %drawing = (head => [], wires => [], pins => []);
  for my $entry (LWcct::split_entries($text)) {
    if ($entry =~ /^\(=/) { push @{ $drawing{wires} }, LWcct::segments($entry) }
    elsif ($entry =~ /^\(>\(Y([0-9A-F]+) ([0-9A-F]+)\)/) {
      my $pin = "$1." . hex $2;
      my ($stub) = LWcct::segments($entry);
      push @{ $drawing{pins} }, { text => $entry, pin => $pin, stub => $stub };
    }
    else { push @{ $drawing{head} }, $entry }
  }
  return \%drawing;
}

sub text {
  my ($drawing) = @_;
  my @wires = @{ $drawing->{wires} };
  my @pins  = @{ $drawing->{pins} };
  mark_junctions(\@wires, map { wire_end($drawing, $_) } @pins);
  my @points = map { ends($_) } @wires, grep { defined } map { $_->{stub} } @pins;
  my @head   = map { @points && /^\(Z-?[0-9A-F]+ / ? frame(@points) : $_ } @{ $drawing->{head} };
  return join '', '(?', @head, wires_text(@wires), (map { $_->{text} } @pins), ')';
}

# Rahmen (Z ..) um Punkte
sub frame {
  my @points = @_;
  my @x = map { $_->[0] } @points;
  my @y = map { $_->[1] } @points;
  return LWcct::entry('Z', LWcct::hex_list(
    min(@x) - FRAME_MARGIN, min(@y) - FRAME_MARGIN, max(@x) + FRAME_MARGIN, max(@y) + FRAME_MARGIN));
}

sub wires_text {
  return join '', map {
    my ($x1, $y1, $x2, $y2, $flags) = @$_;
    LWcct::entry('=', $flags ? LWcct::entry('G', LWcct::hxs($flags)) : '', LWcct::hex_list($x1, $y1, $x2, $y2))
  } @_;
}

# Abzweigpunkte setzen: jeder Knoten mit 3 oder mehr Enden (Leitungen und Pin-Enden @ends) genau einmal
sub mark_junctions {
  my ($wires, @ends) = @_;
  my (%count, %marked);
  $count{"@$_"}++ for @ends, map { ends($_) } @$wires;
  for my $wire (@$wires) {
    my ($first, $last) = map { "@$_" } ends($wire);
    my $flags = ($wire->[4] // 0) & ~(DOT_AT_FIRST | DOT_AT_LAST);
    $flags |= DOT_AT_FIRST if $count{$first} >= 3 && !$marked{$first}++;
    $flags |= DOT_AT_LAST  if $count{$last} >= 3  && !$marked{$last}++;
    $wire->[4] = $flags;
  }
  return;
}

# ---------------------------------------------------------------- Lage
sub ends {
  my ($segment) = @_;
  return ([ @$segment[ 0, 1 ] ], [ @$segment[ 2, 3 ] ]);
}

sub lies_on {
  my ($point, $segment) = @_;
  my ($x, $y) = @$point;
  my ($x1, $y1, $x2, $y2) = @$segment;
  return $x == $x1 && ($y - $y1) * ($y - $y2) <= 0 if $x1 == $x2;
  return $y1 == $y2 && $y == $y1 && ($x - $x1) * ($x - $x2) <= 0;
}

# Stummel eines Anschlusses "(>..)" -> (Punkt am Koerper, aeusseres Ende), () ohne gezeichneten Stummel
sub stub_points {
  my ($attachment) = @_;
  my ($stub) = LWcct::segments($attachment) or return;
  my @points = ends($stub);
  return $stub->[4] == END_FIRST ? reverse @points : @points;
}

# Ende des Stummels, an dem die Leitung ansetzt; () ohne gezeichneten Stummel
sub wire_end {
  my ($drawing, $pin) = @_;
  return unless $pin->{stub};
  my @ends = ends($pin->{stub});
  for my $end (@ends) {
    return $end if grep { lies_on($end, $_) } @{ $drawing->{wires} };
  }
  my %other_end = map { ("@$_" => 1) } map { ends($_->{stub}) } grep { $_ != $pin && $_->{stub} } @{ $drawing->{pins} };
  for my $end (@ends) {
    return $end if $other_end{"@$end"};
  }
  return (stub_points($pin->{text}))[1];
}

# ---------------------------------------------------------------- aendern
# Pin entfernen und die Leitung bis zum naechsten Abzweig oder Pin zurueckbauen
sub remove_pin {
  my ($drawing, $pin) = @_;
  $drawing->{pins} = [ grep { $_->{pin} ne $pin } @{ $drawing->{pins} } ];
  my %is_pin = map { ("@$_" => 1) } map { wire_end($drawing, $_) } @{ $drawing->{pins} };
  while (defined(my $index = loose_wire($drawing->{wires}, \%is_pin))) {
    splice @{ $drawing->{wires} }, $index, 1;
  }
  return;
}

# Nummer eines Leitungsstuecks mit freiem Ende (ein T auf eine Leitungsmitte ist nicht frei); undef, wenn es keins gibt
sub loose_wire {
  my ($wires, $is_pin) = @_;
  my %count;
  $count{"@$_"}++ for map { ends($_) } @$wires;
  for my $index (0 .. $#$wires) {
    for my $end (ends($wires->[$index])) {
      next if $count{"@$end"} > 1 || $is_pin->{"@$end"};
      return $index unless grep { $_ != $index && lies_on($end, $wires->[$_]) } 0 .. $#$wires;
    }
  }
  return;
}

# Liegt der Punkt auf der Zeichnung? Ein Leitungsstueck, das dort weiterlaeuft, wird geteilt.
sub split_at {
  my ($drawing, $point) = @_;
  for my $wire (@{ $drawing->{wires} }) {
    next unless lies_on($point, $wire);
    my ($first, $last) = ends($wire);
    if ("@$first" ne "@$point" && "@$last" ne "@$point") {
      push @{ $drawing->{wires} }, [ @$point, @$last, 0 ];
      @$wire[ 2, 3 ] = @$point;
    }
    return 1;
  }
  return scalar grep { "@$_" eq "@$point" } map { wire_end($drawing, $_) } @{ $drawing->{pins} };
}

# Text eines Teilstuecks mit neuem Netznamen
sub renamed {
  my ($text, $name) = @_;
  my $node = LWcct::parse($text)->{kids}[0];
  my ($label) = grep { LWcct::is_name($_) } LWcct::kids($node, LWcct::ATTRIBUTE);
  if ($label) {
    return LWcct::apply_edits($text, LWcct::replace_node(LWcct::required($label, 'g'), LWcct::str_tag('g', $name)));
  }
  my ($end) = map { (stub_points($_->{text}))[1] // () } @{ parse($text)->{pins} };
  die "Teilstueck von Netz '$name' hat keinen Anschluss\n" unless $end;
  return LWcct::apply_edits($text, [ LWcct::required($node, 'Z')->{end}, 0, LWcct::name_attr(@$end, $name) ]);
}

1;

package LWwires;
# Verbindungen als Leitungen zeichnen ("wire" in lw-build). Den Weg sucht LWroute auf dem 70er-Raster: um Bauteile herum,
# nie auf einer fremden Leitung, Kreuzungen nur senkrecht, moeglichst wenige Knicke.
use strict;
use warnings;
use LWcct;
use LWdrawing;
use LWroute;
use List::Util qw(first max min);

use constant {
  GRID       => LWcct::GRID,
  BODY_DEPTH => 420,           # angenommene Tiefe eines Koerpers, dessen Pins alle auf einer Seite liegen
};

# %request: draw, first, attach = Netznamen (draw und attach auch "alle")
# -> (Zahl der gezeichneten Netze, Meldungen zu nicht gezeichneten)
sub draw {
  my ($edit, $buses, %request) = @_;
  my $self = bless {
    edit   => $edit,
    router => LWroute->new,
    end    => {},              # Pin -> aeusseres Ende seines Stummels
    owner  => {},              # Pin -> Kennung beim Router, wenn sein Netz in Gruppen gelegt wird
    groups => {},              # Netz -> Gruppen von Pins, die je eine eigene Zeichnung bekommen
    drawn  => 0,
    failed => [],
  }, __PACKAGE__;
  my @nets = grep { $edit->net_pins($_) > 1 } $self->requested('wire', \&is_undrawn, @{ $request{draw} });
  $self->block_body($_) for $edit->devices;
  $self->find_pin_ends;
  $self->group_by_breakout($_) for @nets;
  $self->add_terminals;
  $self->add_existing_lines($buses, @nets);

  my %rank = map { ($request{first}[$_] => $_) } reverse 0 .. $#{ $request{first} };
  my %size = map { ($_ => scalar $edit->net_pins($_)) } @nets;
  my $rank = sub { $rank{ $_[0]{name} // '' } // @{ $request{first} } };
  $self->draw_net($_) for sort { $rank->($a) <=> $rank->($b) || $size{$b} <=> $size{$a} } @nets;
  $self->attach_net($_) for $self->requested('wire anbinden', \&is_partly_drawn, @{ $request{attach} });
  return ($self->{drawn}, @{ $self->{failed} });
}

# Netze zu Namen; "alle" steht fuer alle Netze, auf die $matches zutrifft
sub requested {
  my ($self, $command, $matches, @names) = @_;
  my $edit = $self->{edit};
  my (%seen, @nets);
  for my $name (@names) {
    if (lc $name eq 'alle') { push @nets, grep { $matches->($_) } $edit->live_nets }
    else { push @nets, $edit->net_named($name) // die "$command: Netz $name nicht gefunden\n" }
  }
  return grep { !$seen{$_}++ } @nets;
}

sub is_undrawn      { return !grep { !$_->{stub} } @{ $_[0]{parts} } }
sub is_partly_drawn { return !is_undrawn($_[0]) && grep { $_->{stub} } @{ $_[0]{parts} } }

sub fail {
  my ($self, $net, $reason) = @_;
  push @{ $self->{failed} }, ($net->{name} // '?') . " ($reason)";
  return;
}

# ---------------------------------------------------------------- Hindernisse
# Koerper = Rechteck der Pin-Ansatzpunkte, quer zu den Pins um ein Rasterfeld erweitert. Liegen alle Pins auf einer
# Linie (z. B. Tastatur), reicht er BODY_DEPTH auf die andere Seite.
sub block_body {
  my ($self, $device) = @_;
  my $edit = $self->{edit};
  return if $device->{tname} eq 'Breakout' || !$edit->type_of($device);
  my @lines = $self->pin_lines($device) or return;
  my @x = map { $_->[0] } @lines;
  my @y = map { $_->[1] } @lines;
  my ($left, $right, $top, $bottom) = (min(@x), max(@x), min(@y), max(@y));
  my ($px, $py, $ex, $ey) = @{ $lines[0] };
  if ($top == $bottom && $px == $ex) {
    ($top, $bottom) = $ey > $py ? ($top - BODY_DEPTH, $bottom) : ($top, $bottom + BODY_DEPTH);
    ($left, $right) = ($left - GRID, $right + GRID);
  }
  else {
    if ($left == $right) {
      ($left, $right) = (grep { $_->[2] > $_->[0] } @lines) ? ($left - BODY_DEPTH, $right) : ($left, $right + BODY_DEPTH);
    }
    ($top, $bottom) = ($top - GRID, $bottom + GRID);
  }
  $self->{router}->block_rect($left, $top, $right, $bottom);
  return;
}

# Pins als [x, y am Koerper, x, y am Ende]; gedrehte Bauteile stehen mit ihren Anschluessen in der Datei
sub pin_lines {
  my ($self, $device) = @_;
  my $edit = $self->{edit};
  my $type = $edit->type_of($device);
  return map { [ LWcct::pin_line($type, $device, $_) ] } @{ $type->{pins} } if $device->{flags} !~ /[^A]/;
  my @attachments = grep { defined } map { $edit->{attachment}{$_} } $edit->pins($device);
  return grep { @$_ } map { [ map { @$_ } LWdrawing::stub_points($_) ] } @attachments;
}

sub find_pin_ends {
  my ($self) = @_;
  my $edit = $self->{edit};
  for my $device (grep { $edit->type_of($_) } $edit->devices) {
    my @pins = $edit->pins($device);
    shift @pins if $device->{tname} eq 'Breakout';    # Bus-Pin
    for my $pin (@pins) {
      $self->{end}{$pin} = $edit->pin_end($pin) // next;
    }
  }
  return;
}

# Stummel sperren; das Ende gehoert dem Netz, bei einem freien Pin niemandem
sub add_terminals {
  my ($self) = @_;
  my $edit = $self->{edit};
  for my $pin (sort keys %{ $self->{end} }) {
    my ($body, $end) = LWdrawing::stub_points($edit->attachment($pin));
    $self->{router}->terminal($self->router_name($pin) // "frei:$pin", @$body, @$end);
  }
  return;
}

sub router_name {
  my ($self, $pin) = @_;
  my $net = $self->{edit}{net_of}{$pin};
  return $self->{owner}{$pin} // (defined $net ? "$net" : undef);
}

# Leitungen der Netze, die nicht neu gelegt werden, und alle Buslinien
sub add_existing_lines {
  my ($self, $buses, @new_nets) = @_;
  my ($edit, $router) = @$self{qw(edit router)};
  my %is_new = map { ($_ => 1) } @new_nets;
  for my $net (grep { !$is_new{$_} } $edit->live_nets) {
    $router->existing("$net", @$_[ 0 .. 3 ]) for map { LWcct::segments($_->{text}) } @{ $net->{parts} };
  }
  for my $bus (@{ $edit->{circuit}{buses} }) {
    next unless grep { $edit->is_kept($_->{dev}) } @{ $bus->{pins} };
    $router->existing("bus$bus->{id}", @$_[ 0 .. 3 ]) for LWcct::segments(LWcct::raw($edit->{m}, $bus->{node}));
  }
  $router->bus_line('neuer Bus', @$_) for $buses->obstacles;
  return;
}

# ---------------------------------------------------------------- Netze legen
# Ein Netz mit Breakout-Pins wird nicht am Stueck gelegt: Jeder andere Pin kommt zum naechsten Breakout-Pin, den Rest
# traegt der Bus. Ein Breakout ohne eigenen Partner kommt zur Gruppe des naechsten anderen Pins.
sub group_by_breakout {
  my ($self, $net) = @_;
  my $edit = $self->{edit};
  my @pins      = grep { $self->{end}{$_} } $edit->net_pins($net);
  my @breakouts = grep { $edit->is_breakout($_) } @pins or return;
  my @others    = grep { !$edit->is_breakout($_) } @pins;
  my %group     = map { ($_ => [$_]) } @breakouts;
  my %group_of;
  for my $pin (@others) {
    $group_of{$pin} = $group{ $self->nearest($pin, @breakouts) };
    push @{ $group_of{$pin} }, $pin;
  }
  for my $breakout (grep { @{ $group{$_} } == 1 } @breakouts) {
    my $partner = $self->nearest($breakout, @others) // next;
    push @{ $group_of{$partner} }, $breakout;
    delete $group{$breakout};
  }
  my $end    = $self->{end};
  my @groups = map { $group{$_} }
    sort { $end->{$a}[1] <=> $end->{$b}[1] || $end->{$a}[0] <=> $end->{$b}[0] } grep { $group{$_} } @breakouts;
  for my $number (0 .. $#groups) {
    $self->{owner}{$_} = "$net#$number" for @{ $groups[$number] };
  }
  $self->{groups}{$net} = \@groups;
  return;
}

sub nearest {
  my ($self, $pin, @candidates) = @_;
  my $from = $self->{end}{$pin};
  my %distance;
  for my $candidate (@candidates) {
    my $to = $self->{end}{$candidate};
    $distance{$candidate} = abs($from->[0] - $to->[0]) + abs($from->[1] - $to->[1]);
  }
  my ($nearest) = sort { $distance{$a} <=> $distance{$b} } @candidates;
  return $nearest;
}

sub draw_net {
  my ($self, $net) = @_;
  my $edit = $self->{edit};
  my @pins = $edit->net_pins($net);
  return unless $self->on_grid($net, @pins);
  my @parts;
  for my $group (@{ $self->{groups}{$net} // [ \@pins ] }) {
    if (@$group == 1) {
      push @parts, $edit->stub_part($group->[0], $net->{name});
      $self->fail($net, "Breakout-Pin $group->[0] ohne Partner");
      next;
    }
    push @parts, $self->drawn_part($net, @$group) // return $self->fail($net, 'kein Weg gefunden');
  }
  $net->{parts}   = \@parts;
  $net->{changed} = 1;
  $self->{drawn}++;
  return;
}

sub on_grid {
  my ($self, $net, @pins) = @_;
  my @off = grep { !$self->{end}{$_} || grep { $_ % GRID } @{ $self->{end}{$_} } } @pins or return 1;
  $self->fail($net, "Pin nicht im 70er-Raster: @off");
  return 0;
}

# Teilstueck mit Leitungen zwischen den Pins, gelegt ab dem Ausgang; undef, wenn es keinen Weg gibt
sub drawn_part {
  my ($self, $net, @pins) = @_;
  my $edit   = $self->{edit};
  my $source = first { $edit->pin_info($_)->{out} && !$edit->is_breakout($_) } @pins;
  $source //= $pins[0];
  my @ends = map { $self->{end}{$_} } $source, grep { $_ ne $source } @pins;
  my ($edges) = $self->{router}->route($self->router_name($source), \@ends) or return;
  my $wires = LWroute::segments($edges, \@ends);
  LWdrawing::mark_junctions($wires, @ends);
  my $text = LWcct::entry('?',
    LWcct::entry('z', LWcct::hxs($edit->object_id)),
    LWdrawing::frame(@ends, map { LWdrawing::ends($_) } @$wires),
    defined $net->{name} ? LWcct::hidden_name_attr($net->{name}) : '',
    LWdrawing::wires_text(@$wires),
    map { $edit->attachment($_) } @pins);
  return { text => $text, pins => \@pins };
}

# ---------------------------------------------------------------- anbinden
# Pins, die nur per Namens-Stummel am Netz haengen, mit einer Leitung an seine Zeichnung anschliessen (T-Abzweig). Das
# getroffene Leitungsstueck wird am Abzweig geteilt, wie LogicWorks es speichert.
sub attach_net {
  my ($self, $net) = @_;
  my $edit  = $self->{edit};
  my @drawn = grep { !$_->{stub} } @{ $net->{parts} } or return $self->fail($net, 'anbinden: keine Zeichnung');
  my @pins  = map { @{ $_->{pins} } } grep { $_->{stub} } @{ $net->{parts} } or return;
  return unless $self->on_grid($net, @pins);

  my @drawings = map { LWdrawing::parse($_->{text}) } @drawn;
  my @ends     = map { $self->{end}{$_} } @pins;
  my ($edges, $joins) = $self->{router}->route("$net", \@ends, [ map { grid_cells($_) } @drawings ])
    or return $self->fail($net, 'anbinden: kein Weg gefunden');
  my @joins = map { [ map { $_ * GRID } @$_ ] } @$joins;
  my %hit;    # Zeichnungen, an die angeschlossen wird; sie werden zu einer
  for my $join (@joins) {
    $hit{ first { LWdrawing::split_at($drawings[$_], $join) } 0 .. $#drawings } = 1;
  }
  my ($target, @merged) = sort { $a <=> $b } keys %hit;
  my $drawing = $drawings[$target];
  for my $other (@drawings[@merged]) {
    push @{ $drawing->{$_} }, @{ $other->{$_} } for qw(wires pins);
  }
  my $new_pins = LWdrawing::parse(LWcct::entry('?', map { $edit->attachment($_) } @pins))->{pins};
  push @{ $drawing->{wires} }, @{ LWroute::segments($edges, [ @ends, @joins ]) };
  push @{ $drawing->{pins} },  @$new_pins;
  my $part = { text => LWdrawing::text($drawing), pins => [ (map { @{ $_->{pins} } } @drawn[ $target, @merged ]), @pins ] };
  $net->{parts} = [ @drawn[ grep { !$hit{$_} } 0 .. $#drawn ], $part ];
  $self->{drawn}++;
  return;
}

# Rasterzellen, an denen eine Zeichnung getroffen werden kann (nur Punkte, die genau auf ihr liegen)
sub grid_cells {
  my ($drawing) = @_;
  my @cells;
  for my $wire (@{ $drawing->{wires} }) {
    my @line = LWroute::cells_between(map { LWroute::cell(@$_) } LWdrawing::ends($wire));
    push @cells, grep { LWdrawing::lies_on([ map { $_ * GRID } @$_ ], $wire) } @line;
  }
  my @ends = map { LWdrawing::wire_end($drawing, $_) } @{ $drawing->{pins} };
  push @cells, map { [ LWroute::cell(@$_) ] } grep { !($_->[0] % GRID || $_->[1] % GRID) } @ends;
  return @cells;
}

1;

package LWbuses;
# Neue Busse fuer lw-build: senkrechte Buslinien mit Breakouts, wahlweise unten waagrecht verbunden (U- oder Kamm-Bus).
# Bus = { lines => [Linien], y => Hoehe der waagrechten Verbindung oder undef }
# Linie = { name, x, joined, breakouts => [{ device, top, bottom, pins }] }, pins von oben nach unten
use strict;
use warnings;
use LWcct;
use LWdrawing;
use List::Util qw(max min);

use constant {
  PIN_SPACING => 0x8C,
  STUB        => 0x46,     # so weit reicht der Bus-Pin ueber das erste und das letzte Signal hinaus
  LINE_END    => 0x118,    # freies Ende der Buslinie ueber und unter den Breakouts
  TOP_END     => 0x1000,   # Kennungen des oberen und unteren freien Endes
  BOTTOM_END  => 0x2000,
};

sub new {
  my ($class, $edit) = @_;
  return bless { edit => $edit, line => {}, buses => [] }, $class;
}

sub line {
  my ($self, $name) = @_;
  return $self->{line}{$name} // die "Bus '$name' unbekannt (erst: bus $name X)\n";
}

sub add_line {
  my ($self, $name, $x) = @_;
  die "Bus $name gibt es schon\n" if $self->{line}{$name};
  my $line = $self->{line}{$name} = { name => $name, x => $x, breakouts => [] };
  push @{ $self->{buses} }, { lines => [$line] };
  return;
}

# mehrere Linien bei y waagrecht zu einem Bus verbinden
sub join_lines {
  my ($self, $y, @names) = @_;
  my @lines = map { $self->line($_) } @names;
  for my $line (@lines) {
    die "Bus $line->{name} ist schon verbunden\n" if $line->{joined}++;
  }
  my @others = grep { defined $_->{y} || !$_->{lines}[0]{joined} } @{ $self->{buses} };
  $self->{buses} = [ @others, { lines => \@lines, y => $y } ];
  return;
}

# Breakout an eine Linie setzen und seine Pins mit den gleichnamigen Netzen verbinden
sub add_breakout {
  my ($self, $name, $type, $signals, $y, $mirrored) = @_;
  my $edit   = $self->{edit};
  my $line   = $self->line($name);
  my $device = $edit->place($type,
    x     => $line->{x} - ($mirrored ? LWcct::mirror_w($type) : 0),
    y     => $y,
    flags => $mirrored ? 'A' : '');
  my @pins = map { "$device->{id}." . (@$signals + 1 - $_) } 0 .. $#$signals;    # Pin 1 = Bus, Pin 2 = unterstes Signal
  for my $index (0 .. $#pins) {
    $edit->{signal_of}{ $pins[$index] } = $signals->[$index];
    $edit->connect_pins($signals->[$index], $pins[$index]);
  }
  my $top = $y + STUB;
  push @{ $line->{breakouts} },
    { device => $device, top => $top, bottom => $top + $#$signals * PIN_SPACING + STUB, pins => \@pins };
  return;
}

# Linien ohne Breakout, ueberlappende Breakouts und eine zu hohe Verbindung sind Fehler im Bauplan
sub check {
  my ($self) = @_;
  for my $bus (@{ $self->{buses} }) {
    for my $line (@{ $bus->{lines} }) {
      my @breakouts = sorted_breakouts($line) or die "Bus $line->{name} hat keine Breakouts\n";
      for my $side ('', 'A') {
        my @same_side = grep { $_->{device}{flags} eq $side } @breakouts;
        die "Bus $line->{name}: Breakouts ueberlappen (y-Abstand zu klein)\n"
          if grep { $same_side[$_]{top} < $same_side[ $_ - 1 ]{bottom} } 1 .. $#same_side;
      }
      die "Bus $line->{name}: Breakouts reichen unter die Verbindung bei y=$bus->{y}\n"
        if defined $bus->{y} && $bus->{y} < max(map { $_->{bottom} } @breakouts) + STUB;
    }
  }
  return;
}

sub sorted_breakouts {
  my ($line) = @_;
  return sort { $a->{top} <=> $b->{top} } @{ $line->{breakouts} };
}

# ganze Linie [x1, y1, x2, y2]
sub vertical {
  my ($bus, $line) = @_;
  my @breakouts = @{ $line->{breakouts} };
  my $bottom    = $bus->{y} // LINE_END + max(map { $_->{bottom} } @breakouts);
  return [ $line->{x}, min(map { $_->{top} } @breakouts) - LINE_END, $line->{x}, $bottom ];
}

# waagrechte Verbindung als Stuecke zwischen benachbarten Linien
sub horizontals {
  my ($bus) = @_;
  return unless defined $bus->{y};
  my @x = sort { $a <=> $b } map { $_->{x} } @{ $bus->{lines} };
  return map { [ $x[ $_ - 1 ], $bus->{y}, $x[$_], $bus->{y} ] } 1 .. $#x;
}

# alle Buslinien als Hindernisse fuer neue Leitungen
sub obstacles {
  my ($self) = @_;
  my @segments;
  for my $bus (@{ $self->{buses} }) {
    push @segments, (map { vertical($bus, $_) } @{ $bus->{lines} }), horizontals($bus);
  }
  return @segments;
}

# ---------------------------------------------------------------- Schreiben
# Bus-Eintraege (C ..); $used = belegte Netz- und Busnummern
sub text {
  my ($self, $used) = @_;
  my @buses = sort { $a->{lines}[0]{name} cmp $b->{lines}[0]{name} } @{ $self->{buses} };
  return join '', map { $self->bus_text($_, LWcct::hxs(LWcct::free_number($used))) } @buses;
}

sub bus_text {
  my ($self, $bus, $number) = @_;
  my $edit      = $self->{edit};
  my @lines     = @{ $bus->{lines} };
  my @breakouts = map { sorted_breakouts($_) } @lines;
  my %seen;
  my @nets = grep { defined && !$seen{$_}++ } map { $edit->{net_of}{$_} } map { @{ $_->{pins} } } @breakouts;
  my @ends = map { LWdrawing::ends(vertical($bus, $_)) } @lines;
  my @x    = map { $_->[0] } @ends;
  my @y    = map { $_->[1] } @ends;
  my $drawing = LWcct::entry('?', '(G3)', LWcct::entry("\x89", '3'),
    LWcct::entry('z', LWcct::hxs($edit->object_id)),
    LWcct::entry('Z', LWcct::hex_list(min(@x) - 0xCF, min(@y) - 0x77, max(@x) + 0x77, max(@y) + 0x77)),
    LWdrawing::wires_text((map { line_pieces($bus, $_) } @lines), horizontals($bus)),
    map { $edit->attachment("$_->{device}{id}.1") } @breakouts);
  printf "  Bus %s (Nr. %s): %d Breakouts, Signale %s\n",
    join('+', map { $_->{name} } @lines), $number, scalar @breakouts, join(' ', map { $_->{name} } @nets);
  return LWcct::entry('C', LWcct::entry('@', $number, $drawing),
    LWcct::entry('D', ' ', join ' ', map { $_->{number} } @nets));
}

# Stuecke einer Linie: oberes Ende, unteres Ende, Luecken zwischen den Bus-Pins der Breakouts
sub line_pieces {
  my ($bus, $line) = @_;
  my ($x, $top, undef, $bottom) = @{ vertical($bus, $line) };
  my @covered;    # von Bus-Pins (beider Seiten) belegte Abschnitte [oben, unten]
  for my $breakout (sorted_breakouts($line)) {
    if (@covered && $breakout->{top} <= $covered[-1][1]) {
      $covered[-1][1] = max($covered[-1][1], $breakout->{bottom});
    }
    else { push @covered, [ @$breakout{qw(top bottom)} ] }
  }
  return (
    [ $x, $top, $x, $covered[0][0], TOP_END ],
    [ $x, $covered[-1][1], $x, $bottom, defined $bus->{y} ? 0 : BOTTOM_END ],
    map { [ $x, $covered[ $_ - 1 ][1], $x, $covered[$_][0] ] } 1 .. $#covered,
  );
}

1;

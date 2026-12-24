#!/usr/bin/perl
# lw-busbau: oberste Ebene einer Schaltung mit einem Bus neu zeichnen (gleiche Netzliste)
#
#   perl lw-busbau.pl EIN.cct AUS.cct [--columns N] [--order NAME,NAME,...] [--plan DATEI] [--plan-only 1]
#                     [--output-line 1] [--port-spacing N]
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
# --plan DATEI: Bauplan fuer lw-build hierhin schreiben (Standard AUS.cct.plan.txt); --plan-only 1: nur den Plan.
# --output-line 1: Port Out/Proben an eigener Buslinie ganz rechts, Ports auf beiden Seiten.
# --port-spacing N: Abstand der Ports untereinander (Standard 490).
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use List::Util qw(max min sum0);
use LWcct;

use constant {
  SIGNAL_SPACING => 140,    # Abstand der Signale an einem Breakout und der Reihen ueber/unter einem Baustein
  BUS_GAP        => 840,    # Buslinie bis Baustein: 350 Breakout + 490 Leitung
  PART_GAP       => 490,    # Abstand zweier Bausteine einer Spalte
  PART_MARGIN    => 210,    # Koerper ueber den obersten Pin hinaus
  ROW_MARGIN     => 280,    # Baustein bis zur ersten Reihe der Pins oben/unten
  SUPPLY_SPACE   => 700,    # Platz fuer eigene +5V- bzw. Ground-Symbole
  OUTPUT_GAP     => 1750,   # letzte Spalte bis zur eigenen Ausgangslinie
  LARGEST        => 32_000, # LogicWorks speichert Koordinaten mit 16 Bit
};
my %SHORT_NAME = ('Binary Probe' => 'P', 'AND-2' => 'AND', 'OR-2' => 'OR', 'NOT' => 'NOT', 'Ground' => 'GND', '+5V' => 'VCC');
my %SIDE       = (2 => 'left', R => 'right', 1 => 'bottom', 0 => 'top');

my $usage  = 'perl lw-busbau.pl EIN.cct AUS.cct [--columns N] [--order A,B,..] [--plan DATEI] [--plan-only 1]'
  . ' [--output-line 1] [--port-spacing N]';
my %option = LWcct::options($usage, 2, 'columns=i', 'order=s', 'plan=s', 'plan-only=i', 'output-line=i', 'port-spacing=i');
my ($in, $out) = @ARGV;
my $plan_file    = $option{plan} // "$out.plan.txt";
my $port_spacing = $option{'port-spacing'} // 490;
my $column_count = $option{columns} // 1;
die "--columns: Zahl ab 1\n" if $column_count < 1;
LWcct::refuse_overwrite($out, $in);
LWcct::refuse_overwrite($plan_file, $in, $out);

my $m       = LWcct::load($in);
my @devices = sort { hex $a->{id} <=> hex $b->{id} } LWcct::devices($m->{top});
my %net_of  = net_names();       # "Bauteil.Pin" -> Netzname im Plan
my %name_of = device_names();    # Bauteil -> Name im Plan
my %supply  = supply_nets();     # Netz an +5V/Ground -> Typname der Quelle

my (@parts, @inputs, @outputs);
for my $device (@devices) {
  my $name = $device->{tname};
  next if $name =~ /^(?:Breakout|\+5V|Ground)$/;
  push @{ $name =~ /^Port (?:In|Bidir)$/ ? \@inputs : $name =~ /^(?:Port Out|Binary Probe)$/ ? \@outputs : \@parts }, $device;
}
my %size    = map { $_->{id} => measure($_) } @parts;
my @columns = fill_columns();
my @line_x  = bus_lines();
my ($drawing, $bottom) = draw();

my $plan = '# erzeugt von lw-busbau.pl aus ' . ($in =~ s{.*[/\\]}{}r) . "\n"
  . join('', map { "#= #$_ $name_of{$_}\n" } sort { hex $a <=> hex $b } keys %name_of)
  . "delete alle\n$drawing" . "wire alle\nwire anbinden alle\n";
LWcct::write_file($plan_file, $plan);
printf "Plan: %s (%d Bausteine in %d Spalten, %d Ports/Proben, Hoehe %d)\n",
  $plan_file, scalar @parts, scalar @columns, @inputs + @outputs, $bottom;
LWcct::run_tool('lw-build.pl', $in, $plan_file, $out) unless $option{'plan-only'};

sub on_grid {
  my ($value) = @_;
  my $half = LWcct::GRID / 2;
  return LWcct::GRID * int(($value + ($value < 0 ? -$half : $half)) / LWcct::GRID);
}

# ---------------------------------------------------------------- Namen
sub net_names {
  my @nets = @{ $m->{top}{nets} };
  my %used = map { $_ => 1 } grep { defined } map { $_->{name} } @nets;
  my %net_of;
  for my $net (@nets) {
    my $name = $net->{name};
    if (!defined $name || $name eq '' || $name eq '-') {
      my ($port) = grep { $_ && $_->{tname} =~ /^Port / } map { $m->{top}{dev}{ $_->{dev} } } @{ $net->{pins} };
      $name = $port ? $port->{name} : undef;
      $name = "N$net->{id}" if !defined $name || $used{$name};
      $used{$name} = 1;
    }
    die "Netzname '$name' mit Leerzeichen\n" if $name =~ /\s/;
    $net_of{"$_->{dev}.$_->{pin}"} = $name for @{ $net->{pins} };
  }
  return %net_of;
}

sub net_at {
  my ($device, $number) = @_;
  return $net_of{"$device->{id}.$number"};
}

sub device_names {
  my %taken = map { $_ => 1 } grep { defined } map { $_->{name} } @devices;
  my %number_of_type;
  $number_of_type{ $_->{type} }++ for @devices;
  my (%name_of, %last_number);
  for my $device (@devices) {
    my $type = LWcct::type_of($m, $device) or die "Typ fehlt (#$device->{id})\n";
    next if $type->{name} eq 'Breakout';
    my $name = own_name($device, \%taken);
    if (!defined $name && !$SHORT_NAME{ $type->{name} } && $number_of_type{ $device->{type} } == 1) {
      my $type_name = $type->{name} =~ s/[^A-Za-z0-9_+-]+/_/gr;
      $name = $type_name unless $taken{$type_name};
    }
    if (!defined $name) {
      my $prefix = ($SHORT_NAME{ $type->{name} } // $type->{name}) =~ s/[^A-Za-z0-9_]//gr;
      $prefix = "U$prefix" if $prefix !~ /^[A-Za-z_]/;
      do { $name = $prefix . ++$last_number{$prefix} } while $taken{$name};
    }
    $taken{$name} = 1;
    $name_of{ $device->{id} } = $name;
  }
  return %name_of;
}

# vorhandener Name; Leerzeichen werden zu _, weil der Bauplan an Leerzeichen trennt
sub own_name {
  my ($device, $taken) = @_;
  my $name = $device->{name};
  return if !defined $name || $name eq '';
  return $name if $name !~ /\s/;
  my $joined = $name =~ s/\s+/_/gr;
  return $taken->{$joined} ? undef : $joined;
}

# +5V und Ground: kein Baustein in den Spalten, ihre Netze nicht auf den Bus. Jeder Pin daran bekommt ein eigenes
# Symbol mit kurzer Leitung (Netz PWR_<Bauteil>_<Pin>), so wie man es von Hand zeichnet.
sub supply_nets {
  my %supply;
  for my $device (grep { $_->{tname} =~ /^(?:\+5V|Ground)$/ } @devices) {
    for my $number (1 .. @{ LWcct::type_of($m, $device)->{pins} }) {
      my $net = net_at($device, $number) // next;
      $supply{$net} = $device->{tname};
    }
  }
  return %supply;
}

# ---------------------------------------------------------------- Masse der Bausteine
# Pins mit Ende (x, y) und Seite, relativ zum Anker des Bauteils
sub pin_ends {
  my ($type, $flags) = @_;
  my $origin = { x => 0, y => 0, flags => $flags // '' };
  my @pins;
  for my $pin (@{ $type->{pins} }) {
    my (undef, $body_y, $x, $y) = LWcct::pin_line($type, $origin, $pin);
    push @pins, { number => @pins + 1, name => $pin->{name}, x => $x, y => $y, body_y => $body_y, side => $SIDE{ $pin->{dir} } };
  }
  return @pins;
}

sub measure {
  my ($device) = @_;
  my @all  = pin_ends(LWcct::type_of($m, $device));
  my @pins = grep { defined net_at($device, $_->{number}) } @all;
  my %count = (top => 0, bottom => 0, '+5V' => 0, Ground => 0);
  $count{ $_->{side} }++ for @pins;
  $count{$_}++ for grep { defined } map { $supply{ net_at($device, $_->{number}) } } @pins;
  my %size = (
    pins   => \@pins,
    left   => min(map { $_->{x} } @all),
    right  => max(map { $_->{x} } @all),
    top    => min(map { ($_->{y}, $_->{body_y}) } @all) - PART_MARGIN,
    bottom => max(map { ($_->{y}, $_->{body_y}) } @all) + PART_MARGIN,
    above  => row_space($count{top}) + ($count{'+5V'} ? SUPPLY_SPACE : 0),
    below  => row_space($count{bottom}) + ($count{Ground} ? SUPPLY_SPACE : 0),
  );
  $size{height} = $size{bottom} - $size{top} + $size{above} + $size{below} + PART_GAP;
  return \%size;
}

sub row_space {
  my ($rows) = @_;
  return $rows ? ROW_MARGIN + $rows * SIGNAL_SPACING : 0;
}

# ---------------------------------------------------------------- Spalten
sub fill_columns {
  my ($ordered, $column_of) = given_order();
  if ($column_of) {
    my @columns = map { [] } 0 .. max(values %$column_of);
    push @{ $columns[ $column_of->{ $_->{id} } // -1 ] }, $_ for @$ordered;
    return @columns;
  }
  my $target  = sum0(map { $_->{height} } values %size) / $column_count;
  my @columns = ([]);
  my $filled  = 0;
  for my $device (@$ordered) {
    my $height = $size{ $device->{id} }{height};
    push @columns, [] if @columns < $column_count && $filled > 0 && $filled + $height / 2 > $target * @columns;
    push @{ $columns[-1] }, $device;
    $filled += $height;
  }
  return @columns;
}

# -> (Bausteine nach --order, Bauteil -> Spalte bei festen Grenzen "/", sonst undef)
sub given_order {
  my $order = $option{order};
  return (\@parts, undef) if !defined $order || $order eq '';
  my (@first, %column_of);
  my @groups = split m{/}, $order;
  for my $column (0 .. $#groups) {
    for my $reference (split /,/, $groups[$column]) {
      my $device = find_part($reference);
      die "--order: $reference doppelt\n" if exists $column_of{ $device->{id} };
      push @first, $device;
      $column_of{ $device->{id} } = $column;
    }
  }
  my @ordered = (@first, grep { !exists $column_of{ $_->{id} } } @parts);
  return (\@ordered, $order =~ m{/} ? \%column_of : undef);
}

sub find_part {
  my ($reference) = @_;
  my ($id) = $reference =~ /^#(\w+)$/;
  for my $device (@parts) {
    my @names = grep { defined } $name_of{ $device->{id} }, $device->{name};
    return $device if defined $id ? $device->{id} eq uc $id : grep { $_ eq $reference } @names;
  }
  die "--order: $reference unbekannt\n";
}

# x-Lage der Buslinien V0, V1, ..
sub bus_lines {
  my @x = (0);
  for my $column (@columns) {
    my $width = max(0, map { $size{ $_->{id} }{right} - $size{ $_->{id} }{left} } @$column);
    push @x, on_grid($x[-1] + 2 * BUS_GAP + $width);
  }
  push @x, on_grid($x[-1] + OUTPUT_GAP) if $option{'output-line'};
  return @x;
}

# ---------------------------------------------------------------- Bauplan
# -> (Zeilen des Bauplans, Hoehe der waagrechten Verbindung)
sub draw {
  my ($text, $lowest) = ('', 0);
  for my $number (0 .. $#columns) {
    my $y = 0;
    for my $device (@{ $columns[$number] }) {
      $text .= draw_part($device, $number, $y);
      $y += $size{ $device->{id} }{height};
    }
    $lowest = max($lowest, $y);
  }
  my ($ports, $ports_end) = draw_ports($lowest);
  $text .= $ports;
  my $bottom = on_grid(max($lowest, $ports_end) + 700);
  die sprintf("Aufbau zu gross fuer LogicWorks (Hoehe %d, Breite %d, Grenze 32767):"
      . " mehr Spalten (--columns) bzw. --order anders aufteilen\n",
    $bottom, $line_x[-1]) if $bottom > LARGEST || $line_x[-1] > LARGEST;

  # Buslinien ohne Breakout (z. B. neben einer Spalte nur mit Quellen) entfallen
  my %used  = map { $_ => 1 } $text =~ /^breakout V(\d+) /mg;
  my @lines = grep { $used{$_} } 0 .. $#line_x;
  $text = join('', map { "bus V$_ $line_x[$_]\n" } @lines) . $text;
  $text .= 'busjoin ' . join(' ', map { "V$_" } @lines) . " $bottom\n" if @lines > 1;
  return ($text, $bottom);
}

sub draw_part {
  my ($device, $column, $top) = @_;
  my $size = $size{ $device->{id} };
  my $x    = on_grid($line_x[$column] + BUS_GAP - $size->{left});
  my $y    = on_grid($top + $size->{above} - $size->{top});
  my ($text, @signals) = draw_supplies($device, $x, $y);
  $text .= gate_line($device, $x, $y);

  my %pins = (left => [], right => [], top => [], bottom => []);
  push @{ $pins{ $_->{side} } }, $_ for @signals;
  my $beside = sub { return map { [ net_at($device, $_->{number}), $y + $_->{y} ] } sort { $a->{y} <=> $b->{y} } @_ };
  my $row    = sub {    # Pins oben/unten: der linkeste Pin bekommt die naechste Reihe
    my ($first_y, $step, @pins) = @_;
    my @sorted = sort { $a->{x} <=> $b->{x} } @pins;
    return map { [ net_at($device, $sorted[$_]{number}), $first_y + $step * $_ ] } 0 .. $#sorted;
  };
  my $next = $column + 1;
  return $text
    . breakouts("V$column", 0, $beside->(@{ $pins{left} }))
    . breakouts("V$next", 1, $beside->(@{ $pins{right} }))
    . breakouts("V$column", 0, $row->($y + $size->{bottom} + ROW_MARGIN, SIGNAL_SPACING, @{ $pins{bottom} }))
    . breakouts("V$column", 0, reverse $row->($y + $size->{top} - ROW_MARGIN, -SIGNAL_SPACING, @{ $pins{top} }));
}

# Pins an +5V/Ground: eigenes Symbol ueber (+5V) bzw. unter (Ground) dem Baustein, neben der Pin-Spalte versetzt. Im
# Kanal zwischen Bus und Baustein wuerde sein Pin-Stummel die Leitungen der Nachbarpins sperren.
# -> (Planzeilen, uebrige Pins)
sub draw_supplies {
  my ($device, $x, $y) = @_;
  my $size = $size{ $device->{id} };
  my ($text, %placed, @signals) = ('');
  for my $pin (@{ $size->{pins} }) {
    my $supply = $supply{ net_at($device, $pin->{number}) };
    if (!$supply) {
      push @signals, $pin;
      next;
    }
    my $offset = 140 * (1 + ($placed{"$supply $pin->{side}"}++ // 0));
    my $sx     = $x + $pin->{x} + ($pin->{side} eq 'right' ? $offset : -$offset);
    my $sy     = $supply eq 'Ground' ? $y + $size->{bottom} + $size->{below} - 560 : $y + $size->{top} - $size->{above};
    my $suffix = "$name_of{ $device->{id} }_" . ($pin->{name} =~ s/[^A-Za-z0-9_]//gr);
    $net_of{"$device->{id}.$pin->{number}"} = "PWR_$suffix";
    $text .= "gate $SHORT_NAME{$supply}_$suffix $supply $supply=PWR_$suffix \@$sx,$sy\n";
  }
  return ($text, @signals);
}

sub gate_line {
  my ($device, $x, $y, $mirrored) = @_;
  my $type = LWcct::type_of($m, $device);
  my %pins_named;
  $pins_named{ $_->{name} }++ for @{ $type->{pins} };
  my @connections;
  for my $number (1 .. @{ $type->{pins} }) {
    my $net  = net_at($device, $number) // next;
    my $name = $type->{pins}[ $number - 1 ]{name};
    my $by_number = $pins_named{$name} > 1 || $type->{name} =~ /^Port /;
    push @connections, ($by_number ? $number : $name) . "=$net";
  }
  my $same_name = grep { $_->{name} eq $type->{name} } LWcct::types($m);    # gleichnamige Typen: Schluessel mitgeben
  my $key       = $same_name > 1 ? " {$type->{key}}" : '';
  return "gate $name_of{ $device->{id} } $type->{name}$key @connections \@$x,$y" . ($mirrored ? ',s' : '') . "\n";
}

# Signale [Netz, y] zu Breakouts zusammenfassen: aufeinanderfolgende Pins im Abstand 140 ohne doppelte Signale
sub breakouts {
  my ($bus, $to_left, @signals) = @_;
  my @groups;
  for my $signal (@signals) {
    my ($net, $y) = @$signal;
    my $last = $groups[-1];
    if ($last && $y == $last->[-1][1] + SIGNAL_SPACING && !grep { $_->[0] eq $net } @$last) {
      push @$last, $signal;
      next;
    }
    push @groups, [$signal];
  }
  return join '', map { breakout_line($bus, $to_left, $_->[0][1], map { $_->[0] } @$_) } @groups;
}

sub breakout_line {
  my ($bus, $to_left, $y, @nets) = @_;
  return "breakout $bus " . join(',', @nets) . " \@$y" . ($to_left ? ' links' : '') . "\n";
}

# Aussen: Ports links, Port Out und Proben rechts -> (Planzeilen, groesste Hoehe)
sub draw_ports {
  my ($parts_end) = @_;
  my $text = '';
  my ($left_y, $right_y) = (0, 0);
  for my $device (@inputs) {
    $text .= draw_port($device, 0, $left_y, 1);
    $left_y += $port_spacing;
  }
  if ($option{'output-line'}) {    # erste Haelfte links an der Ausgangslinie, zweite Haelfte rechts davon
    my $half = int((@outputs + 1) / 2);
    for my $i (0 .. $#outputs) {
      my $to_left = $i < $half;
      $text .= draw_port($outputs[$i], $#line_x, $port_spacing * ($to_left ? $i : $i - $half), $to_left);
    }
    return ($text, max($left_y, $half * $port_spacing));
  }
  for my $device (@outputs) {
    if ($right_y > $parts_end && $left_y < $right_y && $device->{tname} eq 'Binary Probe') {
      $text .= draw_port($device, 0, $left_y, 1);
      $left_y += $port_spacing;
      next;
    }
    $text .= draw_port($device, $#line_x, $right_y, 0);
    $right_y += $port_spacing;
  }
  return ($text, max($left_y, $right_y));
}

# Port neben Buslinie $line; sein Pin muss zum Bus zeigen, sonst wird er gespiegelt
sub draw_port {
  my ($device, $line, $y, $to_left) = @_;
  my $net      = net_at($device, 1) // return '';
  my $type     = LWcct::type_of($m, $device);
  my ($pin)    = pin_ends($type);
  my $mirrored = $pin->{side} eq ($to_left ? 'left' : 'right');
  ($pin) = pin_ends($type, 'A') if $mirrored;
  my $x = $line_x[$line] + ($to_left ? -BUS_GAP : BUS_GAP);
  return gate_line($device, on_grid($x - $pin->{x}), on_grid($y - $pin->{y}), $mirrored)
    . breakout_line("V$line", $to_left, $y, $net);
}

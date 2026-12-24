#!/usr/bin/perl
# lw-pfad: kritischer Pfad (laengste Laufzeit) einer Schaltung, Unterschaltungen werden mitgerechnet.
#   perl lw-pfad.pl <datei.cct> [--to NETZ,NETZ..] [--all] [--stages | --ge] [--shortest] [--time NETZ,..] [--names]
#   --to NETZ,..    nur diese Ziele (Netz- oder Zielname)
#   --all           alle Ziele statt der 25 langsamsten
#   --stages        ohne Annahmen ueber ns: jedes LogicWorks-Bauteil (Gatter, Mux, Treiber, PROM) zaehlt 1 Stufe
#   --ge            Stufen in den Zellen der Kurs-Tabelle GateEquivalents (AND2-4, OR2-4, NOR2-4, NAND2-8, XOR2/XNOR2,
#                   Inv, Mult2:1/4:1/8:1, Tri-State-Buffer): breitere Gatter = Baum dieser Zellen (AND-5 = 2 Stufen,
#                   XOR-8 = 3 Stufen), Inversionskreis am Eingang = Inv = +1 Stufe. Der PROM steht nicht in der Tabelle
#                   und zaehlt 1 Stufe.
#                   Bei --stages und --ge zaehlen Takt->Q und Setup 0 (nur Bauteile zwischen den Registern).
#   --shortest      kuerzester Pfad von einem FF-Ausgang zu einem FF-D-Eingang (fuer die Hold-Pruefung), Zeit ab der
#                   Aenderung von Q; mit der Zahl der Stufen, damit man mit Mindestzeiten weiterrechnen kann
#   --time NETZ,..  Ankunftszeit einzelner Netze (Name oder N<id>, auch in Unterschaltungen: jeder Name, der so endet)
#   --names         gleichnamige, aber getrennte Netze einer Ebene zusammenfassen (LogicWorks verbindet sie nicht)
# Quellen: Port In / Schalter / Tastaturen der obersten Ebene (Zeit 0) und Flipflop-Ausgaenge (Takt->Q).
# Ziele:   Port Out / Anzeigen der obersten Ebene und Flipflop-D-Eingaenge (+ Setup). Port Bidir oben = beides.
# Laufzeiten (74S-Typwerte, ns): siehe Konstanten.
# Ausgabe: je Ziel die Ankunftszeit, dazu der laengste Pfad Schritt fuer Schritt.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use LWcct;
use LWlogic;
use LWunion;

use constant {
  GATE           => 5,       # UND/ODER/NAND/NOR, NOT, Buffer; auch der Inversionskreis an einem Eingang
  XOR_LEVEL      => 10.5,    # XOR/XNOR mit n Eingaengen = Baum aus XOR-2
  CLOCK_TO_Q     => 9,
  SETUP          => 3,
  DRIVER_DATA    => 6,       # Tri-State-Treiber wie 74S244
  DRIVER_ENABLE  => 10,
  PROM_ACCESS    => 35,
  TOLERANCE      => 1e-9,
  MOST_STEPS     => 2_000_000,
  SHOWN_TARGETS  => 25,
};

# Bauteiltyp -> Funktion, die seine Wege eintraegt; der erste Treffer zaehlt
my @MODELS = (
  [ qr/^Buffer-\d+ T\.S\.$/                               => \&add_driver ],
  [ qr/^TSBUF4$/                                          => \&add_library_driver ],
  [ qr/^(?:Binary Switch|Hex Keyboard)/                   => \&add_input ],
  [ qr/^(?:Hex Display|Binary Probe)/                     => \&add_display ],
  [ qr/^(?:D Flip Flop|Reg-\d)/                           => \&add_register ],
  [ qr/^Mux-\d/                                           => \&add_multiplexer ],
  [ qr/^(?:(?:N?AND|N?OR|XN?OR)-?\d(?: \(\d-Inv\))?|NOT|Buffer-1)$/ => \&add_gate ],
  [ qr/^(?:Breakout|Ground|GND|\+5V)$/                    => sub { } ],
);

my $usage  = 'perl lw-pfad.pl <datei.cct> [--to NETZ,..] [--all] [--stages | --ge] [--shortest] [--time NETZ,..] [--names]';
my %option = LWcct::options($usage, 1, 'to=s', 'all', 'stages', 'ge', 'shortest', 'time=s', 'names');
my $m      = LWcct::load($ARGV[0]);
my $nets   = LWunion->new;
my (@arcs, %source, %target, %net_name);    # source, target: Netz -> { time, label }
add_circuit($m->{top}, 'top', undef);
my $unit = count_stages() ? 'Stufen' : 'ns';

my %arcs_from;
push @{ $arcs_from{ $nets->find($_->{from}) } }, $_ for @arcs;
my %name_of = net_names();

if    ($option{shortest})     { report_shortest() }
elsif (defined $option{time}) { report_times(split /,/, $option{time}) }
else                          { report_longest() }

# ---------------------------------------------------------------- Schaltung -> Wege
# $outer: Portname -> aeusseres Netz, undef in der obersten Ebene
sub add_circuit {
  my ($circuit, $path, $outer) = @_;
  my %first;
  for my $net (@{ $circuit->{nets} }) {
    my $id = "$path:$net->{id}";
    $nets->find($id);
    $net_name{$id} = ($path eq 'top' ? '' : "$path/") . LWcct::net_name($net);
    $nets->join_sets($id, $first{ $net->{name} } //= $id) if $option{names} && defined $net->{name};
  }
  add_device($circuit, $_, $path, $outer) for LWcct::devices($circuit);
  return;
}

sub add_device {
  my ($circuit, $device, $path, $outer) = @_;
  my $type = LWcct::type_of($m, $device) or return;
  my %net;    # Pinname -> Netz, nur angeschlossene Pins
  for my $number (1 .. @{ $type->{pins} }) {
    my $net = $circuit->{pin2net}{"$device->{id}.$number"} or next;
    $net{ $type->{pins}[ $number - 1 ]{name} } = "$path:$net->{id}";
  }
  return add_port($circuit, $device, \%net, $outer) if $type->{name} =~ /^Port (?:In|Out|Bidir)$/;

  my $place = "$path/" . LWcct::dev_name($device);
  if (my $inner = LWcct::circuit_for_instance($m, $device)) {
    return add_circuit($inner, "$place\[$type->{name}]", \%net);
  }
  my ($model) = map { $_->[1] } grep { $type->{name} =~ $_->[0] } @MODELS;
  $model //= \&add_prom if LWlogic::is_prom($type);
  if (!$model) {
    warn "  Hinweis: Bauteil $type->{name} ($path) ohne Laufzeitmodell - ignoriert\n";
    return;
  }
  $model->({ device => $device, type => $type, place => $place, net => \%net });
  return;
}

# Port: innen Verbindung zum aeusseren Netz, oben Quelle bzw. Ziel. Ohne Namen gilt der Name seines Netzes.
sub add_port {
  my ($circuit, $device, $net, $outer) = @_;
  my $inside = $net->{PIN1} // $net->{PORT} // return;    # PORT: Ports aus 74xx-Bibliotheken
  my $name   = $device->{name} // '';
  if ($outer) {
    $name = $circuit->{pin2net}{"$device->{id}.1"}{name} // '' if $name eq '';
    $nets->join_sets($inside, $outer->{$name}) if $outer->{$name};
    return;
  }
  $source{$inside} = { time => 0, label => "Eingang $name" } if $device->{tname} ne 'Port Out';
  $target{$inside} = { time => 0, label => "Ausgang $name" } if $device->{tname} ne 'Port In';
  return;
}

# Weg von Pin $from zu Pin $to eintragen, wenn beide angeschlossen sind
sub add_arc {
  my ($part, $from, $to, $delay, %extra) = @_;
  my ($in, $out) = @{ $part->{net} }{ $from, $to };
  return unless $in && $out;
  my $name = $part->{type}{name};
  push @arcs, { type => $name, label => "$part->{place}($name)", from => $in, to => $out, delay => $delay, %extra };
  return;
}

# angeschlossene Pins, deren Name auf das Muster passt
sub pins_like {
  my ($part, $pattern) = @_;
  return grep { $_ =~ $pattern } sort keys %{ $part->{net} };
}

sub add_gate {
  my ($part) = @_;
  my ($output) = grep { $_->{out} } @{ $part->{type}{pins} };
  my ($kind, $inputs) = LWlogic::gate_kind($part->{type}{name});
  my $delay = $kind && $kind =~ /^XN?OR$/ ? XOR_LEVEL * LWlogic::tree_depth($inputs, 2) : GATE;
  for my $pin (grep { !$_->{out} } @{ $part->{type}{pins} }) {
    add_arc($part, $pin->{name}, $output->{name}, $delay + ($pin->{inv} ? GATE : 0), inverted => $pin->{inv});
  }
  return;
}

sub add_driver {
  my ($part) = @_;
  my ($enable) = pins_like($part, qr/^(?:OE|EN)/);
  for my $output (pins_like($part, qr/^Q\d+$/)) {
    add_arc($part, $output =~ s/^Q/D/r, $output, DRIVER_DATA);
    add_arc($part, $enable, $output, DRIVER_ENABLE) if defined $enable;
  }
  return;
}

# TSBUF4 aus den 74xx-Bibliotheken: PIN1-4 -> PIN5-8, PIN9 = Freigabe
sub add_library_driver {
  my ($part) = @_;
  for my $number (1 .. 4) {
    my $output = 'PIN' . ($number + 4);
    add_arc($part, "PIN$number", $output, DRIVER_DATA);
    add_arc($part, 'PIN9', $output, DRIVER_ENABLE);
  }
  return;
}

# ein Teil (D0.. -> Q) oder mehrere (Mux-2x4: 1D0.. -> 1Q); Auswahl und Freigabe wirken auf alle Ausgaenge
sub add_multiplexer {
  my ($part) = @_;
  my ($inputs) = $part->{type}{name} =~ /^Mux-(\d+)/;
  my ($data, $select) = $inputs == 8 ? (12, 18) : (7.5, 15);
  for my $output (pins_like($part, qr/^\d*Q$/)) {
    my ($section) = $output =~ /^(\d*)/;
    add_arc($part, $_, $output, $data)   for pins_like($part, qr/^${section}D\d+$/);
    add_arc($part, $_, $output, $select) for pins_like($part, qr/^(?:S|EN)/);
  }
  return;
}

sub add_prom {
  my ($part) = @_;
  for my $output (map { $_->{name} } grep { $_->{out} } @{ $part->{type}{pins} }) {
    add_arc($part, $_, $output, PROM_ACCESS, label => "$part->{place}(PROM)") for pins_like($part, qr/^In\d+$/);
  }
  return;
}

sub add_register {
  my ($part) = @_;
  $source{ $part->{net}{$_} } = { time => CLOCK_TO_Q, label => "FF $part->{place}.$_" } for pins_like($part, qr{^Q\d*/?$});
  $target{ $part->{net}{$_} } = { time => SETUP,      label => "FF $part->{place}.$_" } for pins_like($part, qr/^D\d*$/);
  return;
}

sub add_input {
  my ($part) = @_;
  my $label = 'Eingang ' . ($part->{device}{name} // $part->{type}{name});
  $source{$_} = { time => 0, label => $label } for values %{ $part->{net} };
  return;
}

sub add_display {
  my ($part) = @_;
  my $label = 'Anzeige ' . ($part->{device}{name} // $part->{type}{name});
  $target{$_} = { time => 0, label => $label } for values %{ $part->{net} };
  return;
}

# --stages, --ge: Stufen statt Zeiten -> gewaehlt?
sub count_stages {
  return unless $option{stages} || $option{ge};
  $_->{time}  = 0 for values %source, values %target;
  $_->{delay} = $option{ge} ? LWlogic::gate_stages($_->{type}, $_->{inverted}) : 1 for @arcs;
  return 1;
}

# Name je verbundenem Netz: moeglichst ein vergebener und der kuerzeste
sub net_names {
  my %name_of;
  for my $id (sort keys %net_name) {
    my $name = $net_name{$id};
    my $best = \$name_of{ $nets->find($id) };
    $$best = $name if !defined $$best || $name !~ /^N[0-9A-F]+$/ && length $name < length $$best;
  }
  return %name_of;
}

# ---------------------------------------------------------------- Wegsuche
# Zeiten von den Quellen %$start (Netz -> Zeit und Beschriftung) aus fortpflanzen; $sign 1 = laengste, -1 = kuerzeste.
# -> Netz -> { time, label, delay, from => Netz davor }. Rueckkopplung gibt es nur ueber Flipflops, die trennen.
sub arrival_times {
  my ($sign, $start) = @_;
  my (%at, @queue);
  for my $id (sort keys %$start) {
    my $net = $nets->find($id);
    $at{$net} = { %{ $start->{$id} } } if !$at{$net} || $sign * ($start->{$id}{time} - $at{$net}{time}) > 0;
    push @queue, $net;
  }
  my $steps = 0;
  while (defined(my $net = shift @queue)) {
    die "Schleife ohne Flipflop?\n" if ++$steps > MOST_STEPS;
    for my $arc (@{ $arcs_from{$net} // [] }) {
      next if turns_back($at{$net}, $arc);
      my $to   = $nets->find($arc->{to});
      my $time = $at{$net}{time} + $arc->{delay};
      next if $at{$to} && $sign * ($time - $at{$to}{time}) <= TOLERANCE;
      $at{$to} = { time => $time, label => $arc->{label}, delay => $arc->{delay}, from => $net };
      push @queue, $to;
    }
  }
  return \%at;
}

# Transceiver (74_245): nicht durch beide Richtungen desselben Bausteins hintereinander laufen (sonst Schleife Bus <-> innen)
sub turns_back {
  my ($arrival, $arc) = @_;
  my ($transceiver) = $arc->{label} =~ m{^(.*\[74_245\]/)} or return 0;
  return defined $arrival->{from} && index($arrival->{label}, $transceiver) == 0;
}

# Netze des Wegs, der in $net endet, vom Anfang an
sub path_to {
  my ($at, $net) = @_;
  my @path;
  while (defined $net) {
    unshift @path, $net;
    $net = $at->{$net}{from};
  }
  return @path;
}

# Ziele { time, label, net }, die beste Zeit zuerst
sub reached_targets {
  my ($sign, $at) = @_;
  my @reached;
  for my $id (keys %target) {
    my $net = $nets->find($id);
    push @reached, { time => $at->{$net}{time} + $target{$id}{time}, label => $target{$id}{label}, net => $net } if $at->{$net};
  }
  return sort { $sign * ($b->{time} <=> $a->{time}) || $a->{label} cmp $b->{label} || $a->{net} cmp $b->{net} } @reached;
}

# ---------------------------------------------------------------- Ausgabe
sub report_longest {
  my $at      = arrival_times(1, \%source);
  my @targets = reached_targets(1, $at);
  if (defined $option{to}) {
    my @wanted = split /,/, $option{to};
    @targets = grep { is_wanted($_, @wanted) } @targets;
  }
  printf "%-8s %s\n", $unit eq 'ns' ? 'Zeit/ns' : $unit, 'Ziel';
  my %seen;
  for my $target (@targets) {
    next if $seen{ $target->{label} }++ && !$option{all};
    printf "%7.1f  %s  (Netz %s)\n", $target->{time}, $target->{label}, $name_of{ $target->{net} };
    last if !$option{all} && keys %seen >= SHOWN_TARGETS;
  }
  return unless @targets;
  print "\nLaengster Pfad ($targets[0]{time} $unit) bis $targets[0]{label}:\n";
  print_path($at, $targets[0]{net});
  return;
}

sub is_wanted {
  my ($target, @wanted) = @_;
  return grep { $name_of{ $target->{net} } =~ m{(?:^|/)\Q$_\E$} || $target->{label} =~ /\Q$_\E/ } @wanted;
}

sub report_shortest {
  my %flip_flops = map { $_ => { time => 0, label => $source{$_}{label} } } grep { $source{$_}{label} =~ /^FF / } keys %source;
  delete @target{ grep { $target{$_}{label} !~ /^FF / } keys %target };
  $_->{time} = 0 for values %target;
  my $at      = arrival_times(-1, \%flip_flops);
  my @targets = reached_targets(-1, $at);
  printf "%-10s %-6s %s\n", $unit eq 'ns' ? 'Zeit/ns' : $unit, 'Stufen',
    'Ziel (kuerzester Weg ab einem FF-Ausgang, ohne Takt->Q)';
  my %seen;
  for my $target (grep { !$seen{ $_->{label} }++ } @targets) {
    my @path = path_to($at, $target->{net});
    printf "%7.1f    %3d     %s\n", $target->{time}, $#path, $target->{label};
  }
  return unless @targets;
  print "\nKuerzester Pfad bis $targets[0]{label}:\n";
  print_path($at, $targets[0]{net});
  return;
}

sub report_times {
  my @wanted = @_;
  my $at = arrival_times(1, \%source);
  for my $wanted (@wanted) {
    my %seen;
    for my $id (grep { $net_name{$_} =~ m{(?:^|/)\Q$wanted\E$} } sort keys %net_name) {
      my $net = $nets->find($id);
      next if $seen{$net}++;
      printf "%-10s %s\n", $at->{$net} ? $at->{$net}{time} : '-', $net_name{$id};
    }
  }
  return;
}

sub print_path {
  my ($at, $end) = @_;
  for my $net (path_to($at, $end)) {
    my $arrival = $at->{$net};
    printf "  %7.1f  %-40s %s\n", $arrival->{time}, $name_of{$net},
      defined $arrival->{from} ? "<- $arrival->{label} (+$arrival->{delay})" : "Start: $arrival->{label}";
  }
  return;
}

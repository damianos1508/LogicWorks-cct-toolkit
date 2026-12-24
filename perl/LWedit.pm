package LWedit;
# Oberste Schaltung einer .cct zum Aendern: Bauteile setzen und loeschen, Pins verbinden und loesen, wieder schreiben.
# Pin = "Bauteilnummer.Pinnummer", z. B. "1A.3" (Bauteil hexadezimal, Pin dezimal).
# Bauteil = wie LWcct; aus der Datei mit { text }, neu mit { new, object } (object = Objekt-ID).
# Netz    = { name, parts => [Teilstuecke], changed }, aus der Datei mit { number, head, tail }.
# Teilstueck = { text => "(?..)", pins => [Pins], stub => 1, wenn es nur ein Anschlussstummel mit Netznamen ist }.
use strict;
use warnings;
use LWcct;
use LWdrawing;
use LWlib;
use List::Util qw(max min);

use constant {
  LABEL_ID      => '3',          # Attribut 3 = Beschriftung eines Pins
  LABEL_FLAGS   => '1103108',
  LABEL_SPACE   => 0x200,        # Platz fuer den Netznamen am Stummel
  SPACE_ABOVE   => 0xB3,
  SPACE_BELOW   => 0x5B,
  CLOCK_TIMES   => '10,10',      # Hoch- und Tiefzeit
};
# von LogicWorks an jedes Bauteil geschriebenes Attribut 4F (Zeitstempel)
my $STAMP = LWcct::entry(LWcct::ATTRIBUTE, LWcct::entry(LWcct::ATTRIBUTE_ID, '4F'), LWcct::entry('G', '5002'),
  LWcct::str_tag('g', '3874889801'));
# Diese Bauteile vertragen beim Laden offene Pins
my $OPEN_PINS_ALLOWED = qr/^(?:N?AND|N?OR|XN?OR|NOT|Buffer|Binary|Clock|\+5V|Ground|Breakout|Port)/;

sub new {
  my ($class, $m) = @_;
  my $circuit = $m->{top} or die "keine oberste Schaltung\n";
  die "Objekt-Zaehler (}..) nicht gefunden\n" unless $m->{uidnode};
  my $self = bless {
    m           => $m,
    circuit     => $circuit,
    device      => {},
    order       => [],
    nets        => [],
    net_of      => {},                    # Pin -> Netz
    attachment  => {},                    # Pin -> Anschluss "(>..)" aus der Datei
    signal_of   => {},                    # Breakout-Pin -> Signalname
    next_object => first_object($m),
  }, $class;
  $self->add_device({ %$_, text => LWcct::raw($m, $_->{node}) }) for LWcct::devices($circuit);
  $self->add_file_net($_) for @{ $circuit->{nets} };
  return $self;
}

# Zaehler 0 (z. B. Bausteine aus Bibliotheken wie 74_245): hinter der hoechsten benutzten Objekt-ID weiterzaehlen
sub first_object {
  my ($m) = @_;
  my $counter = hex LWcct::at($m->{uidnode});
  return $counter || 1 + max(0, map { hex } $m->{raw} =~ /\(z([0-9A-F]+)\)/g);
}

sub object_id {
  my ($self) = @_;
  return $self->{next_object}++;
}

sub add_file_net {
  my ($self, $file_net) = @_;
  my ($m, $node, $drawing) = ($self->{m}, @$file_net{qw(node atnode)});
  my @others = map { LWcct::raw($m, $_) } grep { $_->{tag} ne '?' } @{ $drawing->{kids} };
  my $net = {
    name   => $file_net->{name},
    number => $file_net->{id},
    parts  => [],
    head   => substr($m->{raw}, $node->{start}, $drawing->{start} - $node->{start})
      . join('', '(@', LWcct::at($drawing), @others),
    tail   => substr($m->{raw}, $drawing->{end}, $node->{end} - $drawing->{end}),
  };
  for my $group (@{ $file_net->{groups} }) {
    my %attachment = map { ("$_->{dev}.$_->{pin}" => LWcct::raw($m, $_->{node})) } @{ $group->{pins} };
    my @pins       = map { "$_->{dev}.$_->{pin}" } @{ $group->{pins} };
    push @{ $net->{parts} }, { text => LWcct::raw($m, $group->{node}), pins => \@pins };
    $self->{attachment}{$_} = $attachment{$_} for @pins;
    $self->{net_of}{$_}     = $net for @pins;
  }
  push @{ $self->{nets} }, $net;
  return;
}

# ---------------------------------------------------------------- Abfragen
sub devices {
  my ($self) = @_;
  return map { $self->{device}{$_} } @{ $self->{order} };
}

sub type_of {
  my ($self, $device) = @_;
  return LWcct::type_of($self->{m}, $device);
}

sub device_of {
  my ($self, $pin) = @_;
  return $self->{device}{ (split /\./, $pin)[0] };
}

# Pin-Eintrag des Typs
sub pin_info {
  my ($self, $pin) = @_;
  return LWcct::pin_info($self->{m}, $self->device_of($pin), (split /\./, $pin)[1]);
}

# alle Pins eines Bauteils
sub pins {
  my ($self, $device) = @_;
  my $type = $self->type_of($device) or die 'Typ von ' . LWcct::dev_label($device) . " fehlt in der Datei\n";
  return map { "$device->{id}.$_" } 1 .. @{ $type->{pins} };
}

sub is_breakout {
  my ($self, $pin) = @_;
  return $self->device_of($pin)->{tname} eq 'Breakout';
}

sub net_pins {
  my ($self, $net) = @_;
  return map { @{ $_->{pins} } } @{ $net->{parts} };
}

sub net_named {
  my ($self, $name) = @_;
  my ($net) = grep { ($_->{name} // '') eq $name && @{ $_->{parts} } } @{ $self->{nets} };
  return $net;
}

# REF = Name, #id, Bereich #E..#1D oder alle -> Bauteile
sub find_devices {
  my ($self, $ref) = @_;
  my $device = $self->{device};
  return map { $device->{$_} } sort { hex $a <=> hex $b } keys %$device if lc $ref eq 'alle';
  return grep { defined } map { $device->{ LWcct::hxs($_) } } hex $1 .. hex $2
    if $ref =~ /^#([0-9A-F]+)\.\.#?([0-9A-F]+)$/i;
  return $device->{ uc $1 } // die "Bauteil $ref gibt es nicht\n" if $ref =~ /^#([0-9A-F]+)$/i;
  my @named = grep { ($_->{name} // '') eq $ref } $self->devices;
  die "Bauteil '$ref' nicht gefunden\n"             unless @named;
  die "Bauteil '$ref' mehrdeutig, #id verwenden\n" if @named > 1;
  return @named;
}

# REF.PIN -> Pin
sub find_pin {
  my ($self, $ref) = @_;
  my ($device_ref, $pin) = $ref =~ /^(.+)\.([^.]+)$/ or die "erwarte REF.PIN statt '$ref'\n";
  my @devices = $self->find_devices($device_ref);
  die "'$device_ref' ist nicht genau ein Bauteil\n" unless @devices == 1;
  return $self->pin_of($devices[0], $pin);
}

sub pin_of {
  my ($self, $device, $name) = @_;
  my $pins   = $self->type_of($device)->{pins};
  my $number = LWcct::pin_no($self->{m}, $device, $name);
  return "$device->{id}.$number" if $number && $number <= @$pins;
  die "Pin $name an ", LWcct::dev_name($device), " ($device->{tname}) unbekannt, Pins: ",
    join(' ', map { $_->{name} } @$pins), "\n";
}

# Typ zu einem Namen oder zu "Typname {Gruppe Nr}". Gleichnamige Typen (z. B. Port In mit Pin PIN1 und mit Pin PORT aus
# 74xx-Bausteinen): der, den die Schaltung schon am haeufigsten benutzt, sonst der mit dem kleinsten Schluessel.
sub find_type {
  my ($self, $name) = @_;
  if ($name =~ /^(.*?)\s*\{([0-9A-F]+ [0-9A-F]+)\}$/) {
    my $type = $self->{m}{types}{$2};
    return $type if $type && $type->{name} eq $1;
    die "Typ '$1' mit Schluessel $2 nicht in der Datei\n";
  }
  my %count;
  $count{ $_->{type} }++ for $self->devices;
  my @types = grep { $_->{name} eq $name } LWcct::types($self->{m});
  my ($type) = sort { ($count{ $b->{key} } // 0) <=> ($count{ $a->{key} } // 0) } @types;
  return $type // die "Typ '$name' kommt in der Datei nicht vor (einmal in LogicWorks platzieren und speichern)\n";
}

# ---------------------------------------------------------------- Bauteile
sub add_device {
  my ($self, $device) = @_;
  $self->{device}{ $device->{id} } = $device;
  push @{ $self->{order} }, $device->{id};
  return $device;
}

# neues Bauteil; %values: x, y, flags ('A' = gespiegelt), name, auto (= darf angeordnet werden)
sub place {
  my ($self, $type, %values) = @_;
  my $name = $values{name};
  die "Name '$name' gibt es schon\n" if defined $name && grep { ($_->{name} // '') eq $name } $self->devices;
  my %used = map { (hex($_) => 1) } keys %{ $self->{device} };
  return $self->add_device({
    %values,
    id     => LWcct::hxs(LWcct::free_number(\%used)),
    type   => $type->{key},
    tname  => $type->{name},
    new    => 1,
    object => $self->object_id,
  });
}

sub delete_device {
  my ($self, $device) = @_;
  for my $pin ($self->pins($device)) {
    $self->detach($pin);
    delete $self->{attachment}{$pin};
  }
  delete $self->{device}{ $device->{id} };
  $self->{order} = [ grep { $_ ne $device->{id} } @{ $self->{order} } ];
  return;
}

sub device_text {
  my ($self, $device) = @_;
  return $device->{text} if defined $device->{text};
  my ($id, $x, $y) = @$device{qw(id x y)};
  my $breakout = $device->{tname} eq 'Breakout';
  my $head = join '',
    $breakout ? '(G2)' : '',
    LWcct::entry('W', LWcct::hex_list($x, $y)),
    $device->{flags} eq 'A' ? '(IA)' : '',
    LWcct::entry('X', $device->{type}),
    LWcct::entry('z', LWcct::hxs($device->{object}));
  return LWcct::entry('<', $id, $head) if $breakout;
  # Ohne das erste Taktereignis (A0 3 ..) startet ein Clock nie: Die Zeit bleibt 0, alles X (geprueft 2026-10-20).
  my $is_clock = $device->{tname} =~ /^Clock/;
  return LWcct::entry('<', $id, $head,
    $is_clock ? LWcct::delay_attr(CLOCK_TIMES) : '',
    $STAMP,
    LWcct::name_attr($x + 0x8C, $y - 0x14, $device->{name}),
    $is_clock ? LWcct::entry('A', '0 3', LWcct::entry('Y', "$id FFFF")) : '',
    LWcct::is_subcircuit($self->type_of($device)) ? LWlib::inst_copy($self->{m}, $device->{type}) : '');
}

# ---------------------------------------------------------------- Anschluesse
# Anschluss "(>(Y..)(=..Stummel)..)" eines Pins: aus der Datei, sonst aus der Lage des Bauteils berechnet
sub attachment {
  my ($self, $pin) = @_;
  return $self->{attachment}{$pin} if $self->{attachment}{$pin};
  my $device = $self->device_of($pin);
  my $info   = $self->pin_info($pin);
  die "Pin $pin: Bauteil ist gedreht (I$device->{flags}) - nicht unterstuetzt\n" if $device->{flags} =~ /[^A]/;
  my ($px, $py, $ex, $ey) = LWcct::pin_line($self->type_of($device), $device, $info);
  my ($flags, @points) = $px < $ex || $py < $ey
    ? (LWdrawing::BODY_FIRST, $px, $py, $ex, $ey)
    : (LWdrawing::END_FIRST,  $ex, $ey, $px, $py);
  my $level = $info->{io} =~ /^[127]$/ ? '(T2)' : $info->{io} =~ /^[89]$/ ? '(T0)' : '';
  my ($id, $number) = split /\./, $pin;
  return LWcct::entry('>', LWcct::entry('Y', "$id " . LWcct::hxs($number)),
    LWdrawing::wires_text([ @points, $flags ]), $level, $self->signal_label($pin, $px, $py));
}

# Beschriftung eines Breakout-Pins mit seinem Signal, sonst ''
sub signal_label {
  my ($self, $pin, $x, $y) = @_;
  my $signal = $self->{signal_of}{$pin} // return '';
  my $side     = $self->device_of($pin)->{flags} =~ /A/ ? '8' : '6';
  my $position = LWcct::entry(LWcct::NAME_POSITION, '1', LWcct::entry('^',
    LWcct::entry(LWcct::JUSTIFICATION, $side), LWcct::entry('W', LWcct::hex_list($x, $y + 0x1C))));
  return LWcct::entry(LWcct::ATTRIBUTE, LWcct::entry(LWcct::ATTRIBUTE_ID, LABEL_ID),
    LWcct::entry('G', LABEL_FLAGS), $position, LWcct::str_tag('g', $signal));
}

# aeusseres Ende des Anschlussstummels [x, y]; undef, wenn keiner gezeichnet ist
sub pin_end {
  my ($self, $pin) = @_;
  return (LWdrawing::stub_points($self->attachment($pin)))[1];
}

# eigenes Teilstueck "Stummel + Netzname" fuer einen Pin ("Verbindung per Name")
sub stub_part {
  my ($self, $pin, $name) = @_;
  my $attachment = $self->attachment($pin);
  my ($body, $end) = LWdrawing::stub_points($attachment) or die "Pin $pin hat keinen gezeichneten Stummel\n";
  my $frame = LWcct::entry('Z', LWcct::hex_list(
    min($body->[0], $end->[0] - LABEL_SPACE), min($body->[1], $end->[1]) - SPACE_ABOVE,
    max($body->[0], $end->[0] + LABEL_SPACE), max($body->[1], $end->[1]) + SPACE_BELOW));
  # an Breakout-Pins steht der Name schon als Beschriftung; der Netzname bleibt dort unsichtbar (wie bei LogicWorks)
  my $label = !defined $name            ? ''
    : defined $self->{signal_of}{$pin} ? LWcct::hidden_name_attr($name)
    :                                     LWcct::name_attr(@$end, $name);
  my $text = LWcct::entry('?', LWcct::entry('z', LWcct::hxs($self->object_id)), $frame, $label, $attachment);
  return { text => $text, pins => [$pin], stub => 1 };
}

# Stummel verschobener Bauteile neu zeichnen
sub redraw_stubs {
  my ($self, @devices) = @_;
  my %moved = map { ($_ => 1) } @devices;
  for my $net (@{ $self->{nets} }) {
    $_ = $self->stub_part($_->{pins}[0], $net->{name})
      for grep { $_->{stub} && $moved{ $self->device_of($_->{pins}[0]) } } @{ $net->{parts} };
  }
  return;
}

# ---------------------------------------------------------------- Netze
# Pin aus seinem Netz loesen. Von einer Zeichnung verschwindet nur der Leitungsrest zum Pin.
sub detach {
  my ($self, $pin) = @_;
  my $net = delete $self->{net_of}{$pin} or return;
  $net->{parts}   = [ map { $self->part_without($_, $pin, $net->{name}) } @{ $net->{parts} } ];
  $net->{changed} = 1;
  return;
}

# -> Teilstueck(e), die ohne den Pin uebrig bleiben
sub part_without {
  my ($self, $part, $pin, $name) = @_;
  my @rest = grep { $_ ne $pin } @{ $part->{pins} };
  return $part if @rest == @{ $part->{pins} };
  return unless @rest;
  my $drawing = LWdrawing::parse($part->{text});
  return map { $self->stub_part($_, $name) } @rest unless @{ $drawing->{wires} };
  LWdrawing::remove_pin($drawing, $pin);
  return { %$part, text => LWdrawing::text($drawing), pins => \@rest };
}

sub rename_net {
  my ($self, $net, $name) = @_;
  return if defined $net->{name} && $net->{name} eq $name;
  $_->{text} = LWdrawing::renamed($_->{text}, $name) for @{ $net->{parts} };
  $net->{name} = $name;
  return;
}

# Pins ins Netz $name legen: vorhandenes Netz, sonst das noch namenlose Netz des ersten angeschlossenen Pins, sonst neu
sub connect_pins {
  my ($self, $name, @pins) = @_;
  my ($first) = grep { defined } map { $self->{net_of}{$_} } @pins;
  my $net = $self->net_named($name);
  $net //= $first if $first && !defined $first->{name};
  if (!$net) {
    $net = { parts => [] };
    push @{ $self->{nets} }, $net;
  }
  $self->rename_net($net, $name);
  for my $pin (@pins) {
    my $old = $self->{net_of}{$pin};
    next if $old && $old == $net;
    if ($old) {
      warn "  Hinweis: $pin wird aus Netz ", $old->{name} // 'ohne Namen', " nach $name verlegt\n";
      $self->detach($pin);
    }
    push @{ $net->{parts} }, $self->stub_part($pin, $name);
    $self->{net_of}{$pin} = $net;
  }
  return;
}

# LogicWorks stuerzt beim Laden ab ("Internal Error, Exception SendUnpackNotifies"), wenn ein neuer Zaehler, ein Register,
# Hex Keyboard oder Hex Display einen offenen Pin hat (geprueft 2026-10-21 und 2026-12-10); einfache Gatter vertragen
# ihn. Jeder offene Pin bekommt daher ein Netz <Bauteil>_<Pin>; einen Eingang ohne Quelle meldet weiterhin lw-check.
sub connect_open_pins {
  my ($self) = @_;
  for my $device (grep { $_->{new} && $_->{tname} !~ $OPEN_PINS_ALLOWED } $self->devices) {
    for my $pin (grep { !$self->{net_of}{$_} } $self->pins($device)) {
      my $info = $self->pin_info($pin);
      my $name = "$device->{name}_" . $info->{name} =~ s{/}{n}gr;
      $self->connect_pins($name, $pin);
      warn '  Hinweis: offener ', $info->{out} ? 'Ausgang' : 'EINGANG',
        " $name angeschlossen (sonst stuerzt LogicWorks beim Laden ab)\n";
    }
  }
  return;
}

# Netze ohne Namen, die durch Aufteilen mehrere Teilstuecke haben, brauchen einen Namen
sub name_split_nets {
  my ($self) = @_;
  my $number = 1;
  for my $net (grep { $_->{changed} && !defined $_->{name} && @{ $_->{parts} } > 1 } @{ $self->{nets} }) {
    $number++ while $self->net_named("n$number");
    $self->rename_net($net, "n$number");
    warn "  Hinweis: Netz ohne Namen wurde aufgeteilt, heisst jetzt n$number\n";
  }
  return;
}

# ---------------------------------------------------------------- Schreiben
# -> neuer Rohtext der Datei; $new_buses->($used) liefert den Text neuer Busse ($used = belegte Netz- und Busnummern)
sub text {
  my ($self, $new_buses) = @_;
  my $raw = $self->{m}{raw};
  my ($devices, $nets) = $self->sections;
  my $device_text = join '', map { $self->device_text($_) } sort { hex $a->{id} <=> hex $b->{id} } $self->devices;
  my $used        = $self->number_nets;
  my $net_text    = join '', map { net_text($_) } $self->live_nets;
  my $bus_text    = $new_buses->($used);
  my $tail        = $self->tail($nets->{end});
  my $dropped     = $self->drop_events(\$net_text) + $self->drop_events(\$tail);
  warn "  Hinweis: $dropped Simulationsereignis(se) geloeschter/neu nummerierter Bauteile entfernt\n" if $dropped;

  my $counter = $self->{m}{uidnode};
  die "Objekt-Zaehler liegt nicht vor den Bauteilen\n" if $counter->{end} > $devices->{start};
  my $head = LWcct::apply_edits(substr($raw, 0, $devices->{start}),
    LWcct::replace_node($counter, LWcct::entry('}', LWcct::hxs($self->{next_object}))));
  my $between = substr $raw, $devices->{end}, $nets->{start} - $devices->{end};
  return join '', $head, $device_text, $between, $net_text, $bus_text, $tail;
}

# Abschnitte der Bauteile und der Netze in der Datei; was fehlt, kommt ans Ende der Schaltung
sub sections {
  my ($self) = @_;
  my $circuit = $self->{circuit};
  my $end     = $circuit->{node}{end} - 1;
  my $devices = span(map { $_->{node} } LWcct::devices($circuit)) // { start => $end, end => $end };
  my $nets    = span(map { $_->{node} } @{ $circuit->{nets} })
    // { start => $devices->{end}, end => $devices->{end} };
  return ($devices, $nets);
}

sub span {
  my @nodes = @_;
  return @nodes ? { start => $nodes[0]{start}, end => $nodes[-1]{end} } : undef;
}

sub live_nets {
  my ($self) = @_;
  return grep { @{ $_->{parts} } } @{ $self->{nets} };
}

# Vorhandene Netze behalten ihre Nummer (Busse verweisen darauf und teilen sich den Nummernkreis), neue bekommen freie
sub number_nets {
  my ($self) = @_;
  my %used = map { (LWcct::hx($_->{id}) => 1) } @{ $self->{circuit}{nets} }, @{ $self->{circuit}{buses} };
  $_->{number} //= LWcct::hxs(LWcct::free_number(\%used)) for $self->live_nets;
  return \%used;
}

sub net_text {
  my ($net) = @_;
  my $head = $net->{head} // "(B$net->{number}(\@$net->{number}";
  return join '', $head, (map { $_->{text} } @{ $net->{parts} }), ')', $net->{tail} // ')';
}

# Rest der Schaltung hinter den Netzen; Busse verlieren geloeschte Breakouts und Netze
sub tail {
  my ($self, $start) = @_;
  my @edits = map { $self->bus_edits($_, $start) } @{ $self->{circuit}{buses} };
  return LWcct::apply_edits(substr($self->{m}{raw}, $start), @edits);
}

# Bauteil der Datei noch vorhanden? Ein neues kann dieselbe Nummer tragen.
sub is_kept {
  my ($self, $id) = @_;
  my $device = $self->{device}{$id};
  return $device && !$device->{new};
}

sub bus_edits {
  my ($self, $bus, $start) = @_;
  die "Bus liegt nicht hinter den Netzen\n" if $bus->{node}{start} < $start;
  my @kept_pins = grep { $self->is_kept($_->{dev}) } @{ $bus->{pins} };
  if (!@kept_pins) {
    warn "  Hinweis: Bus $bus->{id} entfernt (keine Breakouts mehr)\n";
    return LWcct::replace_node($bus->{node}, '', $start);
  }
  die "Bus $bus->{id}: nur ein Teil seiner Breakouts wurde geloescht - das wird nicht unterstuetzt\n"
    if @kept_pins < @{ $bus->{pins} };
  my $members = LWcct::kid($bus->{node}, 'D') or return;
  my %alive   = map { ($_->{number} => 1) } $self->live_nets;
  my @gone    = grep { !$alive{$_} } LWcct::atoms($members) or return;
  warn "  Hinweis: Bus $bus->{id} verliert Signal(e) ", join(',', @gone), "\n";
  my @left = grep { $alive{$_} } LWcct::atoms($members);
  return LWcct::replace_node($members, LWcct::entry('D', ' ', join ' ', @left), $start);
}

# Netze enthalten die noch ausstehenden Simulationsereignisse "(A Zeit Art (Y Bauteil Pin))". Solche fuer geloeschte
# Bauteile muessen weg, sonst schickt LogicWorks sie an ein neues Bauteil mit derselben Nummer ("internal error in the
# simulator, Location = 7309", geprueft 2026-10-23) -> Anzahl.
sub drop_events {
  my ($self, $text) = @_;
  my $dropped = 0;
  $$text =~ s{(\(A[0-9A-F]+ [0-9A-F]+\(Y([0-9A-F]+) [0-9A-F]+\)\))}{ $self->is_kept($2) ? $1 : do { $dropped++; '' } }ge;
  return $dropped;
}

1;

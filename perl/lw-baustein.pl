#!/usr/bin/perl
# lw-baustein: aus einer Schaltung mit Port In / Port Out einen Baustein (Unterschaltung) machen und als Typ in
# eine Zieldatei einfuegen. Danach laesst er sich mit lw-build wie jedes Bauteil setzen:  gate X1 NAME PIN=NETZ ...
#
#   perl lw-baustein.pl <ziel.cct> <block.cct> <NAME> <aus.cct> [--left "p1 p2 .."] [--right "q1 q2 .."] [--bidir "b1 .."]
#                       [--symbol LIB.clf]
#   --symbol: Symbol und Pins des Eintrags NAME aus der Bibliothek (z. B. nach lw-clf extract), sonst ein Rechteck.
#
#   Symbol: Rechteck, Eingaenge (Port In) links, Ausgaenge (Port Out) rechts, von oben nach unten in der Reihenfolge
#   der Ports im Block (nach y, dann x) oder wie mit --left/--right angegeben. Pins im Abstand 140 auf dem 70er-Raster.
#   Bidirektionale Ports (Port Bidir, Pin-Art 3) stehen links ueber den Eingaengen, Reihenfolge mit --bidir.
#   Die Blockschaltung wird als Typ-Schaltung eingebettet (so speichert LogicWorks Unterschaltungen).
#   Typverweise (X ..) der Blockschaltung werden auf die Typen der Zieldatei umgeschluesselt; fehlende Typen (auch
#   weitere Bausteine = Verschachtelung) werden mitkopiert. Gibt es NAME schon in der Zieldatei, bricht das Werkzeug ab.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use LWcct;
use LWlib;

use constant SERIAL_BASE => 0x3A000000;

my $usage = 'perl lw-baustein.pl <ziel.cct> <block.cct> <NAME> <aus.cct>'
  . ' [--left ".."] [--right ".."] [--bidir ".."] [--symbol LIB.clf]';
my %option = LWcct::options($usage, 4, 'left=s', 'right=s', 'bidir=s', 'symbol=s');
my ($target_file, $block_file, $name, $out) = @ARGV;
LWcct::refuse_overwrite($out, $target_file, $block_file, $option{symbol});

my $target = LWcct::load($target_file);
my $block  = renumbered(LWcct::load($block_file));
die "Typ $name gibt es in $target_file schon\n" if LWcct::type_named($target, $name);

my %port   = ports();
my $used   = LWlib::used_keys($target);
my %key_of;                                    # Typschluessel im Block -> in der Zieldatei
my %known  = map { type_signature($_) => $_->{key} } reverse LWcct::types($target);
my %copied = (simple => '', subcircuit => '');
my $circuit = block_circuit();
my $key     = LWlib::new_key($used, LWlib::SUBCIRCUIT_GROUP);
my ($type, $size) = defined $option{symbol} ? library_type() : rectangle_type();

# Bausteine ans Ende der Typliste (nach ihren Teiltypen), einfache Typen vor den ersten Typ
my $entry = LWcct::circuit_entry($target) or die "Zieldatei ohne Schaltung (E)\n";
LWcct::save($out, LWcct::apply_edits($target->{raw},
  [ $entry->{start}, 0, $copied{subcircuit} . $type ],
  [ LWlib::type_pos($target), 0, $copied{simple} ]));
printf "geschrieben: %s  (Baustein %s [%s], %d Eingaenge, %d Ausgaenge, Symbol %s)\n",
  $out, $name, $key, scalar @{ $port{In} }, scalar @{ $port{Out} }, $size;
print "  links:  @{ $port{In} }\n  rechts: @{ $port{Out} }\n";

# ---------------------------------------------------------------- Block vorbereiten
# Bauteilnummern lueckenlos machen (1..N): LogicWorks liest die Instanzkopie einer Unterschaltung nur, wenn die Bauteile
# darin ohne Luecke nummeriert sind (sonst "code 3217" bzw. "unrecognized data items, code 3221"; ein geloeschter Port
# oder Tastkopf in der Blockschaltung reicht). Umbenannt werden die Koepfe (<id ..) der Bauteile, Taktereignisse
# (A0 3(Y id ..)) und die Anschluesse (Y id pin) in den Netzen dieser Ebene.
sub renumbered {
  my ($m) = @_;
  my @devices = sort { hex $a->{id} <=> hex $b->{id} } LWcct::devices($m->{top});
  my %number;
  @number{ map { $_->{id} } @devices } = map { LWcct::hxs($_) } 1 .. @devices;
  return $m unless grep { $number{$_} ne $_ } keys %number;

  my @edits;
  for my $device (@devices) {
    my ($old, $new) = ($device->{id}, $number{ $device->{id} });
    my $text = LWcct::raw($m, $device->{node});
    $text =~ s/^\(<\Q$old\E(?=[(\s])/(<$new/;
    $text =~ s/\(A0 3\(Y\Q$old\E /(A0 3(Y$new /g;
    push @edits, LWcct::replace_node($device->{node}, $text);
  }
  for my $net (@{ $m->{top}{nets} }) {
    my $text = LWcct::raw($m, $net->{node}) =~ s/\(Y([0-9A-F]+) (?=[0-9A-F]+\))/'(Y' . ($number{$1} \/\/ $1) . ' '/ger;
    push @edits, LWcct::replace_node($net->{node}, $text);
  }
  printf "  Bauteile lueckenlos nummeriert (%d Bauteile, hoechste Nummer vorher %s)\n", scalar @devices, $devices[-1]{id};
  return LWcct::load_raw(LWcct::apply_edits($m->{raw}, @edits), $block_file);
}

# Portnamen je Art (In, Out, Bidir) in der Reihenfolge am Symbol
sub ports {
  my %port = (In => [], Out => [], Bidir => []);
  for my $device (sort { $a->{y} <=> $b->{y} || $a->{x} <=> $b->{x} } LWcct::devices($block->{top})) {
    my ($kind) = $device->{tname} =~ /^Port (In|Out|Bidir)$/ or next;
    push @{ $port{$kind} }, $device->{name} // die "Port $kind ohne Namen (#$device->{id})\n";
  }
  die "Block hat keine Ports\n" unless map { @$_ } values %port;
  $port{In}    = given_order('left',  'Port In',    $port{In});
  $port{Out}   = given_order('right', 'Port Out',   $port{Out});
  $port{Bidir} = given_order('bidir', 'Port Bidir', $port{Bidir});
  return %port;
}

sub given_order {
  my ($option_name, $kind, $ports) = @_;
  return $ports unless defined $option{$option_name};
  my @order = split ' ', $option{$option_name};
  my %is_port = map { $_ => 1 } @$ports;
  for my $port (@order) {
    die "--$option_name: $port ist kein $kind (oder doppelt genannt)\n" unless delete $is_port{$port};
  }
  die "--$option_name: nicht alle $kind genannt\n" if %is_port;
  return \@order;
}

# ---------------------------------------------------------------- Typen umschluesseln
# Zuordnung ueber Name UND Pin-Lage: es gibt gleichnamige Typen mit anderer Pin-Lage (z. B. Port In mit Pin links oder
# rechts); mit der falschen Variante enden die Leitungen innen neben dem Pin.
sub type_signature {
  my ($type) = @_;
  return "$type->{name}," . LWlib::pin_layout($type);
}

# Schaltung des Blocks mit Typnummern der Zieldatei; Druckeinstellungen (b) gehoeren nicht in eine Typ-Schaltung
sub block_circuit {
  my $entry = LWcct::circuit_entry($block) or die "Block ohne Schaltung (E)\n";
  return rekeyed_text($entry, map { LWcct::replace_node($_, '', $entry->{start}) } LWcct::kids($entry, 'b'));
}

# Rohtext eines Knotens mit umgeschluesselten (X..)-Verweisen
sub rekeyed_text {
  my ($node, @edits) = @_;
  my @references;
  LWcct::walk($node, sub { push @references, $_[0] if $_[0]{tag} eq 'X' });
  for my $reference (reverse @references) {
    my $key = target_key(LWcct::normkey(LWcct::at($reference)));
    push @edits, LWcct::replace_node($reference, LWcct::entry('X', $key), $node->{start});
  }
  return LWcct::apply_edits(LWcct::raw($block, $node), @edits);
}

# Schluessel eines Block-Typs in der Zieldatei; fehlt er dort, wird der Typ mitkopiert
sub target_key {
  my ($block_key) = @_;
  return $key_of{$block_key} if $key_of{$block_key};
  my $type      = $block->{types}{$block_key} or die "Typ [$block_key] im Block nicht gefunden\n";
  my $signature = type_signature($type);
  return $key_of{$block_key} = $known{$signature} if $known{$signature};

  my ($group) = split ' ', $block_key;
  my $new_key = LWlib::new_key($used, $group);
  $key_of{$block_key} = $known{$signature} = $new_key;
  my $kind = LWcct::is_subcircuit($type) ? 'subcircuit' : 'simple';
  my $own_key = LWcct::required($type->{node}, 'U');
  $copied{$kind} .= rekeyed_text($type->{node},
    LWcct::replace_node($own_key, LWcct::entry('U', $new_key), $type->{node}{start}));
  printf "  Typ mitkopiert: %-20s [%s] -> [%s]%s\n", $type->{name}, $block_key, $new_key,
    $kind eq 'subcircuit' ? '  (Baustein)' : '';
  return $new_key;
}

# ---------------------------------------------------------------- Typ-Eintrag -> (Text, Groesse des Symbols)
sub rectangle_type {
  my @left   = (@{ $port{Bidir} }, @{ $port{In} });
  my $symbol = LWlib::rectangle_symbol($name, \@left, $port{Out});
  my $names  = sub { join '', map { "$_ " } reverse @_ };
  my $text   = LWlib::rectangle_type(
    name        => $name,
    key         => $key,
    serial_base => SERIAL_BASE,
    symbol      => $symbol,
    inputs      => [ map { [ $_, '0' ] } @{ $port{In} } ],
    outputs     => [ (map { [ $_, '1' ] } @{ $port{Out} }), (map { [ $_, '3' ] } @{ $port{Bidir} }) ],
    attributes  => [
      LWcct::keyed_attr('AutoSym.Bottom', '8002'),
      LWcct::keyed_attr('AutoSym.Top',    '8002'),
      LWcct::keyed_attr('AutoSym.Right',  '8002', $names->(@{ $port{Out} })),
      LWcct::keyed_attr('AutoSym.Left',   '8002', $names->(@left)),
      LWcct::keyed_attr('Restrict',       '8002', '0'),
    ],
    circuit => $circuit,
  );
  return ($text, "$symbol->{width} x $symbol->{height}");
}

sub library_type {
  my ($lib, $node) = LWlib::find_type($name, $option{symbol}) or die "$name nicht in $option{symbol}\n";
  my $text = LWlib::convert($lib, $node, $key);
  substr($text, -1, 0) = $circuit;
  return ($text, "aus $option{symbol}");
}

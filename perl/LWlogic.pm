package LWlogic;
# Wissen ueber Bauteile: Gatterflaeche und Stufen nach der Kurs-Tabelle GateEquivalents-c_v.xlsx, Inhalt von PROMs.
use strict;
use warnings;
use LWcct;
use List::Util qw(max);

# Gatteraequivalente (GE) je Gatterart und Zahl der Eingaenge
my %GE = (
  AND  => { 2 => 1.5, 3 => 2,   4 => 2.5 },
  OR   => { 2 => 1.5, 3 => 2,   4 => 2.5 },
  NAND => { 2 => 1,   3 => 1.5, 4 => 2, 6 => 4.5, 8 => 5.5 },
  NOR  => { 2 => 1,   3 => 1.5, 4 => 2 },
);

# ---------------------------------------------------------------- Gatter
# "AND-3 (2-Inv)" -> ('AND', 3); () fuer alles andere
sub gate_kind {
  my ($type_name) = @_;
  return $type_name =~ /^(NAND|AND|NOR|OR|XNOR|XOR)-?(\d+)/;
}

sub in_table {
  my ($kind, $inputs) = @_;
  return exists $GE{$kind}{$inputs};
}

# Flaeche eines AND/OR/NAND/NOR; Breiten ausserhalb der Tabelle:
# NAND = naechstgroesseres NAND, sonst Baum aus Tabellen-Gattern (AND-5 = AND4 + AND2)
sub gate_ge {
  my ($kind, $inputs) = @_;
  return $GE{$kind}{$inputs} if in_table($kind, $inputs);
  if ($kind eq 'NAND') {
    my ($wider) = grep { $_ >= $inputs } sort { $a <=> $b } keys %{ $GE{NAND} };
    return $GE{NAND}{$wider} if $wider;
  }
  my $first_level = $kind =~ /AND/ ? 'AND' : 'OR';
  my $full        = int($inputs / 4);
  my $rest        = $inputs % 4;
  my $area        = $full * $GE{$first_level}{4} + ($rest > 1 ? $GE{$first_level}{$rest} : 0);
  return $area + gate_ge($kind, $full + ($rest ? 1 : 0));
}

# Stufen eines Bauteils in Zellen der Tabelle: AND/OR/NOR bis 4, NAND bis 8 Eingaenge = 1, breiter = Baum;
# XOR-n = Baum aus XOR-2; ein Inversionskreis an einem Eingang = Inverter davor. Andere Bauteile zaehlen 1 Stufe.
sub gate_stages {
  my ($type_name, $inverted) = @_;
  my ($kind, $inputs) = gate_kind($type_name);
  my $stages = 1;
  if ($kind) {
    my $width = $kind =~ /^XN?OR$/ ? 2 : $kind eq 'NAND' ? 8 : 4;
    $stages = max(1, tree_depth($inputs, $width));
  }
  return $stages + ($inverted ? 1 : 0);
}

# Tiefe eines Baums aus Gattern mit $width Eingaengen
sub tree_depth {
  my ($inputs, $width) = @_;
  my ($depth, $reach) = (0, 1);
  while ($reach < $inputs) {
    $reach *= $width;
    $depth++;
  }
  return $depth;
}

sub inverted_inputs {
  my ($type) = @_;
  return scalar grep { $_->{inv} && !$_->{out} } @{ $type->{pins} };
}

# ---------------------------------------------------------------- PROM
# Datenblock (e(r ..)) eines PROM aus dem PLA/PROM-Wizard: 8 Byte Kopf, dann je Ausgang Wertmaske und
# Unbekannt-Maske (je 2^n Bit, Bit a = Adresse a, little endian). Geprueft an Wizard-PROMs mit 8 und 24 Ausgaengen.
use constant PROM_HEADER => 8;

# PROM: Datenblock und Adresseingaenge In0, In1, .. (ein RAM hat auch einen Datenblock)
sub is_prom {
  my ($type) = @_;
  return LWcct::kid($type->{node}, 'e') && grep({ $_->{name} eq 'In0' } @{ $type->{pins} })
    && grep { $_->{out} } @{ $type->{pins} };
}

sub prom_data_node {
  my ($type) = @_;
  return LWcct::required(LWcct::required($type->{node}, 'e'), 'r');
}

sub mask_bytes {
  my ($address_bits) = @_;
  return max(1, (1 << $address_bits) / 8);
}

# Kopf fuer einen neuen PROM: feste Bytes und Laenge aller Masken
sub prom_header {
  my ($outputs, $address_bits) = @_;
  return "\x00\x01\x80\x00\x00\x00" . pack 'n', $outputs * 2 * mask_bytes($address_bits);
}

# Worte -> Masken aller Ausgaenge (Ausgang j = Bit j); unbekannte Bits gibt es nicht
sub prom_masks {
  my ($outputs, $address_bits, @words) = @_;
  my $empty = "\0" x mask_bytes($address_bits);
  my $masks = '';
  for my $bit (0 .. $outputs - 1) {
    my $values = $empty;
    vec($values, $_, 1) = $words[$_] >> $bit & 1 for 0 .. $#words;
    $masks .= $values . $empty;
  }
  return $masks;
}

# Datenblock -> je Ausgang { values, unknown } als Bitvektor
sub prom_outputs {
  my ($data, $outputs, $address_bits) = @_;
  my $size = mask_bytes($address_bits);
  return map {
    my $at = PROM_HEADER + 2 * $size * $_;
    { values => substr($data, $at, $size), unknown => substr($data, $at + $size, $size) }
  } 0 .. $outputs - 1;
}

1;

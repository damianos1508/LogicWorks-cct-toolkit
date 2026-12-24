#!/usr/bin/perl
# lw-ge: Flaeche einer Schaltung in Gatteraequivalenten (GE) nach der Kurs-Tabelle GateEquivalents-c_v.xlsx.
#   perl lw-ge.pl <datei.cct> [--only NAME] [--blocks]
#   --only NAME  nur dieses Bauteil der obersten Ebene (z. B. ALU) mit Innerem
#   --blocks     zusaetzlich GE je Baustein der Ebene unter dem Start (direkt dort liegende Gatter extra)
# Werte der Kurs-Tabelle: AND2 1,5  AND3 2  AND4 2,5 | OR2 1,5  OR3 2  OR4 2,5 | NAND2 1  NAND3 1,5  NAND4 2  NAND6 4,5
#   NAND8 5,5 | NOR2 1  NOR3 1,5  NOR4 2 | XOR2/XNOR2 3 | Inv 0,5 | Mult2:1 3  Mult4:1 7  Mult8:1 16
#   Tri-State-Buffer 1 Bit 1,5, 4 Bit 4,5 | DFF 7, DFF-R 8, DFF-S 8, DFF-SR 9 (je Bit).
# Regeln fuer Bauteile, die nicht in der Tabelle stehen (so auch im Ergebnis ausgewiesen):
#   - breitere AND/OR/NOR als Baum aus Tabellen-Gattern (AND-5 = AND4 + AND2, OR-8 = 2 OR4 + OR2, NOR-5 = 2 OR + NOR2 ..)
#   - NAND5/NAND7 = naechstgroesseres NAND (NAND6/NAND8) mit einem unbenutzten Eingang
#   - XOR-n / XNOR-n = (n-1) XOR2
#   - Inversionskreis an einem Eingang = 1 Inv
#   - Reg-n = n DFF (mit angeschlossenem CLR: DFF-R); Mux-2xk = k Mult2:1
#   - PROM und 74181 stehen nicht in der Tabelle: werden gezaehlt, aber ohne GE gemeldet.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use LWcct;
use LWlogic;
use List::Util qw(sum0 uniq);

my %MUX_GE = (2 => 3, 4 => 7, 8 => 16);

my %option = LWcct::options('perl lw-ge.pl <datei.cct> [--only NAME] [--blocks]', 1, 'only=s', 'blocks');
my $m      = LWcct::load($ARGV[0]);
my (%parts, %block_ge, @blocks, @without_ge);    # parts: Zeile der Tabelle -> { count, ge, rule }

if (defined $option{only}) {
  my ($device) = grep { ($_->{name} // '') eq $option{only} } LWcct::devices($m->{top});
  die "Bauteil $option{only} oben nicht gefunden\n" unless $device;
  my $circuit = LWcct::circuit_for_instance($m, $device) or die "$option{only} ist kein Baustein\n";
  count_circuit($circuit, $option{only}, "$option{only} (direkt)");
}
else {
  count_circuit($m->{top}, 'top', 'oberste Ebene (direkt)');
}
print_parts();
print_blocks() if $option{blocks};

# $block: Baustein, dem die Flaeche zugerechnet wird. Er wechselt nur auf der Startebene ($nested = 0).
sub count_circuit {
  my ($circuit, $path, $block, $nested) = @_;
  for my $device (LWcct::devices($circuit)) {
    my $type = LWcct::type_of($m, $device) or next;
    if (my $inner = LWcct::circuit_for_instance($m, $device)) {
      count_circuit($inner, "$path/" . LWcct::dev_name($device), $nested ? $block : $type->{name}, 1);
      next;
    }
    my ($part, $ge, $rule, $is_unlisted) = part_of($circuit, $device, $type) or next;
    add($block, $part, 1, $ge, $rule);
    if ($is_unlisted) {
      push @without_ge, $part;
      next;
    }
    my $inverted = $part eq 'Inv' ? 0 : LWlogic::inverted_inputs($type);
    add($block, 'Inv (Inversionskreis)', $inverted, 0.5 * $inverted, 'je invertierter Eingang 1 Inv') if $inverted;
  }
  return;
}

sub add {
  my ($block, $part, $count, $ge, $rule) = @_;
  push @blocks, $block unless exists $block_ge{$block};
  $block_ge{$block} += $ge;
  my $entry = $parts{$part} //= { count => 0, ge => 0, rule => $rule // '' };
  $entry->{count} += $count;
  $entry->{ge}    += $ge;
  return;
}

# -> (Zeile der Tabelle, GE, Regel, nicht in der Kurs-Tabelle?) oder () fuer Bauteile ohne Flaeche
sub part_of {
  my ($circuit, $device, $type) = @_;
  my $name = $type->{name};
  my ($kind, $inputs) = LWlogic::gate_kind($name);
  if ($kind && $kind =~ /^XN?OR$/) {
    return ("$kind$inputs", 3 * ($inputs - 1), $inputs > 2 ? ($inputs - 1) . ' XOR2' : '');
  }
  if ($kind) {
    my $rule = LWlogic::in_table($kind, $inputs) ? '' : $kind eq 'NAND' ? 'naechstgroesseres NAND' : 'Baum aus Tabellen-Gattern';
    return ("$kind$inputs", LWlogic::gate_ge($kind, $inputs), $rule);
  }
  return ('Inv', 0.5) if $name =~ /^(?:NOT|Inv)/;
  return ("Tri-State $1 Bit", $1 == 4 ? 4.5 : 1.5 * $1) if $name =~ /^Buffer-(\d+) T\.S\./;
  return ('Tri-State 4 Bit (TSBUF4)', 4.5) if $name eq 'TSBUF4';
  return ("Mux-2x$1", 3 * $1, "$1 Mult2:1") if $name =~ /^Mux-2x(\d+)/;
  return ("Mux-$1", $MUX_GE{$1} // 0) if $name =~ /^Mux-(\d+)/;
  return register_part($circuit, $device, $type, $1) if $name =~ /^Reg-(\d+)/;
  return ('DFF', 7) if $name =~ /^D Flip Flop/;
  return ("PROM $name", 0, 'nicht in der Tabelle', 1) if LWlogic::is_prom($type);
  return ($name, 0, 'nicht in der Tabelle', 1) if $name =~ /181/;
  return if $name =~ /^(?:Port|Breakout|Binary|Hex|Ground|GND|\+5V|Clock)/;
  return ($name, 0, 'unbekannt', 1);
}

sub register_part {
  my ($circuit, $device, $type, $bits) = @_;
  my @clear = grep { $type->{pins}[ $_ - 1 ]{name} =~ /^CLR/ } 1 .. @{ $type->{pins} };
  return ("Reg-$bits (DFF-R)", $bits * 8, "$bits DFF-R") if grep { $circuit->{pin2net}{"$device->{id}.$_"} } @clear;
  return ("Reg-$bits (DFF)", $bits * 7, "$bits DFF");
}

# ---------------------------------------------------------------- Ausgabe
sub print_parts {
  printf "%-28s %6s %8s  %s\n", 'Typ', 'Anzahl', 'GE', 'Regel';
  for my $part (sort { $parts{$b}{ge} <=> $parts{$a}{ge} || $a cmp $b } keys %parts) {
    printf "%-28s %6d %8.1f  %s\n", $part, @{ $parts{$part} }{qw(count ge rule)};
  }
  printf "%-28s %6s %8.1f\n", 'Summe', '', sum0(map { $_->{ge} } values %parts);
  print 'Ohne GE-Wert (nicht in der Kurs-Tabelle): ', join(', ', uniq(@without_ge)), "\n" if @without_ge;
  return;
}

sub print_blocks {
  print "\nJe Baustein (Ebene unter dem Start, mit Innerem):\n";
  printf "  %-34s %8.1f GE\n", $_, $block_ge{$_} for sort { $block_ge{$b} <=> $block_ge{$a} } @blocks;
  printf "  %-34s %8.1f GE\n", 'Summe', sum0(values %block_ge);
  return;
}

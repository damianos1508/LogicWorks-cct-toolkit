#!/usr/bin/perl
# lw-ge: Flaeche einer Schaltung in Gatteraequivalenten (GE) nach der Kurs-Tabelle GateEquivalents-c_v.xlsx.
#   perl lw-ge.pl <datei.cct> [--nur NAME]     --nur: nur dieses Bauteil der obersten Ebene (z. B. ALU) mit Innerem
#   --bausteine: zusaetzlich GE je Baustein der Ebene unter dem Start (direkt dort liegende Gatter extra)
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
use strict; use warnings; use FindBin; use lib $FindBin::Bin; use LWcct;
my @a = grep { !/^--/ } @ARGV; my ($file) = @a; my %opt; for (my $i = 0; $i < @ARGV; $i++) { $opt{nur} = $ARGV[$i + 1] if $ARGV[$i] eq q(--nur); $opt{bs} = 1 if $ARGV[$i] eq q(--bausteine) }
die "Aufruf: perl lw-ge.pl <datei.cct> [--nur NAME]\n" unless $file;
my $m = LWcct::load($file);
my %T = (AND => { 2 => 1.5, 3 => 2, 4 => 2.5 }, OR => { 2 => 1.5, 3 => 2, 4 => 2.5 }, NAND => { 2 => 1, 3 => 1.5, 4 => 2, 6 => 4.5, 8 => 5.5 },
         NOR => { 2 => 1, 3 => 1.5, 4 => 2 });
my (%cnt, %ge, %regel, @ohne, %bge, @border); our $BLK = "";
sub add { my ($k, $n, $g, $r) = @_; push @border, $BLK unless exists $bge{$BLK}; $bge{$BLK} += $g; $cnt{$k} += $n; $ge{$k} += $g; $regel{$k} //= $r // '' }
# Kosten eines n-Eingangs-Gatters aus Tabellen-Gattern (rekursiv als Baum)
sub gate_ge { my ($g, $n) = @_;
  return $T{$g}{$n} if $T{$g}{$n};
  if ($g eq 'NAND') { for my $k (sort { $a <=> $b } keys %{ $T{NAND} }) { return $T{NAND}{$k} if $k >= $n } }
  my $base = $g =~ /AND/ ? 'AND' : 'OR'; my $groups = int(($n + 3) / 4); my $ge = 0; my $rest = $n;
  for (1 .. $groups) { my $k = $rest >= 4 ? 4 : $rest; $rest -= $k; $ge += $k == 1 ? 0 : gate_ge($base, $k) }
  $ge + gate_ge($g, $groups) }
sub walk { my ($c, $path, $tief) = @_; $tief //= 0;
  for my $d (values %{ $c->{dev} }) { my $t = LWcct::type_of($m, $d) or next; my $tn = $t->{name}; my @p = @{ $t->{pins} };
    my $inv = grep { $_->{inv} && !$_->{out} } @p;
    if (my $sc = LWcct::circuit_for_instance($m, $d)) { { local $BLK = $tief == 0 ? $tn : $BLK; walk($sc, "$path/" . ($d->{name} // "#$d->{id}"), $tief + 1) } next }
    if ($tn =~ /^(NAND|AND|NOR|OR)-?(\d+)/) { my ($g, $n) = ($1, $2); my $v = gate_ge($g, $n);
      add("$g$n", 1, $v, $T{$g}{$n} ? '' : ($g eq 'NAND' ? 'naechstgroesseres NAND' : 'Baum aus Tabellen-Gattern')) }
    elsif ($tn =~ /^(XN?OR)-?(\d+)/) { my $n = $2; add("$1$n", 1, 3 * ($n - 1), $n > 2 ? "$n-1 XOR2" : '') }
    elsif ($tn =~ /^(NOT|Inv)/) { add('Inv', 1, 0.5) ; next }
    elsif ($tn =~ /^Buffer-(\d+) T\.S\./) { my $n = $1; add("Tri-State $n Bit", 1, $n == 4 ? 4.5 : 1.5 * $n) }
    elsif ($tn eq 'TSBUF4') { add('Tri-State 4 Bit (TSBUF4)', 1, 4.5) }
    elsif ($tn =~ /^Mux-2x(\d+)/) { add("Mux-2x$1", 1, 3 * $1, "$1 Mult2:1") }
    elsif ($tn =~ /^Mux-(\d+)/) { my $n = $1; add("Mux-$n", 1, $n == 2 ? 3 : $n == 4 ? 7 : $n == 8 ? 16 : 0) }
    elsif ($tn =~ /^Reg-(\d+)/) { my $n = $1; my $clr = grep { $_->{name} =~ /^CLR/ && defined $c->{pin2net}{"$d->{id}." . LWcct::pin_no($m, $d, $_->{name})} } @p;
      add($clr ? "Reg-$n (DFF-R)" : "Reg-$n (DFF)", 1, $n * ($clr ? 8 : 7), "$n DFF" . ($clr ? '-R' : '')) }
    elsif ($tn =~ /^D Flip Flop/) { add('DFF', 1, 7) }
    elsif (LWcct::kid($t->{node}, 'e') && grep { $_->{name} =~ /^In\d/ } @p) { push @ohne, "PROM $tn ($path)"; add("PROM $tn", 1, 0, 'nicht in der Tabelle') }
    elsif ($tn =~ /181/) { push @ohne, "74181 ($path)"; add($tn, 1, 0, 'nicht in der Tabelle') }
    elsif ($tn =~ /^(Port|Breakout|Binary|Hex|Ground|GND|\+5V|Clock)/) { next }
    else { push @ohne, "$tn ($path)"; add($tn, 1, 0, 'unbekannt') ; next }
    add('Inv (Inversionskreis)', $inv, 0.5 * $inv, 'je invertierter Eingang 1 Inv') if $inv } }
if ($opt{nur}) { my ($d) = grep { ($_->{name} // '') eq $opt{nur} } values %{ $m->{top}{dev} } or die "Bauteil $opt{nur} oben nicht gefunden\n";
  my $sc = LWcct::circuit_for_instance($m, $d) or die "$opt{nur} ist kein Baustein\n"; $BLK = "$opt{nur} (direkt)"; walk($sc, $opt{nur}) }
else { $BLK = q(oberste Ebene (direkt)); walk($m->{top}, q(top)) }
my $sum = 0; printf "%-28s %6s %8s  %s\n", 'Typ', 'Anzahl', 'GE', 'Regel';
for my $k (sort { $ge{$b} <=> $ge{$a} || $a cmp $b } keys %cnt) { next unless $cnt{$k}; $sum += $ge{$k}; printf "%-28s %6d %8.1f  %s\n", $k, $cnt{$k}, $ge{$k}, $regel{$k} }
printf "%-28s %6s %8.1f\n", 'Summe', '', $sum;
my %s; print "Ohne GE-Wert (nicht in der Kurs-Tabelle): ", join(', ', grep { !$s{$_}++ } map { s/ \(.*//r } @ohne), "\n" if @ohne;
if ($opt{bs}) { print "\nJe Baustein (Ebene unter dem Start, mit Innerem):\n"; my $s = 0;
  for my $b (sort { $bge{$b} <=> $bge{$a} } @border) { $s += $bge{$b}; printf "  %-34s %8.1f GE\n", $b, $bge{$b} } printf "  %-34s %8.1f GE\n", 'Summe', $s }

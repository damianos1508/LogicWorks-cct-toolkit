#!/usr/bin/perl
# lw-pfad: kritischer Pfad (laengste Laufzeit) einer Schaltung, Unterschaltungen werden mitgerechnet.
#   perl lw-pfad.pl <datei.cct> [--to NETZ,NETZ..] [--all] [--stages] [--ge] [--shortest]
# Quellen: Port In / Schalter / Tastaturen der obersten Ebene (Zeit 0) und Flipflop-Ausgaenge (Takt->Q).
# Ziele:   Port Out / Anzeigen der obersten Ebene und Flipflop-D-Eingaenge (+ Setup).
# Laufzeiten (74S-Typwerte wie in der Spezifikation, ns): UND/ODER/NAND/NOR 5, XOR/XNOR 10,5, NOT/Buffer 5,
#   Mux-8 Daten 12 / Auswahl 18, Mux-4 und Mux-2 Daten 7,5 / Auswahl 15, D-FF Takt->Q 9, Setup 3,
#   Tri-State-Treiber (Buffer-n T.S., wie 74S244) Daten 6 / Freigabe 10, PROM (Wizard) Adresse -> Daten 35.
#   Port Bidir oben = Eingang und Ausgang.
# Ausgabe: je Ziel die Ankunftszeit, dazu der laengste Pfad Schritt fuer Schritt.
use strict; use warnings; use FindBin; use lib $FindBin::Bin; use LWcct;
my @a = grep { !/^--/ } @ARGV; my ($file) = @a; die "Aufruf: perl lw-pfad.pl <datei.cct> [--to NETZ,..] [--all]\n" unless $file;
my %opt; for (my $i = 0; $i < @ARGV; $i++) { $opt{bis} = $ARGV[$i + 1] if $ARGV[$i] eq '--to'; $opt{alle} = 1 if $ARGV[$i] eq "--all"; $opt{namen} = 1 if $ARGV[$i] eq "--names" }
my $m = LWcct::load($file);
my %par; sub fnd { my $x = shift; $par{$x} //= $x; $par{$x} = fnd($par{$x}) if $par{$x} ne $x; $par{$x} } sub uni { my ($a, $b) = @_; $a = fnd($a); $b = fnd($b); $par{$a} = $b if $a ne $b }
my (@gates, %src, %snk, %nname);
sub delay { my $t = shift;
  return [5, 'g'] if $t =~ /^(N?AND|N?OR)-?\d( \(\d-Inv\))?$/ || $t =~ /^(NOT|Buffer-1)$/;
  # XOR mit n Eingaengen = Baum aus XOR-2: ceil(log2 n) Stufen zu 10,5 ns
  if ($t =~ /^XN?OR-?(\d)$/) { my $s = 0; $s++ while (1 << $s) < $1; return [10.5 * $s, 'g'] } return undef }
sub walkc { my ($c, $path, $pmap) = @_;               # pmap: Portname -> aeusseres Netz
  my %byname;
  for my $n (@{ $c->{nets} }) { my $id = "$path:$n->{id}"; fnd($id); $nname{$id} //= ($path eq 'top' ? '' : "$path/") . ($n->{name} // "N$n->{id}");
    # Getrennte Netze mit gleichem Namen verbindet LogicWorks NICHT (wie lw-sim); nur mit --names zusammenfassen
    if (defined $n->{name} && $opt{namen}) { if ($byname{ $n->{name} }) { uni($id, $byname{ $n->{name} }) } else { $byname{ $n->{name} } = $id } } }
  my $net = sub { my ($d, $no) = @_; my $nn = $c->{pin2net}{"$d->{id}.$no"} or return undef; "$path:$nn->{id}" };
  for my $d (values %{ $c->{dev} }) { my $t = LWcct::type_of($m, $d) or next; my $tn = $t->{name}; my @p = @{ $t->{pins} };
    my %pn; for my $i (1 .. @p) { $pn{ $p[$i - 1]{name} } = $net->($d, $i) }
    if ($tn =~ /^Port (In|Out|Bidir)$/) { my $nm = $d->{name} // ''; if ($nm eq '' && $pmap) { my $nn = $c->{pin2net}{"$d->{id}.1"}; $nm = $nn->{name} // '' if $nn } my $in = $pn{PIN1} // $pn{PORT} or next;
      if ($pmap) { uni($in, $pmap->{$nm}) if $pmap->{$nm} } else { $src{$in} = [0, "Eingang $nm"] if $tn ne 'Port Out'; $snk{$in} = [0, "Ausgang $nm"] if $tn ne 'Port In' } next }
    if ($tn =~ /^Buffer-(\d+) T\.S\.$/) { my $k = $1; my ($en) = grep { /^(OE|EN)/ } keys %pn;   # 74S244: Daten 6 ns, Freigabe 10 ns
      for my $i (0 .. $k - 1) { my $q = $pn{"Q$i"} or next; push @gates, [ "$path/" . ($d->{name} // "#$d->{id}") . "($tn)", $pn{"D$i"}, $q, 6 ] if $pn{"D$i"};
        push @gates, [ "$path/" . ($d->{name} // "#$d->{id}") . "($tn)", $pn{$en}, $q, 10 ] if $en && $pn{$en} } next }
    if ($tn =~ /^(Binary Switch|Hex Keyboard)/) { $src{$_} = [0, "Eingang " . ($d->{name} // $tn)] for grep { defined } values %pn; next }
    if ($tn =~ /^(Hex Display|Binary Probe)/) { $snk{$_} = [0, "Anzeige " . ($d->{name} // $tn)] for grep { defined } values %pn; next }
    if ($tn =~ /^D Flip Flop/) { my $dn = ($d->{name} // "#$d->{id}"); $src{ $pn{Q} } = [9, "FF $path/$dn.Q"] if $pn{Q}; $src{ $pn{'Q/'} } = [9, "FF $path/$dn.Q/"] if $pn{'Q/'};
      $snk{ $pn{D} } = [3, "FF $path/$dn.D"] if $pn{D}; next }
    if ($tn =~ /^Mux-(\d)/) { my $dd = $1 == 8 ? [12, 18] : [7.5, 15];
      my $nm = "$path/" . ($d->{name} // "#$d->{id}") . "($tn)";
      if ($tn =~ /^Mux-\d+x\d+/) {   # mehrere Teile (Mux-2x4 T.S.): kDj -> kQ, Auswahl und Freigabe -> alle kQ
        for my $k (keys %pn) { next unless defined $pn{$k};
          if ($k =~ /^(\d+)D\d+$/) { push @gates, [ $nm, $pn{$k}, $pn{"$1Q"}, $dd->[0] ] if $pn{"$1Q"} }
          elsif ($k =~ /^(S|EN)/) { push @gates, [ $nm, $pn{$k}, $pn{$_}, $dd->[1] ] for grep { /^\d+Q$/ && $pn{$_} } keys %pn } } next }
      for my $k (keys %pn) { next unless defined $pn{$k} && $k ne 'Q'; push @gates, [ $nm, $pn{$k}, $pn{Q}, $k =~ /^S/ ? $dd->[1] : $k =~ /^EN/ ? $dd->[1] : $dd->[0] ] if $pn{Q} } next }
    if (LWcct::kid($t->{node}, 'e') && exists $pn{In0}) {   # PROM aus dem Wizard: Adresse -> Daten 35 ns (Ausgaenge = Pins mit Ausgangsart)
      for my $o (map { $_->{name} } grep { $_->{out} } @p) { next unless $pn{$o}; for my $i (grep { /^In\d+$/ } keys %pn) { push @gates, [ "$path/" . ($d->{name} // "#$d->{id}") . "(PROM)", $pn{$i}, $pn{$o}, 35 ] if $pn{$i} } } next }
    if (my $dl = delay($tn)) { my ($o) = grep { $_->{out} } @p; next unless $o; my $on = $pn{ $o->{name} } or next;
      for my $pp (@p) { next if $pp->{out}; my $in = $pn{ $pp->{name} } or next; push @gates, [ "$path/" . ($d->{name} // "#$d->{id}") . "($tn)", $in, $on, $dl->[0] + ($pp->{inv} ? 5 : 0), $pp->{inv} ? 1 : 0 ] } next }   # Inversionskreis am Eingang = NOT davor
    if (my $sc = LWcct::circuit_for_instance($m, $d)) { my %map; for my $k (keys %pn) { $map{$k} = $pn{$k} if defined $pn{$k} }
      walkc($sc, "$path/" . ($d->{name} // "#$d->{id}") . "[$tn]", \%map); next }
    if ($tn =~ /^Reg-\d/) { my $dn = ($d->{name} // "#$d->{id}");   # Register wie D-FF: Takt->Q 9 ns, Setup 3 ns
      for my $k (grep { /^Q\d+$/ } keys %pn) { $src{ $pn{$k} } = [9, "FF $path/$dn.$k"] if $pn{$k} }
      for my $k (grep { /^D\d+$/ } keys %pn) { $snk{ $pn{$k} } = [3, "FF $path/$dn.$k"] if $pn{$k} } next }
    if ($tn eq 'TSBUF4') { my $nm = "$path/" . ($d->{name} // "#$d->{id}") . "(TSBUF4)";   # 74xx-Tri-State: PIN1-4 -> PIN5-8, PIN9 Freigabe
      for my $i (1 .. 4) { my $q = $pn{ "PIN" . ($i + 4) } or next; push @gates, [ $nm, $pn{"PIN$i"}, $q, 6 ] if $pn{"PIN$i"}; push @gates, [ $nm, $pn{PIN9}, $q, 10 ] if $pn{PIN9} } next }
    next if $tn =~ /^(Breakout|Ground|GND|\+5V)$/;
    warn "  Hinweis: Bauteil $tn ($path) ohne Laufzeitmodell - ignoriert\n" }
}
walkc($m->{top}, 'top', undef);
# --stages: ohne Annahmen ueber ns - jedes LogicWorks-Bauteil (Gatter, Mux, Treiber, PROM) zaehlt 1 Stufe;
# Takt->Q und Setup = 0 (gezaehlt werden nur Bauteile zwischen den Registern).
# --ge: Stufen in den Zellen der Kurs-Tabelle GateEquivalents (AND2-4, OR2-4, NOR2-4, NAND2-8, XOR2/XNOR2, Inv,
# Mult2:1/4:1/8:1, Tri-State-Buffer): breitere Gatter = Baum dieser Zellen (AND-5 = 2 Stufen, XOR-8 = 3 Stufen),
# Inversionskreis am Eingang = Inv = +1 Stufe. Der PROM steht nicht in der Tabelle und zaehlt 1 Stufe.
my $EH = 'Zeit/ns';
sub ge_stufen { my ($tn, $inv) = @_; my $s = 1;
  if ($tn =~ /^(NAND|AND|NOR|OR)-?(\d+)/) { my ($g, $n) = ($1, $2); my $max = $g eq 'NAND' ? 8 : 4; $s = 0; my $k = 1; while ($k < $n) { $k *= $max; $s++ } $s ||= 1 }
  elsif ($tn =~ /^XN?OR-?(\d+)/) { my $n = $1; $s = 0; $s++ while (1 << $s) < $n; $s ||= 1 }
  $s + ($inv ? 1 : 0) }
if (grep { $_ eq '--stages' } @ARGV) { $EH = 'Stufen'; $_->[3] = 1 for @gates; $_->[0] = 0 for values %src; $_->[0] = 0 for values %snk }
if (grep { $_ eq '--ge' } @ARGV) { $EH = 'Stufen'; for my $g (@gates) { my ($tn) = $g->[0] =~ /\(([^()]*(?:\([^()]*\))?)\)$/; $g->[3] = ge_stufen($tn // '', $g->[4]) }
  $_->[0] = 0 for values %src; $_->[0] = 0 for values %snk }
# Graph auf Wurzeln, laengster Pfad (Bellman-Ford-artig auf DAG, Rueckkopplung nur ueber FF)
my %out; for my $g (@gates) { push @{ $out{ fnd($g->[1]) } }, $g }
# --shortest: kuerzester Pfad von einem FF-Ausgang zu einem FF-D-Eingang (fuer die Hold-Pruefung). Zeit ab Q-Aenderung,
# mit denselben Gatterzeiten; ausgegeben werden Zeit und Anzahl Stufen, damit man mit Mindestzeiten weiterrechnen kann.
if (grep { $_ eq '--shortest' } @ARGV) {
  my (%k, %kp, @kq); for my $s (keys %src) { next unless $src{$s}[1] =~ /^FF /; my $r = fnd($s); $k{$r} = 0; $kp{$r} = [ undef, $src{$s}[1], 0, 0 ]; push @kq, $r }
  while (@kq) { my $n = shift @kq; for my $g (@{ $out{$n} || [] }) { my $o = fnd($g->[2]); my $tt = $k{$n} + $g->[3];
      if (!defined $k{$o} || $tt < $k{$o} - 1e-9) { $k{$o} = $tt; $kp{$o} = [ $n, $g->[0], $g->[3], $kp{$n}[3] + 1 ]; push @kq, $o } } }
  my %nmk; for my $id (keys %nname) { my $r = fnd($id); $nmk{$r} //= $nname{$id} }
  my @r = sort { $a->[0] <=> $b->[0] } map { my $r = fnd($_); defined $k{$r} && $snk{$_}[1] =~ /^FF / ? [ $k{$r}, $snk{$_}[1], $r ] : () } keys %snk;
  printf "%-10s %-6s %s\n", 'Zeit/ns', 'Stufen', 'Ziel (kuerzester Weg ab einem FF-Ausgang, ohne Takt->Q)';
  my %s2; for my $x (@r) { next if $s2{ $x->[1] }++; printf "%7.1f    %3d     %s\n", $x->[0], $kp{ $x->[2] }[3], $x->[1] }
  if (@r) { my $x = $r[0]; print "\nKuerzester Pfad bis $x->[1]:\n"; my @st; my $n = $x->[2];
    while (defined $n) { my $p = $kp{$n}; push @st, sprintf("  %7.1f  %-40s %s", $k{$n}, $nmk{$n} // '?', $p->[0] ? "<- $p->[1] (+$p->[2])" : "Start: $p->[1]"); $n = $p->[0] } print "$_\n" for reverse @st }
  exit 0 }
my (%t, %prev); my @q;
for my $s (keys %src) { my $r = fnd($s); if (!defined $t{$r} || $src{$s}[0] > $t{$r}) { $t{$r} = $src{$s}[0]; $prev{$r} = [ undef, $src{$s}[1] ] } push @q, $r }
my $it = 0;
while (@q) { my $n = shift @q; die "Schleife ohne Flipflop?\n" if ++$it > 2_000_000;
  for my $g (@{ $out{$n} || [] }) { my $o = fnd($g->[2]); my $tt = $t{$n} + $g->[3];
    # Transceiver (74_245): nicht durch beide Richtungen desselben Bausteins hintereinander laufen (sonst Schleife Bus <-> innen)
    if ($g->[0] =~ /^(.*\[74_245\])\//) { my $x = $1; my $pg = $prev{$n} && $prev{$n}[0] ? $prev{$n}[1] : ''; next if index($pg, "$x/") == 0 }
    if (!defined $t{$o} || $tt > $t{$o} + 1e-9) { $t{$o} = $tt; $prev{$o} = [ $n, $g->[0], $g->[3] ]; push @q, $o } } }
my %nm; for my $id (keys %nname) { my $r = fnd($id); $nm{$r} = $nname{$id} if !defined $nm{$r} || ($nname{$id} !~ /^N[0-9A-F]+$/ && length($nname{$id}) < length($nm{$r})) }
# --time NETZ,..: Ankunftszeit einzelner Netze (Name oder N<id>, auch in Unterschaltungen: jeder Name, der so endet)
if (my ($zl) = map { $ARGV[$_ + 1] } grep { $ARGV[$_] eq '--time' } 0 .. $#ARGV) {
  for my $z (split /,/, $zl) { my %done; for my $id (sort keys %nname) { next unless $nname{$id} eq $z || $nname{$id} =~ m{/\Q$z\E$}; my $r = fnd($id); next if $done{$r}++;
      printf "%-10s %s\n", defined $t{$r} ? $t{$r} : '-', $nname{$id} } } exit 0 }
my @res; for my $s (keys %snk) { my $r = fnd($s); next unless defined $t{$r}; push @res, [ $t{$r} + $snk{$s}[0], $snk{$s}[1], $r ] }
@res = grep { my $x = $_; grep { $nm{ $x->[2] } =~ /(^|\/)\Q$_\E$/ || $x->[1] =~ /\Q$_\E/ } split /,/, $opt{bis} } @res if $opt{bis};
@res = sort { $b->[0] <=> $a->[0] } @res;
printf "%-8s %s\n", $EH, 'Ziel';
my %seen; for my $r (@res) { next if $seen{"$r->[1]"}++ && !$opt{alle}; printf "%7.1f  %s  (Netz %s)\n", $r->[0], $r->[1], $nm{ $r->[2] } // '?'; last if !$opt{alle} && keys(%seen) >= 25 }
if (@res) { my $r = $res[0]; print "\nLaengster Pfad (", $r->[0], $EH eq 'Stufen' ? " Stufen" : " ns", ") bis $r->[1]:\n"; my @st; my $n = $r->[2];
  while (defined $n) { my $p = $prev{$n}; push @st, sprintf("  %7.1f  %-40s %s", $t{$n}, $nm{$n} // '?', $p ? ($p->[0] ? "<- $p->[1] (+$p->[2])" : "Start: $p->[1]") : ''); $n = $p ? $p->[0] : undef }
  print "$_\n" for reverse @st }

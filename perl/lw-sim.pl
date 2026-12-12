#!/usr/bin/perl
# lw-sim: Zeitsimulation einer LogicWorks-Schaltung (1 Zeiteinheit Verzoegerung je Bauteil)
#
#   perl lw-sim.pl <datei.cct> [Optionen]
#     --time N                 Simulationsdauer (Standard 800)
#     --set REF=V@T[,V@T...]   Quelle setzen: REF = Port-In-/Port-Bidir-Name, Bauteilname oder #id (Schalter, Keyboard);
#                              bei Port Bidir ist V auch Z (nicht treiben)
#                              V = 0/1 bzw. Hex-Ziffer bei Keyboards.  Beispiel: --set "#3=0@0,1@100"
#     --bus NAME=REF.PIN0..PINn   Bus aus Pins bilden (niederwertigstes Bit zuerst), z. B. --bus DI=#5.Q0..Q7
#     --watch A,B,...          beobachtete Signale: Netzname, REF.PIN, Busname oder INST/Netzname (z. B. 14/nWE)
#     --sample START,STEP      Werte ab START alle STEP Zeiteinheiten ausgeben (Standard: aus dem Clock)
#     --changes                jede Aenderung der beobachteten Signale ausgeben
#     --writes                 Schreibvorgaenge in RAM-Bausteinen protokollieren
#     --rom DATEI=A0,A1,..:D0,D1,..   PROM-Ersatz: liest eine raw-hex-Datei (ein Wort je Adresse) und treibt die
#                              Netze D0.. (Netznamen) abhaengig von den Adressnetzen A0..; Verzoegerung 1
#
# Unterstuetzt: NAND/AND/OR/NOR/XOR/XNOR/NOT/Buffer, Tri-State-Treiber (Buffer-n T.S., Z = hochohmig,
#               Buskonflikte werden gemeldet), Reg-n, D-Flipflops (R/, S/), Counter-n, Shift Reg-n,
#               Clock, Binary Switch, Hex Keyboard, +5V, Ground, RAM (A*, DI*, DO*, /WE), Unterschaltungen.
use strict; use warnings; use FindBin; use lib $FindBin::Bin; use LWcct;

my $file = shift or die "Aufruf: perl lw-sim.pl <datei.cct> [Optionen]  (siehe Kopf der Datei)\n";
my ($T, @sets, @buses, @watch, $sample, $changes, $writes, @roms) = (800);
while (@ARGV) { my $o = shift;
  if    ($o eq '--time')    { $T = shift }
  elsif ($o eq '--set')     { push @sets, shift }
  elsif ($o eq '--bus')     { push @buses, shift }
  elsif ($o eq '--watch')   { push @watch, split /,/, shift }
  elsif ($o eq '--sample')  { $sample = shift }
  elsif ($o eq '--changes') { $changes = 1 }
  elsif ($o eq '--writes')  { $writes = 1 }
  elsif ($o eq '--rom')     { push @roms, shift }
  else { die "Unbekannte Option $o\n" } }

my $m = LWcct::load($file);
my $top = $m->{top} or die "Keine oberste Schaltung gefunden\n";

# ---------------------------------------------------------------- Aufloesen der Hierarchie
my %uf; sub fnd { my $k = shift; $uf{$k} //= $k; $uf{$k} eq $k ? $k : ($uf{$k} = fnd($uf{$k})) }
sub uni { my ($a, $b) = map { fnd($_) } @_; $uf{$a} = $b if $a ne $b }
my (%netinfo, @devs);
sub flatten {
  my ($c, $path, $portmap) = @_;
  for my $n (@{ $c->{nets} }) { my $k = "$path:N$n->{id}"; fnd($k); $netinfo{$k} = { name => $n->{name}, level => $n->{level}, path => $path } }
  for my $id (@{ $c->{devorder} }) {
    my $d = $c->{dev}{$id}; my $t = LWcct::type_of($m, $d);
    # Namenlose Gattertypen (z. B. im 74181 aus 7400DEVS): Typgruppe 1 = AND, 2 = NAND; letzter Pin = Ausgang
    # (wie alu181-check.pl, dort am Datenblatt geprueft)
    if (!$t && ($d->{type} // '') =~ /^([12])\s/) {
      my $kind = $1 == 1 ? 'AND' : 'NAND'; my @no = sort { $a <=> $b } map { /\.(\d+)$/ ? $1 : () } grep { /^\Q$id\E\./ } keys %{ $c->{pin2net} };
      my $n = $no[-1] // 0; $t = { name => "$kind-" . ($n - 1), pins => [ (map { { name => "IN$_", out => 0 } } 1 .. $n - 1), { name => 'OUT', out => 1 } ] };
    }
    next unless $t; my %pins;
    for my $i (1 .. @{ $t->{pins} }) { my $net = $c->{pin2net}{"$id.$i"}; $pins{ $t->{pins}[$i - 1]{name} } = $net ? "$path:N$net->{id}" : undef }
    if ($t->{name} =~ /^Port (In|Out|Bidir)$/ && $path ne 'top') {
      # Port ohne Namen (74181 aus 7400DEVS): der Name des angeschlossenen Netzes (PIN1..PIN22) gilt als Portname
      my $pn = $d->{name}; if (!defined $pn) { my $net = $c->{pin2net}{"$id.1"}; $pn = $net->{name} if $net }
      # Pin heisst PIN1 (Simulation-Bibliothek) oder PORT (Ports aus 74xx-Bibliotheken, z. B. in 74_244/74_245)
      my $pp = $pins{PIN1} // $pins{PORT}; my $outer = $portmap->{ $pn // '' }; uni($pp, $outer) if defined $pp && defined $outer; next;
    }
    my $sub = LWcct::circuit_for_instance($m, $d);
    if ($sub && $sub != $c && $t->{name} !~ /^Port/) { flatten($sub, "$path/$id", \%pins); next }
    push @devs, { path => $path, id => $id, dev => $d, t => $t, tname => $t->{name}, pins => \%pins };
  }
}
flatten($top, 'top', {});
for my $dv (@devs) { for my $p (keys %{ $dv->{pins} }) { $dv->{pins}{$p} = fnd($dv->{pins}{$p}) if defined $dv->{pins}{$p} } }
my %canon_info; for my $k (keys %netinfo) { my $c = fnd($k); my $i = $netinfo{$k}; $canon_info{$c} //= {}; push @{ $canon_info{$c}{names} }, ($i->{path} eq 'top' ? '' : "$i->{path}:") . $i->{name} if defined $i->{name}; $canon_info{$c}{level} //= $i->{level} if $i->{path} eq 'top' }

# ---------------------------------------------------------------- Quellen-Zeitplaene
my %sched;   # devkey -> [[t,v],...]
for my $s (@sets) {
  my ($ref, $list) = $s =~ /^(.+?)=(.+)$/ or die "--set erwartet REF=V\@T,...\n";
  my @e = map { my ($v, $t) = /^([0-9A-Fa-f]+|Z)(?:@(\d+))?$/ or die "Fehler in --set $s\n"; [ $t // 0, $v eq 'Z' ? 'Z' : hex $v ] } split /,/, $list;
  my $d = LWcct::find_dev($top, $ref);
  ($d) = grep { ($_->{name} // '') eq $ref && $_->{tname} =~ /^Port (In|Bidir)$/ } values %{ $top->{dev} } unless $d;
  die "Quelle '$ref' nicht gefunden\n" unless $d;
  $sched{"top.$d->{id}"} = [ sort { $a->[0] <=> $b->[0] } @e ];
}
sub sched_val { my ($key, $t, $dflt) = @_; my $v = $dflt; for my $e (@{ $sched{$key} || [] }) { $v = $e->[1] if $e->[0] <= $t } $v }

# ---------------------------------------------------------------- Modelle
my (%v, %pv, @models, @wlog, %conflict);
# Pegel 0/1, undef = X (unbekannt), 'Z' = hochohmig (kein Treiber aktiv). Eingaenge lesen Z wie X.
sub V { my $k = shift; my $x = defined $k ? $v{$k} : undef; defined $x && $x eq 'Z' ? undef : $x }
sub PV { my $k = shift; my $x = defined $k ? $pv{$k} : undef; defined $x && $x eq 'Z' ? undef : $x }
sub rising { my $k = shift; defined $k && defined PV($k) && defined V($k) && PV($k) == 0 && V($k) == 1 }
sub bits { my ($p, $pre) = @_; my @k; for (my $i = 0; exists $p->{"$pre$i"}; $i++) { push @k, $p->{"$pre$i"} } @k }
sub bus_val { my @b = @_; my $x = 0; for my $i (0 .. $#b) { my $b = V($b[$i]); return undef unless defined $b; $x |= $b << $i } $x }
my $unsupported = '';
for my $dv (@devs) {
  my ($tn, $p) = ($dv->{tname}, $dv->{pins}); my $key = "$dv->{path}.$dv->{id}";
  my @in = map { $p->{ $_->{name} } } grep { !$_->{out} } @{ $dv->{t}{pins} };
  my ($outpin) = map { $p->{ $_->{name} } } grep { $_->{out} } @{ $dv->{t}{pins} };
  # Gatter mit Inversionskreisen an Eingaengen (z. B. "AND-3 (2-Inv)"): markierte Eingaenge werden vorher invertiert
  my @inv = map { $_->{inv} ? 1 : 0 } grep { !$_->{out} } @{ $dv->{t}{pins} };
  # Verzoegerung: Standard 1; ein Bauteil-Attribut Delay.Dev (Attribut 37, z. B. "3") gilt als eigene Verzoegerung
  my $dl = 1; { my $r = LWcct::raw($m, $dv->{dev}{node}); $dl = $1 if $r =~ /\(\x83\(\x8437\)\(G[0-9A-F]+\)\(g[0-9A-F]+ "(\d+)\)\)/ && $1 > 0 }
  my $gate = sub { my $f = shift; my @h;
    push @models, sub { my $i = 0; my @x = map { my $x = V($_); my $iv = $inv[$i++]; $x = 1 - $x if defined $x && $iv; $x } @in; my $r = $f->(@x);
      return ($outpin => $r) if $dl == 1; push @h, $r; return ($outpin => (@h >= $dl ? shift @h : undef)) } };
  if ($tn =~ /^NAND-?\d/)     { $gate->(sub { (grep { defined && $_ == 0 } @_) ? 1 : (grep { !defined } @_) ? undef : 0 }) }
  elsif ($tn =~ /^AND-?\d( \(\d-Inv\))?$/) { $gate->(sub { (grep { defined && $_ == 0 } @_) ? 0 : (grep { !defined } @_) ? undef : 1 }) }   # AND2 = 74xx-Bibliothek
  elsif ($tn =~ /^OR-?\d( \(\d-Inv\))?$/)  { $gate->(sub { (grep { defined && $_ == 1 } @_) ? 1 : (grep { !defined } @_) ? undef : 0 }) }
  elsif ($tn =~ /^NOR-?\d$/)  { $gate->(sub { (grep { defined && $_ == 1 } @_) ? 0 : (grep { !defined } @_) ? undef : 1 }) }   # NOR2..4 = 7400DEVS
  elsif ($tn =~ /^XOR-?\d$/)  { $gate->(sub { my $x = 0; for (@_) { return undef unless defined; $x ^= $_ } $x }) }   # XOR-n: 1 bei ungerader Anzahl Einsen
  elsif ($tn eq 'TSBUF4' && exists $p->{PIN9}) {
    # Tri-State-Treiber aus der 74xx-Bibliothek (in 74_244/74_245): PIN1-4 -> PIN5-8, PIN9 = Freigabe LOW-aktiv
    # (gleiches Symbol und gleiche Pin-Art wie OE/ am Buffer-4 T.S.)
    my @D = map { $p->{"PIN$_"} } 1 .. 4; my @Q = map { $p->{"PIN$_"} } 5 .. 8; my $OE = $p->{PIN9};
    push @models, sub { my $e = V($OE); my @o; for my $i (0 .. 3) { next unless defined $Q[$i]; push @o, $Q[$i] => (!defined $e ? undef : $e == 0 ? V($D[$i]) : 'Z') } @o };
  }
  elsif ($tn =~ /^XNOR-2$/)   { $gate->(sub { (grep { !defined } @_) ? undef : 1 - ($_[0] ^ $_[1]) }) }
  elsif ($tn =~ /^(NOT|Inverter|INV)/) { $gate->(sub { defined $_[0] ? 1 - $_[0] : undef }) }
  elsif ($tn =~ /^Buffer-1$/) { $gate->(sub { $_[0] }) }
  elsif ($tn =~ /^Buffer-\d+ T\.S\.$/) {
    # Tri-State-Treiber: OE/ (bzw. EN/) = 0 -> Q = D, OE/ = 1 -> Q hochohmig (Z), OE/ unbekannt -> X
    # Freigabe heisst OE/, EN/ oder EN; LOW-aktiv bei "/" im Namen oder Inversionskreis (G1) am Pin, sonst HIGH-aktiv
    my @D = bits($p, 'D'); my @Q = bits($p, 'Q'); my ($en) = grep { $_->{name} =~ /^(OE|EN)\/?$/ } @{ $dv->{t}{pins} };
    my $OE = $en ? $p->{ $en->{name} } : undef; my $low = $en && ($en->{name} =~ /\/$/ || $en->{inv}) ? 1 : 0;
    push @models, sub { my $e = V($OE); my @o; for my $i (0 .. $#Q) { push @o, $Q[$i] => (!defined $e ? undef : ($e == 1 - $low) ? V($D[$i]) : 'Z') } @o };
  }
  elsif ($tn =~ /^Mux-(\d+)x(\d+)( T\.S\.)?$/) {
    # Multiplexer (z. B. Mux-4x2 T.S. = 2 Teile mit je 4 Eingaengen): Teil k: kQ = kD[S], S = ..S1 S0;
    # EN mit Inversionskreis = LOW-aktiv; gesperrt -> Q hochohmig (T.S.) bzw. 0
    my ($n, $sec, $ts) = ($1, $2, $3); my @S = bits($p, 'S'); my ($en) = grep { $_->{name} =~ /^EN\/?$/ } @{ $dv->{t}{pins} };
    my $EN = $en ? $p->{ $en->{name} } : undef; my $low = $en && ($en->{name} =~ /\/$/ || $en->{inv}) ? 1 : 0;
    my @sects = map { my $k = $_; [ $p->{"${k}Q"}, [ map { $p->{"${k}D$_"} } 0 .. $n - 1 ] ] } 1 .. $sec;
    push @models, sub { my $s = bus_val(@S); my $e = defined $EN ? V($EN) : 1 - $low; my @o;
      for my $sc (@sects) { my ($q, $d) = @$sc; next unless defined $q;
        push @o, $q => (!defined $e ? undef : $e != 1 - $low ? ($ts ? 'Z' : 0) : !defined $s ? undef : V($d->[$s])) } @o };
  }
  elsif ($tn =~ /^Mux-(\d+)( wo\/EN| T\.S\.)?$/) {
    # Multiplexer mit einem Teil (Mux-4, Mux-8): Q = D[S], S = ..S1 S0; EN mit Inversionskreis = LOW-aktiv,
    # gesperrt -> Q = 1 (TestVectors.Dev von Mux-4/Mux-8: EN=1 -> Q=1 bei jedem D), T.S.: hochohmig
    my ($n, $ts) = ($1, ($2 // '') eq ' T.S.'); my @S = bits($p, 'S'); my @D = map { $p->{"D$_"} } 0 .. $n - 1; my $Q = $p->{Q};
    my ($en) = grep { $_->{name} =~ /^EN\/?$/ } @{ $dv->{t}{pins} }; my $EN = $en ? $p->{ $en->{name} } : undef;
    my $low = $en && ($en->{name} =~ /\/$/ || $en->{inv}) ? 1 : 0;
    push @models, sub { my $s = bus_val(@S); my $e = $en ? V($EN) : 1 - $low;
      ($Q => (!defined $e ? undef : $e != 1 - $low ? ($ts ? 'Z' : 1) : !defined $s ? undef : V($D[$s]))) };
  }
  elsif ($tn =~ /^Reg-(\d+)/) {
    # Register: steigende Flanke an CLK uebernimmt D, CLR = 1 loescht sofort (Typ "inv CLR": CLR = 0 loescht)
    my @D = bits($p, 'D'); my @Q = bits($p, 'Q'); my ($C, $CLR) = @$p{qw(CLK CLR)}; my $clr = $tn =~ /inv CLR/ ? 0 : 1; my $st;
    push @models, sub {
      if (defined $CLR && defined V($CLR) && V($CLR) == $clr) { $st = 0 } elsif (rising($C)) { $st = bus_val(@D) }
      my @o; for my $i (0 .. $#Q) { push @o, $Q[$i] => (defined $st ? ($st >> $i) & 1 : undef) } @o };
  }
  elsif ($tn =~ /^\+5V/)      { push @models, sub { ($outpin => 1) } }
  elsif ($tn =~ /^(Ground|GND$)/) { push @models, sub { ($outpin => 0) } }
  elsif ($tn =~ /D Flip Flop/) {
    my ($D, $C, $R, $S, $Q, $QN) = @$p{qw(D CLK R/ S/ Q Q/)}; my $st;
    # "n.i. RS" = nicht invertiert: S/ und R/ sind HIGH-aktiv trotz der Pinnamen (TestVectors.Dev des Typs: S/=1 R/=0 -> Q=1)
    my $act = $tn =~ /n\.i\./ ? 1 : 0;
    # "D Flip Flop En": Freigabe EN (HIGH-aktiv, LOW-aktiv bei EN/ oder Inversionskreis) - nur bei Freigabe uebernimmt die Flanke D
    my ($enp) = grep { $_->{name} =~ /^EN\/?$/ } @{ $dv->{t}{pins} }; my $EN = $enp ? $p->{ $enp->{name} } : undef; my $enlow = $enp && ($enp->{name} =~ /\/$/ || $enp->{inv}) ? 1 : 0;
    push @models, sub { if (defined $R && defined V($R) && V($R) == $act) { $st = 0 } elsif (defined $S && defined V($S) && V($S) == $act) { $st = 1 }
      elsif (rising($C)) { if (!defined $EN) { $st = V($D) } else { my $e = V($EN); $st = !defined $e ? undef : ($e xor $enlow) ? V($D) : $st } }
      return ((defined $Q ? ($Q => $st) : ()), (defined $QN ? ($QN => defined $st ? 1 - $st : undef) : ())) };
  }
  elsif ($tn =~ /^Counter-(\d+)/) {
    my @D = bits($p, 'D'); my @Q = bits($p, 'Q'); my $n = @Q; my $max = (1 << $n) - 1; my $st;
    my ($C, $LD, $CLR, $UP, $EN, $CO) = @$p{qw(CLK LD CLR UP EN CO)};
    push @models, sub {
      if (defined $CLR && (V($CLR) // 0) == 1) { $st = 0 }
      elsif (rising($C)) { if (defined $LD && defined V($LD) && V($LD) == 0) { $st = bus_val(@D) } elsif (!defined $EN || (defined V($EN) && V($EN) == 0)) { $st = defined $st ? ((V($UP) // 1) ? ($st + 1) & $max : ($st - 1) & $max) : undef } }
      my @o; for my $i (0 .. $#Q) { push @o, $Q[$i] => (defined $st ? ($st >> $i) & 1 : undef) }
      push @o, $CO => (defined $st ? ((V($UP) // 1) ? ($st == $max ? 0 : 1) : ($st == 0 ? 0 : 1)) : undef) if defined $CO;
      return @o };
  }
  elsif ($tn =~ /^Shift Reg-(\d+)/) {
    my @D = bits($p, 'D'); my @Q = bits($p, 'Q'); my $n = @Q; my $max = (1 << $n) - 1; my $st; my ($C, $LD, $SI) = @$p{qw(CLK LD SI)};
    push @models, sub {
      if (rising($C)) { if (defined $LD && defined V($LD) && V($LD) == 0) { $st = bus_val(@D) } elsif (defined $st && defined V($SI)) { $st = (($st << 1) | V($SI)) & $max } else { $st = undef } }
      my @o; for my $i (0 .. $#Q) { push @o, $Q[$i] => (defined $st ? ($st >> $i) & 1 : undef) } return @o };
  }
  elsif ($tn =~ /^Clock/) {
    my ($h, $l) = (($dv->{dev}{attrs}{37} // '') =~ /^(\d+),(\d+)$/) ? ($1, $2) : (10, 10); my $t0 = 0;
    push @models, sub { my $t = shift; ($outpin => (($t % ($h + $l)) < $h ? 1 : 0)) };
  }
  elsif ($tn eq 'Port Bidir' && $dv->{path} eq 'top') {
    # bidirektionaler Port der obersten Ebene: treibt nur, was --set vorgibt (0/1), sonst Z (nicht treiben)
    push @models, sub { my $t = shift; my $val = sched_val($key, $t, 'Z'); ($outpin => ($val eq 'Z' ? 'Z' : $val & 1)) };
  }
  elsif ($tn =~ /^(Binary Switch|Hex Keyboard)/ || ($tn eq 'Port In' && $dv->{path} eq 'top')) {
    my @Q = $tn =~ /Keyboard/ ? (bits($p, 'Q')) : ($outpin); my $init = 0;
    for my $i (0 .. $#Q) { my $lv = defined $Q[$i] ? $canon_info{ $Q[$i] }{level} : undef; $init |= (($lv // 0) << $i) }
    push @models, sub { my $t = shift; my $val = sched_val($key, $t, $init); my @o; for my $i (0 .. $#Q) { push @o, $Q[$i] => ($val >> $i) & 1 if defined $Q[$i] } @o };
  }
  elsif (grep({ $_->{name} eq '/WE' } @{ $dv->{t}{pins} }) && exists $p->{DI0} && exists $p->{DO0}) {
    my @A = bits($p, 'A'); my @DI = bits($p, 'DI'); my @DO = bits($p, 'DO'); my %mem; my $WE = $p->{'/WE'}; my $cur = '';
    push @models, sub { my $t = shift; my $a = bus_val(@A);
      if (defined $WE && defined V($WE) && V($WE) == 0 && defined $a) { my $d = bus_val(@DI); $mem{$a} = $d; my $txt = "R$a<=" . (defined $d ? sprintf("%02X", $d) : '??');
        if ($writes) { if (@wlog && $wlog[-1][1] == $t - 1) { $wlog[-1][1] = $t; push @{ $wlog[-1][2] }, $txt unless $wlog[-1][2][-1] eq $txt } else { push @wlog, [ $t, $t, [$txt], $key ] } } }
      my $val = defined $a ? $mem{$a} : undef; my @o; for my $i (0 .. $#DO) { push @o, $DO[$i] => (defined $val ? ($val >> $i) & 1 : undef) } @o };
  }
  elsif (LWcct::kid($dv->{t}{node}, 'e') && exists $p->{In0} && grep { $_->{out} } @{ $dv->{t}{pins} }) {   # Ausgaenge: Pins mit Ausgangsart in Pin-Reihenfolge (Namen beliebig, z. B. FAND)
    # PROM aus dem PLA/PROM-Wizard: Datenblock (e(r ..)): 8 Byte Kopf, dann je Ausgang Wertmaske + Unbekannt-Maske
    # (je 2^n Bit, Bit a = Adresse a, little endian). Geprueft an einem Wizard-PROM mit 5 Eingaengen und 24 Ausgaengen.
    my @A = bits($p, 'In'); my @O = map { $p->{ $_->{name} } } grep { $_->{out} } @{ $dv->{t}{pins} }; my $S = (1 << @A) / 8; $S = 1 if $S < 1;
    my $r = LWcct::kid(LWcct::kid($dv->{t}{node}, 'e'), 'r'); my $blob = substr($m->{raw}, $r->{blob}[0], $r->{blob}[1]);
    my (@val, @unk); for my $j (0 .. $#O) { $val[$j] = substr($blob, 8 + 2 * $S * $j, $S); $unk[$j] = substr($blob, 8 + 2 * $S * $j + $S, $S) }
    push @models, sub { my $a = bus_val(@A); my @o;
      for my $j (0 .. $#O) { next unless defined $O[$j]; push @o, $O[$j] => (!defined $a || vec($unk[$j], $a, 1)) ? undef : vec($val[$j], $a, 1) } @o };
  }
  elsif ($tn =~ /^(Port Out|Port In|Binary Probe|Hex Display|PROBE|Breakout)/) { }   # Breakout: Signale haengen schon per Netzname zusammen
  else { $unsupported .= "  nicht simuliert: $tn ($key)\n" }
}
# PROM-Ersatz (--rom): Adress- und Datennetze ueber ihre Namen in der obersten Ebene
for my $r (@roms) {
  my ($f, $al, $dl) = $r =~ /^(.+?)=([^:]+):(.+)$/ or die "--rom DATEI=A0,A1,..:D0,D1,..\n";
  open my $rh, '<', $f or die "ROM-Datei $f: $!\n"; my @mem = map { hex } (do { local $/; <$rh> } =~ /([0-9A-Fa-f]+)/g); close $rh;
  my $netof = sub { my $n = shift; for my $k (keys %netinfo) { my $i = $netinfo{$k}; return fnd($k) if $i->{path} eq 'top' && ($i->{name} // '') eq $n } die "--rom: Netz $n nicht gefunden\n" };
  my @A = map { $netof->($_) } split /,/, $al; my @D = map { $netof->($_) } split /,/, $dl;
  push @models, sub { my $a = bus_val(@A); my $w = defined $a ? $mem[$a] : undef; my @o; for my $i (0 .. $#D) { push @o, $D[$i] => (defined $w ? ($w >> $i) & 1 : undef) } @o };
  printf STDERR "PROM-Ersatz: %s, %d Woerter, %d Adress- und %d Datenleitungen\n", $f, scalar @mem, scalar @A, scalar @D;
}
print STDERR "Hinweis:\n$unsupported" if $unsupported;

# ---------------------------------------------------------------- Beobachtung
my %busdef;
for my $b (@buses) { my ($n, $ref, $pin, $a, $e) = $b =~ /^(\w+)=(.+?)\.([A-Za-z\/]+?)(\d+)\.\.(?:[A-Za-z\/]+)?(\d+)$/ or die "--bus NAME=REF.PIN0..PINn\n";
  my $d = LWcct::find_dev($top, $ref) or die "Bauteil $ref nicht gefunden\n"; my ($dv) = grep { $_->{dev} == $d } @devs;
  my $pins = $dv ? $dv->{pins} : do { my %h; my $t = LWcct::type_of($m, $d); for my $i (1 .. @{ $t->{pins} }) { my $nn = $top->{pin2net}{"$d->{id}.$i"}; $h{ $t->{pins}[$i - 1]{name} } = $nn ? fnd("top:N$nn->{id}") : undef } \%h };
  $busdef{$n} = [ map { $pins->{"$pin$_"} } $a .. $e ]; push @watch, $n unless grep { $_ eq $n } @watch }
sub resolve_sig {
  my $s = shift; return ['bus', $busdef{$s}] if $busdef{$s};
  if ($s =~ /^(.+)\.([^.]+)$/) { my $d = LWcct::find_dev($top, $1); if ($d) { my $no = LWcct::pin_no($m, $d, $2) // die "Pin $2 an $1 unbekannt\n"; my $nn = $top->{pin2net}{"$d->{id}.$no"} or die "Pin $s ist nicht angeschlossen\n"; return ['net', fnd("top:N$nn->{id}")] } }
  # mehrstufig: Instanz-IDs (hex) durch / getrennt, zuletzt Netzname oder N<id>, z. B. 1/5/N22 oder 1/fl_vd
  if ($s =~ m{^([0-9A-Fa-f]+(?:/[0-9A-Fa-f]+)*)/([^/]+)$}) { my ($p, $n) = ($1, $2);
    for my $k (keys %netinfo) { my $i = $netinfo{$k}; return ['net', fnd($k)] if $i->{path} eq "top/$p" && (($i->{name} // '') eq $n || $k eq "top/$p:$n") } }
  if ($s =~ m{^(\w+)/(.+)$}) { for my $k (keys %netinfo) { my $i = $netinfo{$k}; return ['net', fnd($k)] if $i->{path} eq "top/$1" && ($i->{name} // '') eq $2 } }
  for my $k (keys %netinfo) { my $i = $netinfo{$k}; return ['net', fnd($k)] if $i->{path} eq 'top' && ($i->{name} // '') eq $s }
  die "Signal '$s' nicht gefunden\n";
}
@watch = grep { defined } map { $_ } @watch;
unless (@watch) { my %seen; for my $k (sort keys %netinfo) { my $i = $netinfo{$k}; push @watch, $i->{name} if $i->{path} eq 'top' && defined $i->{name} && !$seen{ $i->{name} }++ } }
my @W = map { [ $_, resolve_sig($_) ] } @watch;
sub fmt { my $r = shift;
  if ($r->[0] eq 'bus') { my $x = bus_val(@{ $r->[1] }); return sprintf("%02X", $x) if defined $x; return (grep { !defined $_ || ($v{$_} // '') ne 'Z' } @{ $r->[1] }) ? '??' : 'ZZ' }
  my $x = $v{ $r->[1] }; defined $x ? $x : 'X' }

# Abtastung aus dem Clock ableiten
unless ($sample) { my ($cl) = grep { $_->{tname} =~ /^Clock/ } @devs; my ($h, $l) = $cl && (($cl->{dev}{attrs}{37} // '') =~ /^(\d+),(\d+)$/) ? ($1, $2) : (20, 20); $sample = ($h + $l) . "," . ($h + $l) }
my ($s0, $sd) = split /,/, $sample;

# ---------------------------------------------------------------- Lauf
printf "%6s  %s\n", 't', join('  ', map { sprintf "%-6s", $_->[0] } @W);
my $last = '';
# Fortschritt auf STDERR, hoechstens alle 30 s (LW_FORTSCHRITT_S nur fuer den Test); kurze Laeufe melden nichts
my ($fs, $t0) = ($ENV{LW_FORTSCHRITT_S} // 30, time); my $tf = $t0;
for my $t (0 .. $T) {
  if ($t && $t % 20 == 0 && time - $tf >= $fs) { $tf = time;
    printf STDERR "  lw-sim: t=%d von %d (%d %%)%s\n", $t, $T, 100 * $t / $T, $tf > $t0 ? do { my $r = ($tf - $t0) * ($T - $t) / $t; $r < 90 ? sprintf(', noch etwa %d s', $r) : sprintf(', noch etwa %d min', $r / 60 + 0.5) } : '' }
  my %drv;
  for my $f (@models) { my @o = $f->($t); while (@o) { my ($k, $x) = splice @o, 0, 2; next unless defined $k; push @{ $drv{$k} }, $x } }
  %pv = %v; my %nv;
  for my $k (keys %drv) {
    my @x = grep { !defined || $_ ne 'Z' } @{ $drv{$k} };          # hochohmige Treiber zaehlen nicht mit
    if (!@x) { $nv{$k} = 'Z'; next }
    my %u = map { (defined $_ ? $_ : 'X') => 1 } @x; my @u = keys %u; $nv{$k} = (@u == 1 && $u[0] ne 'X') ? $u[0] + 0 : undef;
    push @{ $conflict{$k} }, $t if exists $u{0} && exists $u{1};    # zwei aktive Treiber gegeneinander
  }
  %v = %nv;
  my $line = join('  ', map { sprintf "%-6s", fmt($_->[1]) } @W);
  if (($changes && $line ne $last) || (!$changes && $t >= $s0 && ($t - $s0) % $sd == 0)) { printf "%6d  %s\n", $t, $line }
  $last = $line;
}
if (%conflict) {
  print "\nBUSKONFLIKT (zwei aktive Treiber mit 0 und 1 am selben Netz):\n";
  for my $k (sort keys %conflict) { my @r; for my $t (@{ $conflict{$k} }) { if (@r && $r[-1][1] == $t - 1) { $r[-1][1] = $t } else { push @r, [ $t, $t ] } }
    printf "  %-12s %s\n", join('/', @{ $canon_info{$k}{names} || ['?'] }), join(', ', map { $_->[0] == $_->[1] ? "t=$_->[0]" : "t=$_->[0]..$_->[1]" } @r) }
}
if ($writes) { print "\nSchreibvorgaenge (/WE = 0):\n"; for my $w (@wlog) { printf "  t=%d..%d  %s\n", $w->[0], $w->[1], join(', ', @{ $w->[2] }) } }

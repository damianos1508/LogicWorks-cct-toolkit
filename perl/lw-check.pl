#!/usr/bin/perl
# lw-check: Verdrahtung pruefen
#   perl lw-check.pl <datei.cct> [--all]
# Prueft je Schaltung:
#   - Netze ohne Quelle (nur Eingaenge) oder mit mehreren Quellen (Ausgaenge gegeneinander)
#   - offene Eingaenge (Eingangspin ohne Netz)
#   - Netze mit nur einem Anschluss
#   - Busse: Breakout-Signal im falschen Netz, Signal fehlt in der Signalliste des Busses
# Quelle = Pin, der im Bauteiltyp als Ausgang markiert ist (z. B. NAND OUT, D-FF Q, Port In, Ground, +5V, Schalter).
use strict; use warnings; use FindBin; use lib $FindBin::Bin; use LWcct;
my $file = shift or die "Aufruf: perl lw-check.pl <datei.cct> [--all]\n";
my $all = grep { $_ eq '--all' } @ARGV;
my $m = LWcct::load($file); my $total = 0;
my %sink = map { $_ => 1 } ('Binary Probe', 'Hex Display', 'PROBE');
for my $c (@{ $m->{circuits} }) {
  next unless $all || $c->{owner} eq 'top';
  my @msg;
  # Namenlose Gattertypen (AND/NAND im 74181 aus 7400DEVS, Typgruppe 1 bzw. 2): letzter Pin = Ausgang (wie lw-sim)
  my (%nlmax, %nlout);
  for my $k (keys %{ $c->{pin2net} }) { my ($id, $no) = $k =~ /^(\w+)\.(\d+)$/ or next; my $d = $c->{dev}{$id} or next;
    next if LWcct::type_of($m, $d) || ($d->{type} // '') !~ /^[12]\s/; $nlmax{$id} = $no if $no > ($nlmax{$id} // 0) }
  $nlout{"$_.$nlmax{$_}"} = 1 for keys %nlmax;
  my $lab = sub { my $p = shift; my $d = $c->{dev}{ $p->{dev} }; $d ? LWcct::dev_label($d) . "(" . $d->{tname} . ")." . LWcct::pin_name($m, $d, $p->{pin}) : "?#$p->{dev}.$p->{pin}" };
  for my $n (@{ $c->{nets} }) {
    my @pins = @{ $n->{pins} }; next unless @pins;
    my @src = grep { my $d = $c->{dev}{ $_->{dev} }; my $pi = $d ? LWcct::pin_info($m, $d, $_->{pin}) : undef; ($pi && $pi->{out}) || $nlout{"$_->{dev}.$_->{pin}"} } @pins;
    my $name = $n->{name} // "N$n->{id}";
    if (@src == 0 && @pins > 1) { push @msg, "KEINE QUELLE   $name: " . join(", ", map { $lab->($_) } @pins) }
    elsif (@src > 1) {
      my $io = sub { my $p = shift; my $pi = LWcct::pin_info($m, $c->{dev}{ $p->{dev} }, $p->{pin}); $pi ? $pi->{io} : '1' };
      my %io = map { $io->($_) => 1 } @src;
      my @k = keys %io;
      # mehrere Tri-State-Ausgaenge an einem Netz sind ein Bus und erlaubt (Pin-Code 2 oder Typ "... T.S."),
      # ebenso ein bidirektionaler Port daran (die Gegenseite treibt von aussen ueber Tri-State)
      # Pin-Code 3 an einem Baustein (Typ mit eigener Schaltung) ist ein bidirektionaler Baustein-Pin (Port Bidir innen)
      my $bidi = sub { my $p = shift; return 0 unless $io->($p) eq '3'; my $t = LWcct::type_of($m, $c->{dev}{ $p->{dev} }); $t && LWcct::kid($t->{node}, 'E') ? 1 : 0 };
      my $ts = !grep { my $d = $c->{dev}{ $_->{dev} }; !($io->($_) eq '2' || $bidi->($_) || ($d->{tname} // '') =~ /T\.S\.|^Port Bidir$/) } @src;
      push @msg, "MEHRERE QUELLEN $name: " . join(", ", map { $lab->($_) } @src) unless $ts || (@k == 1 && $k[0] =~ /^[89]$/);   # mehrfach Ground bzw. +5V ist erlaubt
    }
    push @msg, "NUR 1 ANSCHLUSS $name: " . $lab->($pins[0]) if @pins == 1 && !@src;
  }
  for my $id (@{ $c->{devorder} }) {
    my $d = $c->{dev}{$id}; next if $nlmax{$id};
    my $t = LWcct::type_of($m, $d) or do { push @msg, "UNBEKANNTER TYP " . LWcct::dev_label($d); next };
    for my $i (1 .. @{ $t->{pins} }) {
      my $p = $t->{pins}[$i - 1]; next if $p->{out};
      push @msg, "OFFENER EINGANG " . LWcct::dev_label($d) . "($d->{tname})." . $p->{name} unless $c->{pin2net}{"$id.$i"} || $c->{pin2bus}{"$id.$i"};
    }
  }
  # Busse: ein Breakout-Signalpin muss im Netz seines Signalnamens liegen, und dieses Netz muss zum Bus gehoeren.
  # Der Signalname steht als Beschriftung am Pin-Anschluss (Breakout-Typen werden wiederverwendet), sonst gilt der Pinname.
  for my $id (@{ $c->{devorder} }) {
    my $d = $c->{dev}{$id}; next unless $d->{tname} eq 'Breakout'; my $t = LWcct::type_of($m, $d) or next;
    my $bus = $c->{pin2bus}{"$id.1"}; my %mem = map { $_->{id} => 1 } @{ $bus ? $bus->{members} : [] };
    for my $i (2 .. @{ $t->{pins} }) {
      my $n = $c->{pin2net}{"$id.$i"} or next;
      my ($pp) = grep { $_->{dev} eq $id && $_->{pin} == $i } @{ $n->{pins} }; my $sig = $pp->{label} // $t->{pins}[$i - 1]{name};
      push @msg, "BUS-NAME " . LWcct::dev_label($d) . " Signal $sig liegt im Netz " . ($n->{name} // "N$n->{id}") if ($n->{name} // '') ne $sig;
      push @msg, "BUS-INHALT Signal $sig (" . LWcct::dev_label($d) . ") fehlt in der Signalliste von Bus $bus->{id}" if $bus && !$mem{ $n->{id} };
    }
  }
  # Ein Signal darf nur einen Weg haben: nicht auf zwei Bussen und keine Leitung von Breakout zu Breakout (gleicher oder
  # anderer Bus). Gesehen 2026-12: Takt und Reset auf zwei Bussen, eine Leitung verband beide Breakouts.
  my $isbo = sub { my $d = $c->{dev}{ $_[0]{dev} }; $d && $d->{tname} eq 'Breakout' };
  for my $n (@{ $c->{nets} }) {
    my $name = $n->{name} // "N$n->{id}"; my %bus;
    for my $p (grep { $isbo->($_) } @{ $n->{pins} }) { my $b = $c->{pin2bus}{"$p->{dev}.1"} or next; $bus{ $b->{name} // $b->{id} } = 1 }
    push @msg, "BUS-DOPPELT Signal $name liegt auf Bus " . join(' und Bus ', sort keys %bus) . ": ein Signal gehoert auf genau einen Bus" if keys %bus > 1;
    for my $g (@{ $n->{groups} }) { my @b = grep { $isbo->($_) } @{ $g->{pins} };
      push @msg, "BUS-BRUECKE Signal $name: eine Leitung verbindet die Breakouts " . join(' und ', map { LWcct::dev_label($c->{dev}{ $_->{dev} }) } @b) if @b > 1 }
  }
  # KOORDINATE: LogicWorks speichert Koordinaten mit 16 Bit. Leitungsstuecke ausserhalb -32768..32767 gehen beim
  # Speichern verloren, die Verbindungen sind danach weg (gesehen bei einer Schaltung mit y bis 36000).
  if ($c->{owner} eq 'top') { my ($lo, $hi, $wo) = (0, 0, '');
    my $chk = sub { my ($v, $w) = @_; if ($v > $hi) { $hi = $v; $wo = $w } if ($v < $lo) { $lo = $v; $wo = $w } };
    for my $d (values %{ $c->{dev} }) { $chk->($_, LWcct::dev_label($d)) for $d->{x}, $d->{y} }
    for my $n (@{ $c->{nets} }, @{ $c->{buses} }) { my $r = LWcct::raw($m, $n->{node});
      while ($r =~ /\(=(?:\(G[0-9A-F]+\))?(-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+)\)/g) { $chk->(LWcct::hx($_), 'Leitung ' . ($n->{name} // "N$n->{id}")) for $1, $2, $3, $4 } }
    push @msg, "KOORDINATE $lo..$hi (bei $wo) liegt ausserhalb -32768..32767: LogicWorks verliert dort Leitungen" if $hi > 32767 || $lo < -32768 }
  print "== $c->{owner}: ", (@msg ? scalar(@msg) . " Hinweise" : "keine Auffaelligkeiten"), "\n";
  print "  $_\n" for @msg; $total += @msg;
}
# Leitungsenden am Pin (alle Ebenen) prueft die Java-Bibliothek. Ohne diese Pruefung bleibt eine Leitung neben dem Pin
# unentdeckt: lw-sim verbindet ueber die Netze und rechnet richtig, LogicWorks verbindet ueber die Lage und nicht.
my $jar = $ENV{LWCCT_JAR} // "$FindBin::Bin/../target/lwcct.jar";
my ($jp, @j); @j = map { s/\s+\z//r } <$jp> if -e $jar && open($jp, '-|', 'java', '-jar', $jar, 'check', $file);
if (@j && $j[-1] =~ /: ok$/) { print "== Leitungsenden am Pin: ok\n" }
elsif (@j && $j[-1] =~ /(\d+) Leitungsenden nicht am Pin/) { print "== Leitungsenden am Pin: $1 Hinweise\n"; print "  $_\n" for @j[0 .. $#j - 1]; $total += $1 }
else { print "== Leitungsenden NICHT geprueft: $jar fehlt oder java laeuft nicht. Bauen: mvn -q package -DskipTests\n" }
exit($total ? 1 : 0);

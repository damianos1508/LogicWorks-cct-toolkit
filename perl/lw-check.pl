#!/usr/bin/perl
# lw-check: Verdrahtung pruefen
#   perl lw-check.pl <datei.cct> [--all]
# Prueft je Schaltung:
#   - Netze ohne Quelle (nur Eingaenge) oder mit mehreren Quellen (Ausgaenge gegeneinander)
#   - offene Eingaenge (Eingangspin ohne Netz)
#   - Netze mit nur einem Anschluss
#   - Busse: Breakout-Signal im falschen Netz, Signal fehlt in der Signalliste des Busses, Signal auf zwei Bussen
#   - Koordinaten ausserhalb von 16 Bit und Leitungsenden neben dem Pin (letzteres mit target/lwcct.jar)
# Quelle = Pin, der im Bauteiltyp als Ausgang markiert ist (z. B. NAND OUT, D-FF Q, Port In, Ground, +5V, Schalter).
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use LWcct;
use List::Util qw(all max min);

my %option = LWcct::options('perl lw-check.pl <datei.cct> [--all]', 1, 'all');
my ($file) = @ARGV;
my $m      = LWcct::load($file);
my $total  = 0;
for my $circuit (grep { $option{all} || $_->{owner} eq 'top' } @{ $m->{circuits} }) {
  my @findings = check_circuit($circuit);
  print "== $circuit->{owner}: ", @findings ? @findings . ' Hinweise' : 'keine Auffaelligkeiten', "\n";
  print "  $_\n" for @findings;
  $total += @findings;
}
$total += check_wire_ends();
exit($total ? 1 : 0);

sub check_circuit {
  my ($circuit) = @_;
  my %last_pin = nameless_gates($circuit);
  return (
    (map { check_sources($circuit, $_, \%last_pin) } @{ $circuit->{nets} }),
    (map { check_inputs($circuit, $_) } grep { !$last_pin{ $_->{id} } } LWcct::devices($circuit)),
    (map { check_breakout($circuit, $_) } grep { $_->{tname} eq 'Breakout' } LWcct::devices($circuit)),
    (map { check_signal_path($circuit, $_) } @{ $circuit->{nets} }),
    $circuit->{owner} eq 'top' ? check_coordinates($circuit) : (),
  );
}

# Namenlose Gattertypen (AND/NAND im 74181 aus 7400DEVS, Typgruppe 1 bzw. 2) -> Nummer ihres letzten Pins, das ist
# der Ausgang (wie lw-sim)
sub nameless_gates {
  my ($circuit) = @_;
  my %last_pin;
  for my $pin (map { @{ $_->{pins} } } @{ $circuit->{nets} }) {
    my $device = $circuit->{dev}{ $pin->{dev} } or next;
    next if LWcct::type_of($m, $device) || $device->{type} !~ /^[12]\s/;
    $last_pin{ $pin->{dev} } = max($pin->{pin}, $last_pin{ $pin->{dev} } // 0);
  }
  return %last_pin;
}

# ---------------------------------------------------------------- Netze und Eingaenge
sub check_sources {
  my ($circuit, $net, $last_pin) = @_;
  my @pins    = @{ $net->{pins} };
  my @sources = grep { is_source($circuit, $_) || ($last_pin->{ $_->{dev} } // 0) == $_->{pin} } @pins;
  my $name    = LWcct::net_name($net);
  my $labels  = sub { join ', ', map { pin_label($circuit, $_) } @_ };
  return "NUR 1 ANSCHLUSS $name: " . $labels->(@pins) if @pins == 1 && !@sources;
  return "KEINE QUELLE   $name: " . $labels->(@pins)  if @pins > 1  && !@sources;
  return "MEHRERE QUELLEN $name: " . $labels->(@sources) if @sources > 1 && !may_share_net($circuit, @sources);
  return;
}

sub is_source {
  my ($circuit, $pin) = @_;
  my $info = type_pin($circuit, $pin);
  return $info && $info->{out};
}

sub type_pin {
  my ($circuit, $pin) = @_;
  my $device = $circuit->{dev}{ $pin->{dev} };
  return $device && LWcct::pin_info($m, $device, $pin->{pin});
}

# mehrere Quellen an einem Netz sind erlaubt: mehrfach Ground bzw. mehrfach +5V, oder lauter Tri-State-Ausgaenge (Bus)
sub may_share_net {
  my ($circuit, @sources) = @_;
  return 1 if all { is_tri_state($circuit, $_) } @sources;
  my @codes = map { pin_code($circuit, $_) } @sources;
  return $codes[0] =~ /^[89]$/ && all { $_ eq $codes[0] } @codes;
}

sub pin_code {
  my ($circuit, $pin) = @_;
  my $info = type_pin($circuit, $pin);
  return $info ? $info->{io} : '1';
}

# Tri-State: Pin-Art 2 oder Typ "... T.S."; ebenso ein bidirektionaler Port (die Gegenseite treibt von aussen).
# Pin-Art 3 an einem Baustein ist ein bidirektionaler Baustein-Pin (Port Bidir innen).
sub is_tri_state {
  my ($circuit, $pin) = @_;
  my $code = pin_code($circuit, $pin);
  return 1 if $code eq '2';
  my $device = $circuit->{dev}{ $pin->{dev} };
  return 1 if $device->{tname} =~ /T\.S\.|^Port Bidir$/;
  my $type = LWcct::type_of($m, $device);
  return $code eq '3' && $type && LWcct::is_subcircuit($type);
}

sub check_inputs {
  my ($circuit, $device) = @_;
  my $type = LWcct::type_of($m, $device) or return 'UNBEKANNTER TYP ' . LWcct::dev_label($device);
  my @findings;
  for my $number (1 .. @{ $type->{pins} }) {
    my $pin = $type->{pins}[ $number - 1 ];
    next if $pin->{out} || $circuit->{pin2net}{"$device->{id}.$number"} || $circuit->{pin2bus}{"$device->{id}.$number"};
    push @findings, 'OFFENER EINGANG ' . LWcct::dev_label($device) . "($device->{tname}).$pin->{name}";
  }
  return @findings;
}

sub pin_label {
  my ($circuit, $pin) = @_;
  my $device = $circuit->{dev}{ $pin->{dev} } or return "?#$pin->{dev}.$pin->{pin}";
  return LWcct::dev_label($device) . "($device->{tname})." . LWcct::pin_name($m, $device, $pin->{pin});
}

# ---------------------------------------------------------------- Busse
# Ein Breakout-Signalpin muss im Netz seines Signalnamens liegen, und dieses Netz muss zum Bus gehoeren. Der Signalname
# steht als Beschriftung am Pin-Anschluss (Breakout-Typen werden wiederverwendet), sonst gilt der Pinname.
sub check_breakout {
  my ($circuit, $device) = @_;
  my $label = LWcct::dev_label($device);
  my $bus   = $circuit->{pin2bus}{"$device->{id}.1"};
  my %member = map { $_->{id} => 1 } $bus ? @{ $bus->{members} } : ();
  my @findings;
  for my $number (2 .. @{ LWcct::type_of($m, $device)->{pins} }) {
    my $net   = $circuit->{pin2net}{"$device->{id}.$number"} or next;
    my ($pin) = grep { $_->{dev} eq $device->{id} && $_->{pin} == $number } @{ $net->{pins} };
    my $signal = $pin->{label} // LWcct::pin_name($m, $device, $number);
    push @findings, "BUS-NAME $label Signal $signal liegt im Netz " . LWcct::net_name($net)
      if ($net->{name} // '') ne $signal;
    push @findings, "BUS-INHALT Signal $signal ($label) fehlt in der Signalliste von Bus $bus->{id}"
      if $bus && !$member{ $net->{id} };
  }
  return @findings;
}

# Ein Signal darf nur einen Weg haben: nicht auf zwei Bussen und keine Leitung von Breakout zu Breakout (gleicher oder
# anderer Bus). Gesehen 2026-12: Takt und Reset auf zwei Bussen, eine Leitung verband beide Breakouts.
sub check_signal_path {
  my ($circuit, $net) = @_;
  my $name = LWcct::net_name($net);
  my (%buses, @findings);
  for my $breakout (breakouts($circuit, @{ $net->{pins} })) {
    my $bus = $circuit->{pin2bus}{"$breakout->{id}.1"} or next;
    $buses{ $bus->{name} // $bus->{id} } = 1;
  }
  push @findings, "BUS-DOPPELT Signal $name liegt auf Bus " . join(' und Bus ', sort keys %buses)
    . ': ein Signal gehoert auf genau einen Bus' if keys %buses > 1;
  for my $group (@{ $net->{groups} }) {
    my @connected = breakouts($circuit, @{ $group->{pins} });
    push @findings, "BUS-BRUECKE Signal $name: eine Leitung verbindet die Breakouts "
      . join(' und ', map { LWcct::dev_label($_) } @connected) if @connected > 1;
  }
  return @findings;
}

sub breakouts {
  my ($circuit, @pins) = @_;
  return grep { $_ && $_->{tname} eq 'Breakout' } map { $circuit->{dev}{ $_->{dev} } } @pins;
}

# ---------------------------------------------------------------- Lage
# LogicWorks speichert Koordinaten mit 16 Bit. Leitungsstuecke ausserhalb -32768..32767 gehen beim Speichern verloren,
# die Verbindungen sind danach weg (gesehen bei einer Schaltung mit y bis 36000).
sub check_coordinates {
  my ($circuit) = @_;
  my @places = map { [ LWcct::dev_label($_), $_->{x}, $_->{y} ] } LWcct::devices($circuit);
  for my $net (@{ $circuit->{nets} }, @{ $circuit->{buses} }) {
    push @places, map { [ 'Leitung ' . LWcct::net_name($net), @$_[ 0 .. 3 ] ] } LWcct::segments(LWcct::raw($m, $net->{node}));
  }
  my ($low, $high, $worst) = (0, 0, '');
  for my $place (@places) {
    my ($label, @coordinates) = @$place;
    $worst = $label if max(@coordinates) > $high || min(@coordinates) < $low;
    $high  = max($high, @coordinates);
    $low   = min($low, @coordinates);
  }
  return unless $high > 32767 || $low < -32768;
  return "KOORDINATE $low..$high (bei $worst) liegt ausserhalb -32768..32767: LogicWorks verliert dort Leitungen";
}

# Leitungsenden am Pin (alle Ebenen) prueft die Java-Bibliothek. Ohne diese Pruefung bleibt eine Leitung neben dem Pin
# unentdeckt: lw-sim verbindet ueber die Netze und rechnet richtig, LogicWorks verbindet ueber die Lage und nicht.
sub check_wire_ends {
  my $jar   = $ENV{LWCCT_JAR} // "$FindBin::Bin/../target/lwcct.jar";
  my @lines = -e $jar ? java_check($jar) : ();
  my $summary = pop @lines // '';
  if ($summary =~ /: ok$/) {
    print "== Leitungsenden am Pin: ok\n";
    return 0;
  }
  if ($summary =~ /(\d+) Leitungsenden nicht am Pin/) {
    print "== Leitungsenden am Pin: $1 Hinweise\n", map { "  $_\n" } @lines;
    return $1;
  }
  print "== Leitungsenden NICHT geprueft: $jar fehlt oder java laeuft nicht. Bauen: mvn -q package -DskipTests\n";
  return 0;
}

sub java_check {
  my ($jar) = @_;
  open my $java, '-|', 'java', '-jar', $jar, 'check', $file or return;
  my @lines = map { s/\s+\z//r } <$java>;
  close $java;    # Exit-Code 1 bei Hinweisen; ausgewertet wird die letzte Zeile
  return @lines;
}

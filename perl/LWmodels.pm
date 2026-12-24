package LWmodels;
# Verhalten der Bauteile fuer lw-sim: je Bauteil eine Funktion, die aus den Netzpegeln des vorigen Zeitschritts die
# neuen Pegel seiner Ausgaenge berechnet: $model->($zeit) -> (Netz => Pegel, ..), Netz undef = Pin nicht angeschlossen.
# Pegel: 0, 1, undef = X (unbekannt), 'Z' = hochohmig (kein Treiber aktiv). Eingaenge lesen Z wie X.
#
# Bauteil: { type, device, net => { Pinname -> Netz oder undef }, value_at => Funktion Zeit -> gesetzter Wert (Quellen),
#            on_write => Funktion (Zeit, Text) (RAM), data => Datenblock (PROM) }
use strict;
use warnings;
use LWcct;
use LWlogic;

my ($now, $before) = ({}, {});    # Netz -> Pegel im vorigen und vorvorigen Schritt

# Muster fuer den Typnamen -> Funktion, die das Modell baut; der erste Treffer zaehlt
my @BUILDERS = (
  [ qr/^NAND-?\d/                                       => sub { gate($_[0], \&all_high, 1) } ],
  [ qr/^AND-?\d+(?: \(\d-Inv\))?$/                      => sub { gate($_[0], \&all_high, 0) } ],
  [ qr/^OR-?\d+(?: \(\d-Inv\))?$/                       => sub { gate($_[0], \&any_high, 0) } ],
  [ qr/^NOR-?\d+(?: \(\d-Inv\))?$/                      => sub { gate($_[0], \&any_high, 1) } ],
  [ qr/^XOR-?\d+$/                                      => sub { gate($_[0], \&parity, 0) } ],
  [ qr/^XNOR-?\d+$/                                     => sub { gate($_[0], \&parity, 1) } ],
  [ qr/^(?:NOT|Inverter|INV)/                           => sub { gate($_[0], \&all_high, 1) } ],
  [ qr/^Buffer-1$/                                      => sub { gate($_[0], \&all_high, 0) } ],
  [ qr/^Buffer-\d+ T\.S\.$/                             => \&driver ],
  [ qr/^TSBUF4$/                                        => \&library_driver ],
  [ qr/^Mux-\d+(?:x\d+)?(?: wo\/EN| T\.S\.)?$/          => \&multiplexer ],
  [ qr/^Reg-\d/                                         => \&register ],
  [ qr/D Flip Flop/                                     => \&flip_flop ],
  [ qr/^Counter-\d/                                     => \&counter ],
  [ qr/^Shift Reg-\d/                                   => \&shift_register ],
  [ qr/^Clock/                                          => \&clock ],
  [ qr/^\+5V/                                           => sub { constant_level($_[0], 1) } ],
  [ qr/^(?:Ground|GND$)/                                => sub { constant_level($_[0], 0) } ],
  [ qr/^(?:Binary Switch|Hex Keyboard|Port In|Port Bidir)/ => \&source ],
);

# -> Modell oder undef, wenn es fuer den Typ keins gibt
sub model_for {
  my ($part) = @_;
  my ($builder) = map { $_->[1] } grep { $part->{type}{name} =~ $_->[0] } @BUILDERS;
  return $builder->($part) if $builder;
  return ram($part)  if exists $part->{net}{'/WE'} && exists $part->{net}{DI0} && exists $part->{net}{DO0};
  return prom($part) if defined $part->{data};
  return;
}

# ---------------------------------------------------------------- Pegel
sub advance {
  my ($next) = @_;
  ($before, $now) = ($now, $next);
  return;
}

# Pegel eines Netzes, Z bleibt sichtbar
sub net_state {
  my ($net) = @_;
  return defined $net ? $now->{$net} : undef;
}

sub level {
  my $level = defined $_[0] ? $now->{ $_[0] } : undef;
  return defined $level && $level eq 'Z' ? undef : $level;
}

sub is_level {
  my ($net, $wanted) = @_;
  my $level = level($net);
  return defined $level && $level == $wanted;
}

sub rising {
  my ($net) = @_;
  return is_level($net, 1) && defined $before->{$net} && $before->{$net} eq '0';
}

# Zahl aus mehreren Netzen (niederwertigstes zuerst), undef = mindestens ein Bit unbekannt
sub word {
  my $word = 0;
  for my $i (0 .. $#_) {
    my $bit = level($_[$i]) // return undef;
    $word |= $bit << $i;
  }
  return $word;
}

# Zahl auf Netze verteilen; 'Z' und undef gelten fuer alle
sub drive {
  my ($word, @nets) = @_;
  return map { $_ => $word } @nets if !defined $word || $word eq 'Z';
  return map { $nets[$_] => $word >> $_ & 1 } 0 .. $#nets;
}

# ---------------------------------------------------------------- Pins eines Bauteils
# Netze der Pins PREFIX0, PREFIX1, ..
sub numbered {
  my ($part, $prefix) = @_;
  my @nets;
  push @nets, $part->{net}{ $prefix . @nets } while exists $part->{net}{ $prefix . @nets };
  return @nets;
}

sub output_net {
  my ($part) = @_;
  my ($output) = grep { $_->{out} } @{ $part->{type}{pins} };
  return $output && $part->{net}{ $output->{name} };
}

# Freigabe-Pin -> Funktion: 1 aktiv, 0 gesperrt, undef unbekannt. LOW-aktiv bei "/" im Namen oder Inversionskreis (G1).
# Ohne solchen Pin immer aktiv.
sub enable {
  my ($part, $pattern) = @_;
  my ($pin) = grep { $_->{name} =~ $pattern } @{ $part->{type}{pins} };
  return sub { 1 } unless $pin;
  my $net    = $part->{net}{ $pin->{name} };
  my $active = $pin->{inv} || $pin->{name} =~ m{/$} ? 0 : 1;
  return sub {
    my $level = level($net);
    return defined $level ? $level == $active ? 1 : 0 : undef;
  };
}

# ---------------------------------------------------------------- Gatter
sub all_high {
  my $result = 1;
  for my $level (@_) {
    return 0 if defined $level && $level == 0;
    $result = undef unless defined $level;
  }
  return $result;
}

sub any_high {
  my $result = 0;
  for my $level (@_) {
    return 1 if defined $level && $level == 1;
    $result = undef unless defined $level;
  }
  return $result;
}

# XOR mit n Eingaengen: 1 bei ungerader Anzahl Einsen
sub parity {
  my $result = 0;
  for my $level (@_) {
    return undef unless defined $level;
    $result ^= $level;
  }
  return $result;
}

# Gatter; Eingaenge mit Inversionskreis (z. B. "AND-3 (2-Inv)") werden vorher invertiert.
# Verzoegerung 1; ein Bauteil-Attribut Delay.Dev (Attribut 37, z. B. "3") gilt als eigene Verzoegerung.
sub gate {
  my ($part, $function, $invert) = @_;
  my $output = output_net($part);
  my @inputs = map { [ $part->{net}{ $_->{name} }, $_->{inv} ] } grep { !$_->{out} } @{ $part->{type}{pins} };
  my $value  = sub {
    my @levels;
    for my $input (@inputs) {
      my $level = level($input->[0]);
      push @levels, defined $level && $input->[1] ? 1 - $level : $level;
    }
    my $result = $function->(@levels);
    return defined $result && $invert ? 1 - $result : $result;
  };
  my ($delay) = ($part->{device}{attrs}{37} // '') =~ /^(\d+)$/;
  return sub { return ($output => $value->()) } if ($delay // 1) <= 1;
  my @pending = (undef) x ($delay - 1);
  return sub {
    push @pending, $value->();
    return ($output => shift @pending);
  };
}

sub constant_level {
  my ($part, $level) = @_;
  my $output = output_net($part);
  return sub { return ($output => $level) };
}

# ---------------------------------------------------------------- Treiber und Multiplexer
# Freigabe aktiv -> Q = D, gesperrt -> hochohmig, unbekannt -> X
sub tri_state {
  my ($enable, $inputs, $outputs) = @_;
  return sub {
    my $on = $enable->();
    return drive(defined $on ? 'Z' : undef, @$outputs) unless $on;
    return map { $outputs->[$_] => level($inputs->[$_]) } 0 .. $#$outputs;
  };
}

sub driver {
  my ($part) = @_;
  return tri_state(enable($part, qr{^(?:OE|EN)/?$}), [ numbered($part, 'D') ], [ numbered($part, 'Q') ]);
}

# Treiber aus der 74xx-Bibliothek (in 74_244/74_245): PIN1-4 -> PIN5-8, PIN9 = Freigabe, LOW-aktiv (gleiches Symbol und
# gleiche Pin-Art wie OE/ am Buffer-4 T.S.)
sub library_driver {
  my ($part) = @_;
  my $enable_net = $part->{net}{PIN9};
  my $enable = sub { my $level = level($enable_net); return defined $level ? 1 - $level : undef };
  return tri_state($enable, [ @{ $part->{net} }{ map { "PIN$_" } 1 .. 4 } ], [ @{ $part->{net} }{ map { "PIN$_" } 5 .. 8 } ]);
}

# Q = D[S], S = ..S1 S0; mehrere Teile (Mux-4x2) haben Pins 1D0.. -> 1Q, 2D0.. -> 2Q. Gesperrt: T.S. hochohmig, sonst
# Q = 1 (TestVectors.Dev von Mux-4/Mux-8: EN=1 -> Q=1 bei jedem D).
sub multiplexer {
  my ($part) = @_;
  my (undef, $sections) = $part->{type}{name} =~ /^Mux-(\d+)(?:x(\d+))?/;
  my @select   = numbered($part, 'S');
  my $enable   = enable($part, qr{^EN/?$});
  my $disabled = $part->{type}{name} =~ /T\.S\.$/ ? 'Z' : 1;
  my @sections = map { [ $part->{net}{"${_}Q"}, numbered($part, "${_}D") ] } $sections ? 1 .. $sections : '';
  return sub {
    my $on     = $enable->();
    my $select = word(@select);
    my @levels;
    for my $section (@sections) {
      my ($output, @inputs) = @$section;
      push @levels, $output => !defined $on ? undef : !$on ? $disabled : defined $select ? level($inputs[$select]) : undef;
    }
    return @levels;
  };
}

# ---------------------------------------------------------------- Speicher
# steigende Flanke an CLK uebernimmt D, CLR = 1 loescht sofort (Typ "inv CLR": CLR = 0 loescht)
sub register {
  my ($part) = @_;
  my ($clock, $clear) = @{ $part->{net} }{qw(CLK CLR)};
  my @inputs   = numbered($part, 'D');
  my @outputs  = numbered($part, 'Q');
  my $clear_at = $part->{type}{name} =~ /inv CLR/ ? 0 : 1;
  my $state;
  return sub {
    if    (is_level($clear, $clear_at)) { $state = 0 }
    elsif (rising($clock))              { $state = word(@inputs) }
    return drive($state, @outputs);
  };
}

# "n.i. RS" = nicht invertiert: S/ und R/ sind HIGH-aktiv trotz der Pinnamen (TestVectors.Dev des Typs: S/=1 R/=0 -> Q=1)
# "D Flip Flop En": nur bei Freigabe EN uebernimmt die Flanke D; ein offener EN-Pin gilt als Freigabe
sub flip_flop {
  my ($part) = @_;
  my ($data, $clock, $reset, $set, $output, $inverted) = @{ $part->{net} }{qw(D CLK R/ S/ Q Q/)};
  my $active = $part->{type}{name} =~ /n\.i\./ ? 1 : 0;
  my $enable = grep({ m{^EN/?$} && defined $part->{net}{$_} } keys %{ $part->{net} }) ? enable($part, qr{^EN/?$}) : sub { 1 };
  my $state;
  return sub {
    if    (is_level($reset, $active)) { $state = 0 }
    elsif (is_level($set, $active))   { $state = 1 }
    elsif (rising($clock)) {
      my $on = $enable->();
      $state = defined $on ? $on ? level($data) : $state : undef;
    }
    return ($output => $state, $inverted => defined $state ? 1 - $state : undef);
  };
}

# CLR = 1 loescht sofort; an der Flanke laedt LD = 0, sonst zaehlt EN = 0 (oder offen) aufwaerts bzw. mit UP = 0 abwaerts.
# CO = 0 beim letzten Zaehlerstand.
sub counter {
  my ($part) = @_;
  my ($clock, $load, $clear, $up, $enable, $carry) = @{ $part->{net} }{qw(CLK LD CLR UP EN CO)};
  my @inputs  = numbered($part, 'D');
  my @outputs = numbered($part, 'Q');
  my $highest = (1 << @outputs) - 1;
  my $state;
  return sub {
    my $counts_up = level($up) // 1;
    if (is_level($clear, 1)) { $state = 0 }
    elsif (rising($clock)) {
      if (is_level($load, 0)) { $state = word(@inputs) }
      elsif (defined $state && (!defined $enable || is_level($enable, 0))) {
        $state = $state + ($counts_up ? 1 : -1) & $highest;
      }
    }
    my $last = $counts_up ? $highest : 0;
    return (drive($state, @outputs), $carry => defined $state ? $state == $last ? 0 : 1 : undef);
  };
}

# an der Flanke laedt LD = 0, sonst schiebt SI nach Q0
sub shift_register {
  my ($part) = @_;
  my ($clock, $load, $serial) = @{ $part->{net} }{qw(CLK LD SI)};
  my @inputs  = numbered($part, 'D');
  my @outputs = numbered($part, 'Q');
  my $highest = (1 << @outputs) - 1;
  my $state;
  return sub {
    if (rising($clock)) {
      my $next = level($serial);
      $state = is_level($load, 0) ? word(@inputs) : defined $state && defined $next ? ($state << 1 | $next) & $highest : undef;
    }
    return drive($state, @outputs);
  };
}

# RAM (A*, DI*, DO*, /WE): schreibt, solange /WE = 0 und die Adresse bekannt ist
sub ram {
  my ($part) = @_;
  my ($write_enable, $on_write) = ($part->{net}{'/WE'}, $part->{on_write});
  my @address = numbered($part, 'A');
  my @inputs  = numbered($part, 'DI');
  my @outputs = numbered($part, 'DO');
  my %memory;
  return sub {
    my ($time) = @_;
    my $address = word(@address);
    if (defined $address && is_level($write_enable, 0)) {
      my $data = $memory{$address} = word(@inputs);
      $on_write->($time, "R$address<=" . (defined $data ? sprintf '%02X', $data : '??'));
    }
    return drive(defined $address ? $memory{$address} : undef, @outputs);
  };
}

# PROM: Ausgaenge = Pins mit Ausgangsart in Pin-Reihenfolge (Namen beliebig)
sub prom {
  my ($part) = @_;
  my @address = numbered($part, 'In');
  my @outputs = map { $part->{net}{ $_->{name} } } grep { $_->{out} } @{ $part->{type}{pins} };
  my @tables  = LWlogic::prom_outputs($part->{data}, scalar @outputs, scalar @address);
  return sub {
    my $address = word(@address);
    return drive(undef, @outputs) unless defined $address;
    return map {
      $outputs[$_] => vec($tables[$_]{unknown}, $address, 1) ? undef : vec($tables[$_]{values}, $address, 1)
    } 0 .. $#outputs;
  };
}

# PROM-Ersatz: Worte aus einer Datei an Netzen der Schaltung
sub word_table {
  my ($words, $address, $outputs) = @_;
  return sub {
    my $index = word(@$address);
    return drive(defined $index ? $words->[$index] : undef, @$outputs);
  };
}

# ---------------------------------------------------------------- Quellen
# HIGH- und LOW-Zeit eines Clock-Bauteils (Attribut 37 = Delay.Dev), () ohne Attribut
sub clock_times {
  my ($device) = @_;
  return ($device->{attrs}{37} // '') =~ /^(\d+),(\d+)$/;
}

sub clock {
  my ($part) = @_;
  my $output = output_net($part);
  my ($high, $low) = clock_times($part->{device});
  ($high, $low) = (10, 10) unless $high && $low;
  return sub { return ($output => $_[0] % ($high + $low) < $high ? 1 : 0) };
}

# Schalter, Tastatur, Port In und Port Bidir der obersten Ebene
sub source {
  my ($part) = @_;
  my @outputs  = $part->{type}{name} =~ /^Hex Keyboard/ ? numbered($part, 'Q') : output_net($part);
  my $value_at = $part->{value_at};
  return sub { return drive($value_at->($_[0]), @outputs) };
}

1;

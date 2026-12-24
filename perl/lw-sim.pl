#!/usr/bin/perl
# lw-sim: Zeitsimulation einer LogicWorks-Schaltung (1 Zeiteinheit Verzoegerung je Bauteil)
#
#   perl lw-sim.pl <datei.cct> [Optionen]
#     --time N                 Simulationsdauer (Standard 800)
#     --set REF=V@T[,V@T...]   Quelle setzen: REF = Port-In-/Port-Bidir-Name, Bauteilname oder #id (Schalter, Keyboard);
#                              V = 0/1, Z (nicht treiben) bzw. Hex-Ziffer bei Keyboards.  Beispiel: --set "#3=0@0,1@100"
#     --bus NAME=REF.PIN0..PINn   Bus aus Pins bilden (niederwertigstes Bit zuerst), z. B. --bus DI=#5.Q0..Q7
#     --watch A,B,...          beobachtete Signale: Netzname, REF.PIN, Busname oder INST/Netzname (z. B. 14/nWE)
#     --sample START,STEP      Werte ab START alle STEP Zeiteinheiten ausgeben (Standard: aus dem Clock)
#     --changes                jede Aenderung der beobachteten Signale ausgeben
#     --writes                 Schreibvorgaenge in RAM-Bausteinen protokollieren
#     --rom DATEI=A0,A1,..:D0,D1,..   PROM-Ersatz: liest eine raw-hex-Datei (ein Wort je Adresse) und treibt die
#                              Netze D0.. (Netznamen) abhaengig von den Adressnetzen A0..; Verzoegerung 1
#
# Unterstuetzte Bauteile: siehe LWmodels.pm; dazu Unterschaltungen und namenlose Gatter aus 7400DEVS.
# Zwei aktive Treiber am selben Netz werden als Buskonflikt gemeldet.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use List::Util qw(max uniq);
use LWcct;
use LWlogic;
use LWmodels;
use LWunion;

use constant {
  SAMPLE_STEP      => 40,    # Abtastung ohne Clock
  PROGRESS_SECONDS => 30,    # Fortschritt auf STDERR hoechstens so oft
  PROGRESS_STEP    => 20,    # Uhr nur alle 20 Zeiteinheiten lesen
};

my $usage  = 'perl lw-sim.pl <datei.cct> [Optionen]  (siehe Kopf der Datei)';
my %option = LWcct::options($usage, 1, 'time=i', 'set=s@', 'bus=s@', 'watch=s@', 'sample=s', 'changes', 'writes', 'rom=s@');
my $duration = $option{time} // 800;
my $m        = LWcct::load($ARGV[0]);
my $top      = $m->{top} or die "Keine oberste Schaltung gefunden\n";

my $sets = LWunion->new;
my (%net, @parts);    # net: "Pfad:N<id>" -> { name, level, path }; parts: Bauteile aller Ebenen
flatten($top, 'top', {});
my %info     = canonical_nets();
my %schedule = schedules(@{ $option{set} // [] });
my (@writes, %last_write);    # [Beginn, Ende, [Texte]]; dazu der letzte Eintrag je Bauteil
my @models   = (part_models(), map { rom_model($_) } @{ $option{rom} // [] });
my %bus      = buses(@{ $option{bus} // [] });
my @watched  = map { { name => $_, nets => $bus{$_} // [ signal_net($_) ], is_bus => exists $bus{$_} } } watched_names();
my ($first_sample, $sample_step) = sampling();

my %conflicts = simulate();    # Netz -> Zeitpunkte
report_conflicts();
report_writes() if $option{writes};

# ---------------------------------------------------------------- Hierarchie aufloesen
# $outer: Portname -> aeusseres Netz
sub flatten {
  my ($circuit, $path, $outer) = @_;
  for my $net (@{ $circuit->{nets} }) {
    my $key = "$path:N$net->{id}";
    $sets->find($key);
    $net{$key} = { name => $net->{name}, level => $net->{level}, path => $path };
  }
  for my $device (LWcct::devices($circuit)) {
    my $type = LWcct::type_of($m, $device) // nameless_gate($circuit, $device) // next;
    my %pins;
    for my $number (1 .. @{ $type->{pins} }) {
      my $net = $circuit->{pin2net}{"$device->{id}.$number"};
      $pins{ $type->{pins}[ $number - 1 ]{name} } = $net ? "$path:N$net->{id}" : undef;
    }
    if ($type->{name} =~ /^Port (?:In|Out|Bidir)$/ && $path ne 'top') {
      join_port($circuit, $device, $pins{PIN1} // $pins{PORT}, $outer);    # PORT: Ports aus 74xx-Bibliotheken
      next;
    }
    if (my $inner = LWcct::circuit_for_instance($m, $device)) {
      flatten($inner, "$path/$device->{id}", \%pins);
      next;
    }
    push @parts, { key => "$path.$device->{id}", path => $path, device => $device, type => $type, net => \%pins };
  }
  return;
}

# Namenlose Gattertypen (z. B. im 74181 aus 7400DEVS): Typgruppe 1 = AND, 2 = NAND; letzter Pin = Ausgang
# (am Datenblatt des 74181 geprueft)
sub nameless_gate {
  my ($circuit, $device) = @_;
  my ($group) = $device->{type} =~ /^([12])\s/ or return;
  my $output = max(0, map { /^\Q$device->{id}\E\.(\d+)$/ ? $1 : () } keys %{ $circuit->{pin2net} });
  my @inputs = map { { name => "IN$_", out => 0 } } 1 .. $output - 1;
  return { name => ($group eq '1' ? 'AND-' : 'NAND-') . @inputs, pins => [ @inputs, { name => 'OUT', out => 1 } ] };
}

# Port innen mit dem aeusseren Netz verbinden; ein Port ohne Namen heisst wie sein Netz (74181 aus 7400DEVS)
sub join_port {
  my ($circuit, $device, $inside, $outer) = @_;
  return unless defined $inside;
  my $name = $device->{name} // $circuit->{pin2net}{"$device->{id}.1"}{name};
  my $outside = defined $name ? $outer->{$name} : undef;
  $sets->join_sets($inside, $outside) if defined $outside;
  return;
}

# Bauteile auf die verbundenen Netze umstellen -> verbundenes Netz -> { names, level (oberste Ebene) }
sub canonical_nets {
  for my $pins (map { $_->{net} } @parts) {
    $_ = $sets->find($_) for grep { defined } values %$pins;
  }
  my %info;
  for my $key (sort keys %net) {
    my $net  = $net{$key};
    my $info = $info{ $sets->find($key) } //= { names => [] };
    my $is_top = $net->{path} eq 'top';
    push @{ $info->{names} }, ($is_top ? '' : "$net->{path}:") . $net->{name} if defined $net->{name};
    $info->{level} //= $net->{level} if $is_top;
  }
  return %info;
}

# ---------------------------------------------------------------- Modelle
sub part_models {
  my (@models, @unsupported);
  for my $part (@parts) {
    my $type = $part->{type};
    next if $type->{name} =~ /^(?:Port Out|Binary Probe|Hex Display|PROBE|Breakout)/;    # treiben nichts
    $part->{value_at} = value_at($part);
    $part->{on_write} = sub { log_write($part, @_) };
    $part->{data}     = LWcct::blob($m, LWlogic::prom_data_node($type)) if $type->{node} && LWlogic::is_prom($type);
    if (my $model = LWmodels::model_for($part)) { push @models, $model }
    else { push @unsupported, "  nicht simuliert: $type->{name} ($part->{key})\n" }
  }
  print STDERR "Hinweis:\n", @unsupported if @unsupported;
  return @models;
}

# --set REF=V@T,.. -> Bauteil -> [[Zeit, Wert], ..]
sub schedules {
  my @settings = @_;
  my %schedule;
  for my $setting (@settings) {
    my ($reference, $list) = $setting =~ /^(.+?)=(.+)$/ or die "--set erwartet REF=V\@T,...\n";
    my @events;
    for my $event (split /,/, $list) {
      my ($value, $time) = $event =~ /^([0-9A-Fa-f]+|Z)(?:@(\d+))?$/ or die "Fehler in --set $setting\n";
      push @events, [ $time // 0, $value eq 'Z' ? 'Z' : hex $value ];
    }
    my $device = LWcct::find_dev($top, $reference) or die "Quelle '$reference' nicht gefunden\n";
    $schedule{"top.$device->{id}"} = [ sort { $a->[0] <=> $b->[0] } @events ];
  }
  return %schedule;
}

# Wert einer Quelle ueber die Zeit (Aufruf mit steigenden Zeiten). Anfangswert: gespeicherter Pegel ihrer Netze,
# ein Port Bidir treibt nur, was --set vorgibt.
sub value_at {
  my ($part) = @_;
  my $value = 'Z';
  if ($part->{type}{name} ne 'Port Bidir') {
    my @nets = map { $part->{net}{ $_->{name} } } grep { $_->{out} } @{ $part->{type}{pins} };
    $value = 0;
    for my $i (grep { defined $nets[$_] } 0 .. $#nets) {
      $value |= ($info{ $nets[$i] }{level} // 0) << $i;
    }
  }
  my @events = @{ $schedule{ $part->{key} } // [] };
  return sub {
    my ($time) = @_;
    $value = (shift @events)->[1] while @events && $events[0][0] <= $time;
    return $value;
  };
}

# --rom DATEI=A0,..:D0,..: Adress- und Datennetze ueber ihre Namen in der obersten Ebene
sub rom_model {
  my ($rom) = @_;
  my ($file, $address, $data) = $rom =~ /^(.+?)=([^:]+):(.+)$/ or die "--rom DATEI=A0,A1,..:D0,D1,..\n";
  my @words = LWcct::hex_words($file);
  my ($inputs, $outputs) = map {
    [ map { net_named('top', $_) // die "--rom: Netz $_ nicht gefunden\n" } split /,/ ]
  } $address, $data;
  printf STDERR "PROM-Ersatz: %s, %d Woerter, %d Adress- und %d Datenleitungen\n",
    $file, scalar @words, scalar @$inputs, scalar @$outputs;
  return LWmodels::word_table(\@words, $inputs, $outputs);
}

# ---------------------------------------------------------------- Beobachtung
# Netz einer Ebene ueber Namen oder N<id>; undef, wenn es keins gibt
sub net_named {
  my ($path, $name) = @_;
  my ($key) = grep { $net{$_}{path} eq $path && ($net{$_}{name} // '') eq $name } sort keys %net;
  $key //= "$path:$name" if exists $net{"$path:$name"};
  return defined $key ? $sets->find($key) : undef;
}

# Netz an einem Pin der obersten Ebene; undef, wenn er nicht angeschlossen ist
sub net_at_pin {
  my ($device, $pin) = @_;
  my $number = LWcct::pin_no($m, $device, $pin) // die "Pin $pin an " . LWcct::dev_label($device) . " unbekannt\n";
  my $net    = $top->{pin2net}{"$device->{id}.$number"};
  return $net ? $sets->find("top:N$net->{id}") : undef;
}

# --bus NAME=REF.PIN0..PINn -> Name -> [Netze, niederwertigstes zuerst]
sub buses {
  my @definitions = @_;
  my %bus;
  for my $definition (@definitions) {
    my ($name, $reference, $pin, $first, $last) = $definition =~ m{^(\w+)=(.+?)\.([A-Za-z/]+?)(\d+)\.\.(?:[A-Za-z/]+)?(\d+)$}
      or die "--bus NAME=REF.PIN0..PINn\n";
    my $device = LWcct::find_dev($top, $reference) or die "Bauteil $reference nicht gefunden\n";
    $bus{$name} = [ map { net_at_pin($device, "$pin$_") } $first .. $last ];
  }
  return %bus;
}

# Namen aus --watch, dazu alle Busse; ohne Angabe alle benannten Netze der obersten Ebene
sub watched_names {
  my @names = uniq((map { split /,/ } @{ $option{watch} // [] }), map { /^(\w+)=/ } @{ $option{bus} // [] });
  return @names if @names;
  return uniq grep { defined } map { $net{$_}{name} } grep { $net{$_}{path} eq 'top' } sort keys %net;
}

sub signal_net {
  my ($signal) = @_;
  if (my ($reference, $pin) = $signal =~ /^(.+)\.([^.]+)$/) {
    my $device = LWcct::find_dev($top, $reference);
    return net_at_pin($device, $pin) // die "Pin $signal ist nicht angeschlossen\n" if $device;
  }
  # Instanz-Nummern (hex) durch / getrennt, zuletzt Netzname oder N<id>, z. B. 1/5/N22 oder 1/fl_vd
  my ($path, $name) = $signal =~ m{^([0-9A-Fa-f]+(?:/[0-9A-Fa-f]+)*)/(.+)$};
  my $net = defined $path ? net_named("top/$path", $name) : undef;
  return $net // net_named('top', $signal) // die "Signal '$signal' nicht gefunden\n";
}

# Abtastung START,STEP; ohne --sample einmal je Takt
sub sampling {
  if (defined $option{sample}) {
    my ($start, $step) = $option{sample} =~ /^(\d+),(\d+)$/ or die "--sample START,STEP\n";
    die "--sample: STEP ab 1\n" if $step < 1;
    return ($start, $step);
  }
  my ($clock) = grep { $_->{type}{name} =~ /^Clock/ } @parts;
  my ($high, $low) = $clock ? LWmodels::clock_times($clock->{device}) : ();
  my $period = ($high // 0) + ($low // 0) || SAMPLE_STEP;
  return ($period, $period);
}

sub show {
  my ($signal) = @_;
  my @nets = @{ $signal->{nets} };
  return LWmodels::net_state($nets[0]) // 'X' unless $signal->{is_bus};
  my $word = LWmodels::word(@nets);
  return sprintf '%02X', $word if defined $word;
  return (grep { (LWmodels::net_state($_) // '') ne 'Z' } @nets) ? '??' : 'ZZ';
}

# ---------------------------------------------------------------- Lauf
sub simulate {
  printf "%6s  %s\n", 't', join '  ', map { sprintf '%-6s', $_->{name} } @watched;
  my ($last_line, %conflicts) = ('');
  my $progress = progress();
  for my $time (0 .. $duration) {
    $progress->($time) if $time % PROGRESS_STEP == 0;
    my %drivers;
    for my $model (@models) {
      my @driven = $model->($time);
      while (@driven) {
        my ($net, $level) = splice @driven, 0, 2;
        push @{ $drivers{$net} }, $level if defined $net;
      }
    }
    my %next;
    for my $net (keys %drivers) {
      ($next{$net}, my $conflict) = resolve(@{ $drivers{$net} });
      push @{ $conflicts{$net} }, $time if $conflict;
    }
    LWmodels::advance(\%next);
    my $line = join '  ', map { sprintf '%-6s', show($_) } @watched;
    my $due  = $option{changes} ? $line ne $last_line : $time >= $first_sample && ($time - $first_sample) % $sample_step == 0;
    printf "%6d  %s\n", $time, $line if $due;
    $last_line = $line;
  }
  return %conflicts;
}

# Pegel aus mehreren Treibern -> (Pegel, 0 gegen 1?); hochohmige Treiber zaehlen nicht mit
sub resolve {
  my %driven;
  for my $level (@_) {
    $driven{ $level // 'X' } = 1;
  }
  delete $driven{Z};
  my ($level, @others) = keys %driven;
  return ('Z', 0) unless defined $level;
  return (@others || $level eq 'X' ? undef : $level, exists $driven{0} && exists $driven{1});
}

# Fortschritt langer Laeufe; kurze melden nichts (LW_FORTSCHRITT_S nur fuer den Test)
sub progress {
  my $pause = $ENV{LW_FORTSCHRITT_S} // PROGRESS_SECONDS;
  my $begin = time;
  my $last  = $begin;
  return sub {
    my ($step) = @_;
    my $clock = time;
    return if !$step || $clock - $last < $pause;
    $last = $clock;
    my $rest = ($clock - $begin) * ($duration - $step) / $step;
    printf STDERR "  lw-sim: t=%d von %d (%d %%)%s\n", $step, $duration, 100 * $step / $duration,
      $clock == $begin ? '' : $rest < 90 ? sprintf(', noch etwa %d s', $rest) : sprintf(', noch etwa %d min', $rest / 60 + 0.5);
    return;
  };
}

# ---------------------------------------------------------------- Berichte
sub report_conflicts {
  return unless %conflicts;
  print "\nBUSKONFLIKT (zwei aktive Treiber mit 0 und 1 am selben Netz):\n";
  for my $net (sort keys %conflicts) {
    my @ranges;
    for my $time (@{ $conflicts{$net} }) {
      if (@ranges && $ranges[-1][1] == $time - 1) { $ranges[-1][1] = $time }
      else                                        { push @ranges, [ $time, $time ] }
    }
    printf "  %-12s %s\n", join('/', @{ $info{$net}{names} }) || '?',
      join(', ', map { $_->[0] == $_->[1] ? "t=$_->[0]" : "t=$_->[0]..$_->[1]" } @ranges);
  }
  return;
}

# Schreibvorgaenge eines RAM in aufeinanderfolgenden Zeitschritten gehoeren zusammen
sub log_write {
  my ($part, $time, $text) = @_;
  return unless $option{writes};
  my $last = $last_write{ $part->{key} };
  if (!$last || $last->[1] != $time - 1) {
    push @writes, $last_write{ $part->{key} } = [ $time, $time, [$text] ];
    return;
  }
  $last->[1] = $time;
  push @{ $last->[2] }, $text unless $last->[2][-1] eq $text;
  return;
}

sub report_writes {
  print "\nSchreibvorgaenge (/WE = 0):\n";
  printf "  t=%d..%d  %s\n", @$_[ 0, 1 ], join ', ', @{ $_->[2] } for @writes;
  return;
}

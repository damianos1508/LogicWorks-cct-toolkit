#!/usr/bin/perl
# lw-delay: Verzoegerung von Gattern als Bauteil-Attribut Delay.Dev (Attribut 37) eintragen.
#   perl lw-delay.pl <ein.cct> <aus.cct> --type NAME[,NAME..] [--rule ge|N]
#   --type:   nur Gatter in diesen Bausteinen (Typ-Schaltung und alle Instanzkopien); "top" = oberste Ebene
#   --rule ge (Standard): Stufen in Zellen der Kurs-Tabelle GateEquivalents, wie lw-pfad --ge:
#            AND/OR/NOR bis 4, NAND bis 8 Eingaenge = 1; breiter = Baum (AND-5 = 2, AND-8 = 2, OR-8 = 2);
#            XOR-n = ceil(log2 n) (XOR-8 = 3); mit Inversionskreis an einem Eingang +1 (Inv davor).
#   --rule N: alle Gatter bekommen N.
# LogicWorks speichert die Verzoegerung eines Bauteils so: (\x83(\x8437)(G1041002)(g<len> "<wert>)); ohne Attribut
# gilt die Standardverzoegerung des Bauteils. lw-sim liest das Attribut ebenfalls.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use LWcct;
use LWlogic;

my $usage  = 'perl lw-delay.pl <ein.cct> <aus.cct> --type NAME[,NAME] [--rule ge|N]';
my %option = LWcct::options($usage, 2, 'type=s', 'rule=s');
my ($in, $out) = @ARGV;
die "Aufruf: $usage\n" unless defined $option{type};
my $rule = $option{rule} // 'ge';
die "--rule: ge oder eine Zahl ab 1, nicht '$rule'\n" unless $rule =~ /^(?:ge|[1-9]\d*)$/;
LWcct::refuse_overwrite($out, $in);

my $m      = LWcct::load($in);
my %wanted = map { $_ => 1 } split /,/, $option{type};
my (@edits, %count);
for my $circuit (@{ $m->{circuits} }) {
  my $name = circuit_name($circuit);
  next unless defined $name && $wanted{$name};
  set_delays($circuit, $name);
  set_delays_in_copies($circuit, $name) if $circuit->{owner} =~ /^type:/;
}
LWcct::save($out, LWcct::apply_edits($m->{raw}, @edits));
print "  $_ ($count{$_}x)\n" for sort keys %count;
printf "geschrieben: %s (%d Verzoegerungen eingetragen)\n", $out, scalar @edits;

# Name des Bausteins, dessen Schaltung das ist; 'top' fuer die oberste Ebene
sub circuit_name {
  my ($circuit) = @_;
  my ($kind, $id) = split /:/, $circuit->{owner};
  return 'top' if $kind eq 'top';
  my $type = $kind eq 'type' ? $m->{types}{$id} : LWcct::type_of($m, $m->{top}{dev}{$id} // return);
  return $type && $type->{name};
}

sub delay_of {
  my ($type) = @_;
  return unless LWlogic::gate_kind($type->{name}) || $type->{name} =~ /^(?:NOT|Inv)/;
  return $rule if $rule ne 'ge';
  return LWlogic::gate_stages($type->{name}, LWlogic::inverted_inputs($type)) if LWlogic::gate_kind($type->{name});
  return 1;
}

sub set_delays {
  my ($circuit, $name) = @_;
  for my $device (LWcct::devices($circuit)) {
    my $type  = LWcct::type_of($m, $device) or next;
    my $delay = delay_of($type) // next;
    my $counter  = LWcct::kid($device->{node}, 'z');
    my $position = $counter ? $counter->{end} : $device->{node}{start} + length "(<$device->{id}";
    add_delay($device->{node}, $position, $delay, "$name: $type->{name} = $delay");
  }
  return;
}

# Instanzkopien (pro Bauteil der obersten Ebene: (E(G20000)..) mit einem Eintrag (<id ...) je innerem Bauteil):
# dieselbe Verzoegerung auch dort eintragen, damit LogicWorks sie sicher pro Instanz findet.
sub set_delays_in_copies {
  my ($circuit, $name) = @_;
  for my $instance (grep { $_->{tname} eq $name } LWcct::devices($m->{top})) {
    for my $record (LWcct::kids(LWcct::kid($instance->{node}, 'E'), '<')) {
      my ($id)   = LWcct::atoms($record);
      my $device = $circuit->{dev}{$id}                or next;
      my $type   = LWcct::type_of($m, $device)         or next;
      my $delay  = delay_of($type) // next;
      my $label  = LWcct::dev_name($instance);
      add_delay($record, $record->{start} + length "(<$id", $delay, "$name (Instanz $label): Eintraege");
    }
  }
  return;
}

# eine schon eingetragene Verzoegerung bleibt
sub add_delay {
  my ($node, $position, $delay, $label) = @_;
  return if grep { (LWcct::at(LWcct::kid($_, LWcct::ATTRIBUTE_ID)) // '') eq '37' } LWcct::kids($node, LWcct::ATTRIBUTE);
  push @edits, [ $position, 0, LWcct::delay_attr($delay) ];
  $count{$label}++;
  return;
}

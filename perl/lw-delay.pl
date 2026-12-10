#!/usr/bin/perl
# lw-delay: Verzoegerung von Gattern als Bauteil-Attribut Delay.Dev (Attribut 37) eintragen.
#   perl lw-delay.pl <in.cct> <out.cct> --type NAME[,NAME..] [--rule ge|N]
#   --type:   nur Gatter in diesen Bausteinen (Typ-Schaltung und alle Instanzkopien); "top" = oberste Ebene
#   --rule ge (Standard): Stufen in Zellen der Kurs-Tabelle GateEquivalents, wie lw-pfad --ge:
#            AND/OR/NOR bis 4, NAND bis 8 Eingaenge = 1; breiter = Baum (AND-5 = 2, AND-8 = 2, OR-8 = 2);
#            XOR-n = ceil(log2 n) (XOR-8 = 3); mit Inversionskreis an einem Eingang +1 (Inv davor).
#   --rule N: alle Gatter bekommen N.
# LogicWorks speichert die Verzoegerung eines Bauteils so: (\x83(\x8437)(G1041002)(g<len> "<wert>)); ohne Attribut
# gilt die Standardverzoegerung des Bauteils. lw-sim liest das Attribut ebenfalls.
use strict; use warnings; use FindBin; use lib $FindBin::Bin; use LWcct;
my @a = grep { !/^--/ } @ARGV; my ($in, $out) = @a; my %o;
for (my $i = 0; $i < @ARGV; $i++) { $o{$1} = $ARGV[++$i] if $ARGV[$i] =~ /^--(type|rule)$/ }
die "Aufruf: perl lw-delay.pl <in.cct> <out.cct> --type NAME[,NAME] [--rule ge|N]\n" unless $out && $o{type};
die "Ausgabe darf nicht die Eingabe sein\n" if lc $in eq lc $out;
my $regel = $o{rule} // 'ge'; my %typ = map { $_ => 1 } split /,/, $o{type};
my $m = LWcct::load($in);
sub stufen { my ($tn, $inv) = @_;
  if ($tn =~ /^(NAND|AND|NOR|OR)-?(\d+)/) { my ($g, $n) = ($1, $2); my $max = $g eq 'NAND' ? 8 : 4; my $s = 0; my $k = 1; while ($k < $n) { $k *= $max; $s++ } return ($s || 1) + ($inv ? 1 : 0) }
  if ($tn =~ /^XN?OR-?(\d+)/) { my $n = $1; my $s = 0; $s++ while (1 << $s) < $n; return ($s || 1) + ($inv ? 1 : 0) }
  if ($tn =~ /^(NOT|Inv)/) { return 1 } return undef }
my (@ins, %anz);
for my $c (@{ $m->{circuits} }) {
  my $own = $c->{owner}; my $name;
  if ($own eq 'top') { $name = 'top' }
  elsif ($own =~ /^type:(.*)/) { my $k = $1; my ($t) = grep { $_->{key} eq $k } values %{ $m->{types} }; $name = $t && $t->{name} }
  elsif ($own =~ /^inst:(\w+)/) { my $d = $m->{top}{dev}{$1}; my $t = $d && LWcct::type_of($m, $d); $name = $t && $t->{name} }
  next unless defined $name && $typ{$name};
  for my $d (values %{ $c->{dev} }) { my $t = LWcct::type_of($m, $d) or next; my $inv = grep { $_->{inv} && !$_->{out} } @{ $t->{pins} };
    my $s = $regel eq 'ge' ? stufen($t->{name}, $inv) : (stufen($t->{name}, 0) ? $regel : undef); next unless defined $s;
    my $raw = LWcct::raw($m, $d->{node}); next if $raw =~ /\(\x83\(\x8437\)/;   # schon gesetzt
    my $z = LWcct::kid($d->{node}, 'z'); my $pos = $z ? $z->{end} : $d->{node}{start} + length("(<$d->{id}");
    $pos++ while !$z && substr($m->{raw}, $pos, 1) =~ /[0-9A-Fa-f]/;
    push @ins, [ $pos, sprintf("(\x83(\x8437)(G1041002)(g%X \"%s))", length($s), $s) ]; $anz{"$name: $t->{name} = $s"}++ } }
# Instanzkopien (pro Bauteil der obersten Ebene: (E(G20000)..) mit einem Eintrag (<id ...) je innerem Bauteil):
# dieselbe Verzoegerung auch dort eintragen, damit LogicWorks sie sicher pro Instanz findet.
for my $c (grep { $_->{owner} =~ /^type:/ } @{ $m->{circuits} }) {
  my ($k) = $c->{owner} =~ /^type:(.*)/; my ($t) = grep { $_->{key} eq $k } values %{ $m->{types} }; next unless $t && $typ{ $t->{name} };
  my %d; for my $d (values %{ $c->{dev} }) { my $tt = LWcct::type_of($m, $d) or next; my $inv = grep { $_->{inv} && !$_->{out} } @{ $tt->{pins} };
    my $s = $regel eq 'ge' ? stufen($tt->{name}, $inv) : (stufen($tt->{name}, 0) ? $regel : undef); $d{ $d->{id} } = $s if defined $s }
  for my $td (values %{ $m->{top}{dev} }) { my $tt = LWcct::type_of($m, $td) or next; next unless $tt->{name} eq $t->{name};
    my $e = LWcct::kid($td->{node}, 'E') or next;
    for my $rec (grep { $_->{tag} eq '<' } @{ $e->{kids} }) { my ($id) = substr($m->{raw}, $rec->{start}, 12) =~ /^\(<([0-9A-F]+)/ or next;
      my $s = $d{$id} // next; next if LWcct::raw($m, $rec) =~ /\(\x83\(\x8437\)/;
      push @ins, [ $rec->{start} + 2 + length($id), sprintf("(\x83(\x8437)(G1041002)(g%X \"%s))", length($s), $s) ]; $anz{"$t->{name} (Instanz $td->{name}): Eintraege"}++ } } }
my $r = $m->{raw}; substr($r, $_->[0], 0) = $_->[1] for sort { $b->[0] <=> $a->[0] } @ins;
open my $h, '>:raw', $out or die "$out: $!\n"; print $h $r; close $h; LWcct::load($out);
print "  $_ ($anz{$_}x)\n" for sort keys %anz; printf "geschrieben: %s (%d Verzoegerungen eingetragen)\n", $out, scalar @ins;

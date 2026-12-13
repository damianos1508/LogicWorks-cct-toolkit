#!/usr/bin/perl
# lw-baustein: aus einer Schaltung mit Port In / Port Out einen Baustein (Unterschaltung) machen und als Typ in
# eine Zieldatei einfuegen. Danach laesst er sich mit lw-build wie jedes Bauteil setzen:  gate X1 NAME PIN=NETZ ...
#
#   perl lw-baustein.pl <ziel.cct> <block.cct> <NAME> <aus.cct> [--left "p1 p2 .."] [--right "q1 q2 .."] [--symbol LIB.clf]
#   --symbol: Symbol und Pins des Eintrags NAME aus der Bibliothek (z. B. nach lw-clf extract), sonst ein Rechteck.
#
#   Symbol: Rechteck, Eingaenge (Port In) links, Ausgaenge (Port Out) rechts, von oben nach unten in der Reihenfolge
#   der Ports im Block (nach y, dann x) oder wie mit --left/--right angegeben. Pins im Abstand 140 auf dem 70er-Raster.
#   Die Blockschaltung wird als Typ-Schaltung eingebettet (so speichert LogicWorks Unterschaltungen).
#   Typverweise (X ..) der Blockschaltung werden auf die Typen der Zieldatei umgeschluesselt; fehlende Typen (auch
#   weitere Bausteine = Verschachtelung) werden mitkopiert. Gibt es NAME schon in der Zieldatei, bricht das Werkzeug ab.
use strict; use warnings; use FindBin; use lib $FindBin::Bin; use LWcct; use LWlib;

my @a = grep { !/^--/ } @ARGV; my %opt; for (my $i = 0; $i < @ARGV; $i++) { $opt{$1} = $ARGV[++$i] if $ARGV[$i] =~ /^--(left|right|bidir|symbol)$/ }
@a = (); for (my $i = 0; $i < @ARGV; $i++) { if ($ARGV[$i] =~ /^--/) { $i++; next } push @a, $ARGV[$i] }
my ($zf, $bf, $NAME, $out) = @a;
die "Aufruf: perl lw-baustein.pl <ziel.cct> <block.cct> <NAME> <aus.cct> [--left \"..\"] [--right \"..\"]\n" unless $out;
LWcct::nicht_ueberschreiben($out, $zf, $bf);
die "Ausgabe darf nicht die Zieldatei sein\n" if lc $zf eq lc $out;
my $T = LWcct::load($zf); my $B = LWcct::load($bf);
# Bauteilnummern lueckenlos machen (1..N): LogicWorks liest die Instanzkopie einer Unterschaltung nur, wenn die Bauteile
# darin ohne Luecke nummeriert sind (sonst "code 3217" bzw. "unrecognized data items, code 3221" - geprueft 14.11.2026:
# ein geloeschter Port oder Tastkopf in der Blockschaltung reicht). Umbenannt werden die Koepfe (<id ..) der Bauteile,
# Taktereignisse (A0 3(Y id ..)) und die Anschluesse (Y id pin) in den Netzen dieser Ebene.
{ my $c = $B->{top}; my @ids = sort { hex $a <=> hex $b } keys %{ $c->{dev} };
  my %nid; my $k = 0; $nid{$_} = sprintf('%X', ++$k) for @ids;
  if (grep { $nid{$_} ne $_ } @ids) {
    my $raw = $B->{raw}; my @ed;
    for my $id (@ids) { my $n = $c->{dev}{$id}{node}; my $t = substr($raw, $n->{start}, $n->{end} - $n->{start});
      $t =~ s/^\(<\Q$id\E(?=[(\s])/(<$nid{$id}/; $t =~ s/\(A0 3\(Y\Q$id\E /(A0 3(Y$nid{$id} /g; push @ed, [ $n->{start}, $n->{end}, $t ] }
    for my $net (@{ $c->{nets} }) { my $n = $net->{node}; my $t = substr($raw, $n->{start}, $n->{end} - $n->{start});
      $t =~ s/\(Y([0-9A-F]+) ([0-9A-F]+)\)/'(Y' . ($nid{$1} \/\/ $1) . " $2)"/ge; push @ed, [ $n->{start}, $n->{end}, $t ] }
    substr($raw, $_->[0], $_->[1] - $_->[0]) = $_->[2] for sort { $b->[0] <=> $a->[0] } @ed;
    $B = LWcct::load_raw($raw, $bf); printf "  Bauteile lueckenlos nummeriert (%d Bauteile, hoechste Nummer vorher %s)\n", scalar @ids, $ids[-1] } }
die "Typ $NAME gibt es in $zf schon\n" if grep { $_->{name} eq $NAME } values %{ $T->{types} };
my $H = \&LWcct::hxs;

# ---------------------------------------------------------------- Ports des Blocks
my (@in, @outp, @bi);
for my $d (sort { $a->{y} <=> $b->{y} || $a->{x} <=> $b->{x} } values %{ $B->{top}{dev} }) {
  my $t = LWcct::type_of($B, $d) or next;
  if ($t->{name} eq 'Port In') { push @in, $d->{name} // die "Port In ohne Namen (#$d->{id})\n" }
  elsif ($t->{name} eq 'Port Out') { push @outp, $d->{name} // die "Port Out ohne Namen (#$d->{id})\n" }
  elsif ($t->{name} eq 'Port Bidir') { push @bi, $d->{name} // die "Port Bidir ohne Namen (#$d->{id})\n" } }
if ($opt{bidir}) { my @l = split ' ', $opt{bidir}; my %h = map { $_ => 1 } @bi; die "--bidir: $_ ist kein Port Bidir\n" for grep { !$h{$_} } @l; die "--bidir: nicht alle Port Bidir genannt\n" unless @l == @bi; @bi = @l }
if ($opt{left})  { my @l = split ' ', $opt{left};  my %h = map { $_ => 1 } @in;   die "--left: $_ ist kein Port In\n"  for grep { !$h{$_} } @l; die "--left: nicht alle Port In genannt\n"  unless @l == @in;   @in = @l }
if ($opt{right}) { my @l = split ' ', $opt{right}; my %h = map { $_ => 1 } @outp; die "--right: $_ ist kein Port Out\n" for grep { !$h{$_} } @l; die "--right: nicht alle Port Out genannt\n" unless @l == @outp; @outp = @l }
die "Block hat keine Ports\n" unless @in || @outp || @bi;
# Bidirektionale Ports (Pin-Code 3 wie bei Bausteinen aus Port Bidir, z. B. ein Bidir-Register aus einer eigenen .clf) stehen links oben,
# darunter die Eingaenge; in der Pinliste kommen sie nach den Ausgaengen und zaehlen zu den Ausgaengen.

# ---------------------------------------------------------------- Typen umschluesseln
my %used = LWlib::used_keys($T);
# Zuordnung ueber Name UND Pin-Lage: es gibt gleichnamige Typen mit anderer Pin-Lage (Port In 3E 1 Pin rechts, 3E 3/3E 6 Pin links);
# nur nach Namen griff die Hash-Reihenfolge zufaellig eine Variante, und die Leitungen innen endeten neben dem Pin (gefunden 08.12.2026).
my $tsig = sub { my $t = shift; join ",", $t->{name}, map { "$_->{name}:$_->{x},$_->{y},$_->{dir}" } @{ $t->{pins} } };
my %tkey; $tkey{ $tsig->($_) } //= $_->{key} for sort { $a->{key} cmp $b->{key} } values %{ $T->{types} };
my %map; my ($prim, $subs) = ('', '');          # B-Schluessel -> T-Schluessel; neue Typen (einfach / Unterschaltung)
sub remap_x { my ($m, $node) = @_;                # Rohtext eines Knotens mit umgeschluesselten (X..)-Verweisen
  my $txt = LWcct::raw($m, $node); my $base = $node->{start}; my @x;
  LWcct::walk($node, sub { push @x, $_[0] if $_[0]{tag} eq 'X' });
  for my $x (sort { $b->{start} <=> $a->{start} } @x) { my $k = LWcct::normkey(LWcct::at($x));
    need_type($m, $k); substr($txt, $x->{start} - $base, $x->{end} - $x->{start}) = "(X$map{$k})" }
  return $txt }
sub need_type { my ($m, $k) = @_; return if $map{$k};
  my $t = $m->{types}{$k} or die "Typ [$k] im Block nicht gefunden\n";
  if (my $tk = $tkey{ $tsig->($t) }) { $map{$k} = $tk; return }
  my ($g) = split ' ', $k; my $i = 1; $i++ while $used{$g}{$i}; $used{$g}{$i} = 1; my $nk = "$g " . sprintf('%X', $i);
  $map{$k} = $nk; $tkey{ $tsig->($t) } = $nk;
  my $issub = LWcct::kid($t->{node}, 'E') ? 1 : 0;
  my $txt = $issub ? remap_x($m, $t->{node}) : LWcct::raw($m, $t->{node});
  $txt =~ s/\(U[0-9A-F]+ [0-9A-F]+\)/(U$nk)/ or die "Typ $t->{name}: kein (U..)\n";
  if ($issub) { $subs .= $txt } else { $prim .= $txt }
  printf "  Typ mitkopiert: %-20s [%s] -> [%s]%s\n", $t->{name}, $k, $nk, $issub ? '  (Baustein)' : '' }

my $BF = $B->{root}{kids}[0]; my ($BE) = grep { $_->{tag} eq 'E' } @{ $BF->{kids} } or die "Block ohne Schaltung (E)\n";
my $etxt = remap_x($B, $BE);
# Druckeinstellungen (b) der obersten Ebene gehoeren nicht in eine Typ-Schaltung
{ my $e = LWcct::parse($etxt)->{kids}[0]; my @b = grep { $_->{tag} eq 'b' } @{ $e->{kids} };
  for my $n (sort { $b->{start} <=> $a->{start} } @b) { substr($etxt, $n->{start}, $n->{end} - $n->{start}) = '' } }

# ---------------------------------------------------------------- Symbol
my @left = (@bi, @in); my $n = @left > @outp ? scalar @left : scalar @outp;
my $Hh = 350 + ($n - 1) * 140 + 224;                                  # wie die AutoSym-Symbole von LogicWorks
my ($ml) = sort { $b <=> $a } map { length } @left, '';  my ($mr) = sort { $b <=> $a } map { length } @outp, '';
my $px = ($ml + $mr) * 6 + 24; my $pt = int(length($NAME) * 7.5 + 12); $px = $pt if $pt > $px;
$px = 10 * int(($px + 9) / 10); my $W = $px * 14;
my ($L, $Tp) = (470, 170); my ($R, $Bt) = ($L + $W / 14 + 1, $Tp + $Hh / 14);
my $frame = pack 'n4', $Tp, $L, $Bt, $R;
my $KG = "\xA1\x03\xE6\x00\x04KGOL\xA1\x03\xE7\x00\x04KGOL";
my $txt = sub { my ($y, $x, $al, $s) = @_; "\xA1\x0F\x9B" . pack('n', 14 + length $s) . 'LOGK' . pack('n3', $y, $x, $al) . "\x00\x20" . pack('n', length $s) . $s };
my @lab; my @pins;
my @bipins;
for my $i (0 .. $#bi)   { my $y = 350 + $i * 140; push @lab, $txt->($Tp + $y / 14, $L + 5, 1, $bi[$i]);
  push @bipins, "(7(W0 " . $H->($y) . ")(\x883)(I2)(\x958C)" . LWcct::str_tag('h', $bi[$i]) . ")" }
for my $i (0 .. $#in)   { my $y = 350 + ($i + @bi) * 140; push @lab, $txt->($Tp + $y / 14, $L + 5, 1, $in[$i]);
  push @pins, "(7(W0 " . $H->($y) . ")(\x880)(I2)(\x958C)" . LWcct::str_tag('h', $in[$i]) . ")" }
for my $i (0 .. $#outp) { my $y = 350 + $i * 140; push @lab, $txt->($Tp + $y / 14, $R - 5, 3, $outp[$i]);
  push @pins, "(7(W" . $H->($W) . " " . $H->($y) . ")(\x881)(\x958C)" . LWcct::str_tag('h', $outp[$i]) . ")" }
push @pins, @bipins;
my $pict = "\x00\x00" . $frame . "\x11\x01" . "\x01\x00\x0A" . $frame . "\x0A" . ("\x00" x 8) . "\x34" . $frame . "\x38" . $KG .
  "\x2C\x00\x08\x00\x00\x05Arial" . "\xA1\x0F\x9F\x00\x0ALOGKArial\x00" . "\x04\x00" . "\x0D\x00\x09" . "\xA1\x0F\x9E\x00\x06LOGK\x00\x00" .
  "\x0E\x00\x00\x00\x21" . "\xA1\x0F\x9D\x00\x08LOGK\xAA\x00\x00\x00" . "\x0F\x00\x00\x00\x1E" . "\xA1\x0F\x9C\x00\x08LOGK\xAA\x00\x00\x01" .
  join($KG, @lab) . "\x04\x01\x0D\x00\x0C" . $txt->($Tp, int(($L + $R) / 2), 2, $NAME) . "\xFF";
my $attr = sub { my ($an, $g, $v) = @_; "(\x83(\x85" . LWcct::str_tag('g', $an) . ")(G$g)" . (defined $v ? LWcct::str_tag('g', $v) : '') . ")" };
my $stamp = sprintf '%d', time + 2082844800;                          # Mac-Zeit wie bei LogicWorks
my $attrs = $attr->('DateStamp.Symbol', 8000, $stamp) . $attr->('AutoSym.Bottom', 8002) . $attr->('AutoSym.Top', 8002) .
  $attr->('AutoSym.Right', 8002, join('', map { "$_ " } reverse @outp)) . $attr->('AutoSym.Left', 8002, join('', map { "$_ " } reverse @bi, @in)) .
  $attr->('Restrict', 8002, '0');
my $g = 0x48; my $gi = 1;   # Gruppe 48 = Unterschaltung (wie alle von LogicWorks erzeugten Bausteine); eine andere Gruppe bringt mit Instanzkopie "unrecognized data items, Code 304A"
 $gi++ while $used{ sprintf '%X', $g }{$gi}; my $key = sprintf('%X %X', $g, $gi);
my $lid = sprintf '%X', 0x3A000000 + (time % 0xFFFFFF);
my $type = "(8(l$lid)(m0)" . LWcct::str_tag('j', $NAME) . "(U$key)(c(r" . sprintf('%X', length $pict) . " $pict))" .
  "(\x9B" . join(' ', map { $H->($_ * 14) } $L, $Tp, $R, $Bt) . ")" . $attrs .
  "(9" . sprintf('%X %X %X', scalar(@pins), scalar(@in), scalar(@outp) + scalar(@bi)) . join('', @pins) . ")" . $etxt . ")";
if ($opt{symbol}) {                                                    # Symbol und Pins aus einer Bibliothek statt Rechteck
  my ($l, $sn) = LWlib::find_type($NAME, $opt{symbol}) or die "$NAME nicht in $opt{symbol}\n";
  ($type) = LWlib::convert($l, $sn, $gi, sprintf(q{%X}, $g)); substr($type, -1, 0) = $etxt }

# ---------------------------------------------------------------- einfuegen und schreiben
my $raw = $T->{raw};
my $F = $T->{root}{kids}[0]; my ($E) = grep { $_->{tag} eq 'E' } @{ $F->{kids} } or die "Zieldatei ohne Schaltung (E)\n";
substr($raw, $E->{start}, 0) = $subs . $type;                        # Bausteine ans Ende der Typliste (nach ihren Teiltypen)
substr($raw, LWlib::type_pos($T), 0) = $prim if length $prim;         # einfache Typen vor den ersten Typ
open my $o, '>:raw', $out or die "$out: $!\n"; print $o $raw; close $o;
LWcct::load($out);                                                    # Probe: laesst sich die Datei wieder lesen?
printf "geschrieben: %s  (Baustein %s [%s], %d Eingaenge, %d Ausgaenge, Symbol %d x %d)\n", $out, $NAME, $key, scalar @in, scalar @outp, $W, $Hh;
print "  links:  @in\n  rechts: @outp\n";

#!/usr/bin/perl
# lw-prom: PROM-Typ (wie vom PLA/PROM-Wizard) mit Inhalt aus einer raw-hex-Datei in eine Schaltung einfuegen.
#   perl lw-prom.pl <ziel.cct> <daten.hex> <NAME> <aus.cct> [--template DATEI.cct --template-type TYP]
# Vorlage: ein vom Wizard erzeugter PROM mit gleicher Adress- und Wortbreite (eine eigene
# Datei, in der ein mit dem Wizard erzeugter PROM steckt; ohne Vorlage geht --new). Uebernommen werden Symbol, Pins und
# Datenkopf; ersetzt werden Name (im Typ und im Symboltitel, gleiche Laenge wie der Vorlagenname noetig), Gruppen-
# nummer und der Datenblock: 8 Byte Kopf, dann je Ausgang j Wertmaske und Unbekannt-Maske (je 2^n Bit, Bit a =
# Adresse a, little endian) - so liest es auch lw-sim. Danach mit lw-build setzen:  gate MC NAME In0=.. Out0=..
# raw-hex: ein Wort je Adresse ab 0, Hexziffern, beliebige Trennzeichen (wie beim Wizard).
use strict; use warnings; use FindBin; use lib $FindBin::Bin; use LWcct; use LWlib;
my @a; my %o;
for (my $i = 0; $i < @ARGV; $i++) { if ($ARGV[$i] =~ /^--(template|template-type|outputs|inputs|order)$/) { $o{$1} = $ARGV[++$i] } else { push @a, $ARGV[$i] } }
my ($zf, $hex, $NAME, $out) = @a; die "Aufruf: perl lw-prom.pl <ziel.cct> <daten.hex> <NAME> <aus.cct> [--replace | --new --outputs \"..\"]\n" unless $out; LWcct::nicht_ueberschreiben($out, $zf, $hex);
my $H = \&LWcct::hxs;
# --new: PROM-Typ ohne Vorlage erzeugen - Wortbreite = Zahl der Ausgaenge, eigene Pin-Namen, Symbol wie lw-baustein.
#   perl lw-prom.pl <ziel.cct> <daten.hex> <NAME> <aus.cct> --new --outputs "B0 B1 .." [--inputs "In0 In1 .."] [--order "Bk .."]
#   --outputs  Ausgangsnamen in Bitreihenfolge (erster = Bit 0 des Worts = erste Datenspalte)
#   --inputs  Adresseingaenge (erster = Adressbit 0), Standard In0..In(n-1) mit 2^n = Zahl der Woerter
#   --order Reihenfolge der Ausgaenge am Symbol von oben nach unten (Standard: hoechstes Bit oben)
# Aufbau wie vom Wizard: (8(l..)(m0)(j NAME)(U25 k)(c(r PICT))(\x9B bbox)(Attribute)(e(r Daten))(9 Pins..)).
# Datenblock: 8 Byte Kopf 00 01 80 00 00 00 + Laenge der Masken (2 Byte, = Ausgaenge x 2 x 2^n/8; so bei 8 und 24 Bit
# in vom Wizard erzeugten PROMs), dann je Ausgang Wertmaske und Unbekannt-Maske.
if (grep { $_ eq '--new' } @ARGV) {
  my @outn = split ' ', ($o{outputs} // die "--new braucht --outputs \"Namen..\"\n");
  open my $h, '<', $hex or die "$hex: $!\n"; my @w = map { hex } (do { local $/; <$h> } =~ /([0-9A-Fa-f]+)/g); close $h;
  my $n = 0; $n++ while (1 << $n) < @w; die "$hex: " . scalar(@w) . " Worte, keine Zweierpotenz\n" unless (1 << $n) == @w;
  my @inn = $o{inputs} ? split(' ', $o{inputs}) : map { "In$_" } 0 .. $n - 1; die "--inputs: $n Namen noetig\n" unless @inn == $n;
  my @disp = $o{order} ? split(' ', $o{order}) : reverse @outn; die "--order: nicht dieselben Namen wie --outputs\n" unless join(' ', sort @disp) eq join(' ', sort @outn);
  my $W = 1 << $n; my $S = $W / 8; $S = 1 if $S < 1; my $m = @outn;
  die "Wort zu breit fuer $m Ausgaenge\n" if grep { $_ >> $m } @w;
  my $blob = "\x00\x01\x80\x00\x00\x00" . pack('n', $m * 2 * $S);
  for my $j (0 .. $m - 1) { my $v = ''; vec($v, $_, 1) = ($w[$_] >> $j) & 1 for 0 .. $W - 1; $v .= "\0" x ($S - length $v); $blob .= $v . ("\0" x $S) }
  # Symbol (wie lw-baustein: Rechteck, Eingaenge links, Ausgaenge rechts, Pins im Abstand 140)
  my $rows = @inn > @disp ? @inn : @disp; my $Hh = 350 + ($rows - 1) * 140 + 224;
  my ($ml) = sort { $b <=> $a } map { length } @inn; my ($mr) = sort { $b <=> $a } map { length } @disp;
  my $px = ($ml + $mr) * 6 + 24; my $pt = int(length($NAME) * 7.5 + 12); $px = $pt if $pt > $px; $px = 10 * int(($px + 9) / 10); my $Wd = $px * 14;
  my ($L, $Tp) = (470, 170); my ($R, $Bt) = ($L + $Wd / 14 + 1, $Tp + $Hh / 14); my $frame = pack 'n4', $Tp, $L, $Bt, $R;
  my $KG = "\xA1\x03\xE6\x00\x04KGOL\xA1\x03\xE7\x00\x04KGOL";
  my $txt = sub { my ($y, $x, $al, $s) = @_; "\xA1\x0F\x9B" . pack('n', 14 + length $s) . 'LOGK' . pack('n3', $y, $x, $al) . "\x00\x20" . pack('n', length $s) . $s };
  my (@lab, %py);
  for my $i (0 .. $#inn) { my $y = 350 + $i * 140; push @lab, $txt->($Tp + $y / 14, $L + 5, 1, $inn[$i]); $py{"i$inn[$i]"} = $y }
  for my $i (0 .. $#disp) { my $y = 350 + $i * 140; push @lab, $txt->($Tp + $y / 14, $R - 5, 3, $disp[$i]); $py{"o$disp[$i]"} = $y }
  my $pins = join('', map { "(7(W0 " . $H->($py{"i$_"}) . ")(\x880)(I2)(\x958C)" . LWcct::str_tag('h', $_) . ")" } @inn) .
             join('', map { "(7(W" . $H->($Wd) . " " . $H->($py{"o$_"}) . ")(\x881)(\x958C)" . LWcct::str_tag('h', $_) . ")" } @outn);
  my $pict = "\x00\x00" . $frame . "\x11\x01" . "\x01\x00\x0A" . $frame . "\x0A" . ("\x00" x 8) . "\x34" . $frame . "\x38" . $KG .
    "\x2C\x00\x08\x00\x00\x05Arial" . "\xA1\x0F\x9F\x00\x0ALOGKArial\x00" . "\x04\x00" . "\x0D\x00\x09" . "\xA1\x0F\x9E\x00\x06LOGK\x00\x00" .
    "\x0E\x00\x00\x00\x21" . "\xA1\x0F\x9D\x00\x08LOGK\xAA\x00\x00\x00" . "\x0F\x00\x00\x00\x1E" . "\xA1\x0F\x9C\x00\x08LOGK\xAA\x00\x00\x01" .
    join($KG, @lab) . "\x04\x01\x0D\x00\x0C" . $txt->($Tp, int(($L + $R) / 2), 2, $NAME) . "\xFF";
  my $attr = sub { my ($an, $g, $v) = @_; "(\x83(\x85" . LWcct::str_tag('g', $an) . ")(G$g)" . (defined $v ? LWcct::str_tag('g', $v) : '') . ")" };
  my $attrs = $attr->('DateStamp.Symbol', 8000, sprintf('%d', time + 2082844800)) . $attr->('AutoSym.Right', 8000, join(' ', @disp)) . $attr->('AutoSym.Left', 8000, join(' ', @inn));
  my $T = LWcct::load($zf); die "Typ $NAME gibt es in $zf schon\n" if grep { $_->{name} eq $NAME } values %{ $T->{types} };
  my %used = LWlib::used_keys($T); my $k = 1; $k++ while $used{25}{$k}; my $key = '25 ' . sprintf('%X', $k);
  my $type = "(8(l" . sprintf('%X', 0x3B000000 + (time % 0xFFFFFF)) . ")(m0)" . LWcct::str_tag('j', $NAME) . "(U$key)(c(r" . sprintf('%X', length $pict) . " $pict))" .
    "(\x9B" . join(' ', map { $H->($_ * 14) } $L, $Tp, $R, $Bt) . ")" . $attrs . "(e(r" . sprintf('%X', length $blob) . " $blob))" .
    "(9" . sprintf('%X %X %X', $n + $m, $n, $m) . $pins . "))";
  my $r = $T->{raw}; substr($r, LWlib::type_pos($T), 0) = $type;
  open my $f, '>:raw', $out or die "$out: $!\n"; print $f $r; close $f; LWcct::load($out);
  printf "geschrieben: %s  (PROM %s [%s] neu: %d Adressleitungen, %d Bit je Wort, %d Worte aus %s)\n  Bit 0..%d: %s\n", $out, $NAME, $key, $n, $m, $W, $hex, $m - 1, join(' ', @outn);
  exit 0 }
# --replace: in <ziel.cct> gibt es den PROM-Typ NAME schon; nur sein Inhalt wird durch <daten.hex> ersetzt
# (so wird spaeter ein neuer Mikrocode "gebrannt", ohne an der Schaltung etwas zu aendern).
if (grep { $_ eq '--replace' } @ARGV) {
  my $T = LWcct::load($zf); my ($t) = grep { $_->{name} eq $NAME } values %{ $T->{types} } or die "PROM-Typ $NAME nicht in $zf\n";
  my @o = grep { $_->{out} } @{ $t->{pins} }; my $n = grep { !$_->{out} } @{ $t->{pins} }; my $W = 1 << $n; my $S = $W / 8; $S = 1 if $S < 1;   # Ausgaenge = Pins mit Ausgangsart (Namen beliebig)
  open my $h, '<', $hex or die "$hex: $!\n"; my @w = map { hex } (do { local $/; <$h> } =~ /([0-9A-Fa-f]+)/g); close $h; die "$hex: " . scalar(@w) . " Worte, erwartet $W\n" unless @w == $W;
  my $e = LWcct::kid(LWcct::kid($t->{node}, 'e'), 'r'); my ($ep, $el) = @{ $e->{blob} }; my $nb = substr($T->{raw}, $ep, 8);
  for my $j (0 .. $#o) { my $v = ''; vec($v, $_, 1) = ($w[$_] >> $j) & 1 for 0 .. $W - 1; $v .= "\0" x ($S - length $v); $nb .= $v . ("\0" x $S) }
  die "Datenblock passt nicht\n" unless length $nb == $el; my $r = $T->{raw}; substr($r, $ep, $el) = $nb;
  open my $f, '>:raw', $out or die "$out: $!\n"; print $f $r; close $f; LWcct::load($out);
  printf "geschrieben: %s  (PROM %s neu gebrannt aus %s)\n", $out, $NAME, $hex; exit 0 }
die "Ohne --new oder --replace: --template DATEI.cct --template-type TYP angeben (ein Wizard-PROM mit gleicher Breite)\n" unless $o{template} && $o{'template-type'};
my $V = LWcct::load($o{template}); my ($t) = grep { $_->{name} eq $o{'template-type'} } values %{ $V->{types} } or die "Vorlagentyp $o{'template-type'} fehlt\n";
die "Name muss so lang sein wie '$o{'template-type'}' (" . length($o{'template-type'}) . " Zeichen), damit der Symboltitel passt\n" unless length $NAME == length $o{'template-type'};
my @in = grep { $_->{name} =~ /^In\d+$/ } @{ $t->{pins} }; my @outp = grep { $_->{name} =~ /^Out\d+$/ } @{ $t->{pins} };
my $n = @in; my $W = 1 << $n; my $S = $W / 8; $S = 1 if $S < 1;
open my $h, '<', $hex or die "$hex: $!\n"; my @w = map { hex } (do { local $/; <$h> } =~ /([0-9A-Fa-f]+)/g); close $h;
die "$hex: " . scalar(@w) . " Worte, erwartet $W\n" unless @w == $W;
my $raw = LWcct::raw($V, $t->{node}); my $base = $t->{node}{start};
# Datenblock
my $e = LWcct::kid(LWcct::kid($t->{node}, 'e'), 'r'); my ($ep, $el) = @{ $e->{blob} }; my $blob = substr($V->{raw}, $ep, $el);
die "Datenblock hat " . length($blob) . " Byte, erwartet " . (8 + 2 * $S * @outp) . "\n" unless length $blob == 8 + 2 * $S * @outp;
my $nb = substr($blob, 0, 8);
for my $j (0 .. $#outp) { my ($v, $u) = ('', ''); vec($v, $_, 1) = ($w[$_] >> $j) & 1 for 0 .. $W - 1; vec($u, $W - 1, 1) = 0; $u = "\0" x $S; $v .= "\0" x ($S - length $v); $nb .= $v . $u }
substr($raw, $ep - $base, $el) = $nb;
# Symboltitel im PICT
my $c = LWcct::kid(LWcct::kid($t->{node}, 'c'), 'r'); my ($cp, $cl) = @{ $c->{blob} }; my $pict = substr($V->{raw}, $cp, $cl);
my $i = rindex($pict, $o{'template-type'}); die "Titel im Symbol nicht gefunden\n" if $i < 0; substr($pict, $i, length $NAME) = $NAME; substr($raw, $cp - $base, $cl) = $pict;
# Name, Bibliotheksangaben, Kennung, Schluessel
$raw =~ s/\(j[0-9A-F]+ "\Q$o{'template-type'}\E\)/LWcct::str_tag('j', $NAME)/e or die "Name im Typ nicht gefunden\n";
$raw =~ s/\(\x83\(\x85\(g[0-9A-F]+ "Lib(?:OS|Date|Path|Name|Type)\)\)\(G[0-9A-F]+\)\(g[0-9A-F]+ "[^)]*\)\)//g;
$raw =~ s/\(l[0-9A-F]+\)/sprintf('(l%X)', 0x3B000000 + (time % 0xFFFFFF))/e;
my $T = LWcct::load($zf); die "Typ $NAME gibt es in $zf schon\n" if grep { $_->{name} eq $NAME } values %{ $T->{types} };
my %used = LWlib::used_keys($T); my ($g) = split ' ', $t->{key}; my $k = 1; $k++ while $used{$g}{$k}; my $key = "$g " . sprintf('%X', $k);
$raw =~ s/\(U[0-9A-F]+ [0-9A-F]+\)/(U$key)/ or die "kein (U..)\n";
my $r = $T->{raw}; substr($r, LWlib::type_pos($T), 0) = $raw;
open my $f, '>:raw', $out or die "$out: $!\n"; print $f $r; close $f; LWcct::load($out);
printf "geschrieben: %s  (PROM %s [%s], %d Adressleitungen, %d Bit je Wort, %d Worte aus %s)\n", $out, $NAME, $key, $n, scalar @outp, $W, $hex;

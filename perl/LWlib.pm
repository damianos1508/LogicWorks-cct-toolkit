package LWlib;
# Bauteiltypen: aus LogicWorks-Bibliotheken (.clf) uebernehmen oder selbst erzeugen (Breakout, Baustein, PROM).
#
# Eine .clf speichert einen Typ kompakter als die .cct:
#   .clf  (8(\x8F<len> "Name<auf 32 Zeichen aufgefuellt>)(l..)(m..)?(w Gruppe)(c(r PICT))(\x9B a b c d) Attribute (9 n e a Pins))
#         Pin: (\x88 x y code richtung (h "Name)(G..)?(\x95 laenge)?)
#   .cct  (8(l..)(m..)?(j "Name)(U Gruppe Nr)(c(r PICT))(\x9B b a d c)
#         LibOS LibDate LibPath LibName LibType Attribute (9 n e a Pins))
#         Pin: (7(W x y)(\x88 code)(I richtung)?(\x95 laenge)(G..)?(h "Name))
#              richtung 3 (rechts) entfaellt, laenge Standard 8C
# Die Typnummer U "Gruppe Nr" ist nur innerhalb der Datei eindeutig; Nr wird fortlaufend vergeben.
use strict;
use warnings;
use LWcct;
use List::Util qw(max);

use constant {
  LIB_NAME => "\x8F",
  BOX      => "\x9B",
};
use constant {
  BREAKOUT_GROUP   => '29',
  PROM_GROUP       => '25',
  SUBCIRCUIT_GROUP => '48',    # jede andere Gruppe bringt mit Instanzkopie "unrecognized data items, Code 304A"
  PIN_SPACING      => 140,
  PICTURE_UNIT     => 14,      # ein Bildpunkt des Symbols in LogicWorks-Einheiten
  MAC_EPOCH        => 2082844800,
};

# weitere Ordner mit .clf: LW_LIBDIRS (mit ; getrennt), sonst der aktuelle Ordner
our @LIBDIRS = ('C:/Program Files (x86)/LogicWorks 4.0/LIBS', split /;/, $ENV{LW_LIBDIRS} // '.');
our @PREFER;    # Bibliotheksdateien, die zuerst durchsucht werden

my $LIBPATH = 'c:\program files (x86)\logicworks 4.0\program\../Libs\\';
my @FIRST   = ('simulation gates.clf', 'simulation logic.clf', 'simulation io.clf', 'connect.clf', 'demolib.clf');
my %RANK    = map { $FIRST[$_] => $_ } 0 .. $#FIRST;    # wie im Kurs benutzt
my %cache;

# ---------------------------------------------------------------- Bibliotheken lesen
sub libfiles {
  my @files = @PREFER;
  for my $dir (@LIBDIRS) {
    opendir my $handle, $dir or next;
    my @found = grep { /\.clf$/i } readdir $handle;
    push @files, map { "$dir/$_" } sort { library_rank($a) <=> library_rank($b) || lc $a cmp lc $b } @found;
  }
  return @files;
}

sub library_rank { return $RANK{ lc $_[0] } // @FIRST }

sub load_lib {
  my ($file) = @_;
  return $cache{$file} //= read_lib($file);
}

sub read_lib {
  my ($file) = @_;
  my $raw = LWcct::slurp($file);
  my %types;
  for my $node (map { LWcct::kids($_, '8') } @{ LWcct::parse($raw)->{kids} }) {
    my $name = LWcct::text_of(LWcct::kid($node, LIB_NAME)) // next;
    $types{$name} //= $node;
  }
  return { file => $file, raw => $raw, types => \%types, mtime => (stat $file)[9] };
}

# -> (Bibliothek, Knoten): erste Bibliothek mit diesem Typnamen; unlesbare Bibliotheken werden uebergangen
sub find_type {
  my ($name, $only_file) = @_;
  for my $file ($only_file // libfiles()) {
    my $lib = eval { load_lib($file) } or next;
    return ($lib, $lib->{types}{$name}) if $lib->{types}{$name};
  }
  return;
}

# Bibliothekseintrag ohne Gruppe = Baustein mit Innenschaltung
sub is_block {
  my ($node) = @_;
  return !LWcct::kid($node, 'w');
}

# ---------------------------------------------------------------- Typnummern und Einfuegestelle
# Belegte Typnummern (Gruppe -> {Nr}) aller Typ-Eintraege der Datei, auch der namenlosen (z. B. AND/NAND im
# 74181 aus 7400DEVS). $m->{types} kennt nur Typen mit Namen; ohne diese Pruefung bekommen neue Typen dieselbe
# Nummer, LogicWorks verwechselt die Gatter und stuerzt beim Zeichnen ab (gesehen 2026-11-03).
sub used_keys {
  my ($m) = @_;
  my %used;
  LWcct::walk($m->{root}, sub {
    my ($node) = @_;
    return unless $node->{tag} eq '8';
    my ($group, $number) = LWcct::atoms(LWcct::kid($node, 'U')) or return;
    $used{$group}{ hex $number } = 1;
  });
  return \%used;
}

# naechste freie Nummer der Gruppe belegen -> Typschluessel "Gruppe Nr"
sub new_key {
  my ($used, $group) = @_;
  return "$group " . LWcct::hxs(LWcct::free_number($used->{$group} //= {}));
}

# Einfuegestelle fuer neue (abhaengigkeitsfreie) Typen: VOR dem ersten vorhandenen Typ. LogicWorks liest die Typen
# der Reihe nach; eine Unterschaltung (Typ mit eigener Schaltung), die einen neuen Typ benutzt, muss ihn schon kennen.
# Am Ende der Typliste (vor E) eingefuegt, meldet LogicWorks sonst "Serious error ... code 3028".
sub type_pos {
  my ($m) = @_;
  my $first = LWcct::kid($m->{root}{kids}[0], '8') // LWcct::circuit_entry($m)
    // die "kein Schaltungs-Eintrag (E)\n";
  return $first->{start};
}

sub insert_types {
  my ($m, $text) = @_;
  return LWcct::apply_edits($m->{raw}, [ type_pos($m), 0, $text ]);
}

# Name und Lage aller Pins: gleich heisst, dass Leitungen an beiden Typen passen
sub pin_layout {
  my ($type) = @_;
  return join ",", map { "$_->{name}:$_->{x},$_->{y},$_->{dir}" } @{ $type->{pins} };
}

# ---------------------------------------------------------------- .clf-Typ -> .cct-Typ
# Typen aus Bibliotheken in den Rohtext einer .cct einfuegen -> (neuer Rohtext, [[Name, Schluessel, Bibliothek], ..])
sub import_types {
  my ($m, @names) = @_;
  my $used = used_keys($m);
  my ($text, @imported) = ('');
  for my $name (@names) {
    my ($lib, $node) = find_type($name)
      or die "Typ '$name' in keiner Bibliothek gefunden (" . join(', ', @LIBDIRS) . ")\n";
    my $key = new_key($used, LWcct::at(LWcct::required($node, 'w')));
    $text .= convert($lib, $node, $key);
    push @imported, [ $name, $key, $lib->{file} ];
  }
  return (insert_types($m, $text), \@imported);
}

# Typ-Eintrag einer Bibliothek in die Form einer .cct umwandeln
sub convert {
  my ($lib, $node, $key) = @_;
  my $name = LWcct::text_of(LWcct::kid($node, LIB_NAME));
  LWcct::kid($node, '9')         or die "Typ $name: keine Pinliste\n";
  LWcct::kid($node, 'E')        and die "Typ $name ist eine Unterschaltung - Import wird nicht unterstuetzt\n";
  my ($head, $attributes, $tail) = ('', '', '');
  my %flags_of;    # G-Code vorhandener Lib*-Attribute bleibt erhalten, nur der Wert wird ersetzt
  for my $kid (@{ $node->{kids} }) {
    my $tag = $kid->{tag};
    next if $tag eq LIB_NAME || $tag eq 'w';
    if    ($tag =~ /^[lmG]$/) { $head .= LWcct::raw($lib, $kid) }
    elsif ($tag eq 'c')       { $head .= LWcct::str_tag('j', $name) . LWcct::entry('U', $key) . LWcct::raw($lib, $kid) }
    elsif ($tag eq BOX)       { $head .= swapped_box($kid) }
    elsif ($tag eq '9')       { $tail .= convert_pins($lib, $kid) }
    elsif ($tag ne LWcct::ATTRIBUTE) { $tail .= LWcct::raw($lib, $kid) }
    elsif (is_library_attribute($kid)) {
      $flags_of{ LWcct::attribute_key($kid) } = LWcct::at(LWcct::kid($kid, 'G'));
    }
    else { $attributes .= LWcct::raw($lib, $kid) }
  }
  return LWcct::entry('8', $head, library_attributes($lib, $name, \%flags_of), $attributes, $tail);
}

# Attribute LibOS, LibDate, LibPath, LibName, LibType: Herkunft des Typs
sub is_library_attribute {
  my ($attribute) = @_;
  return LWcct::attribute_key($attribute) =~ /^Lib(?:OS|Date|Path|Name|Type)$/;
}

sub library_attributes {
  my ($lib, $name, $flags_of) = @_;
  my $summer = (localtime $lib->{mtime})[8];
  my $date   = $lib->{mtime} + ($summer ? 0 : 3600);    # so traegt LogicWorks das Bibliotheksdatum ein
  my @values = (
    [ LibOS   => 'Windows' ], [ LibDate => $date ], [ LibPath => $LIBPATH ],
    [ LibName => $lib->{file} =~ s{.*/}{}r ], [ LibType => $name ],
  );
  return join '', map { LWcct::keyed_attr($_->[0], $flags_of->{ $_->[0] } // '8000', $_->[1]) } @values;
}

# Rahmen: .clf "links oben rechts unten" und .cct "oben links unten rechts" sind paarweise vertauscht
sub swapped_box {
  my ($node) = @_;
  my @box = LWcct::atoms($node);
  return LWcct::entry(BOX, join ' ', @box[ 1, 0, 3, 2 ]);
}

sub convert_pins {
  my ($lib, $list) = @_;
  my @pins;
  for my $pin (@{ $list->{kids} }) {
    die "unerwarteter Pin-Eintrag\n" unless $pin->{tag} eq LWcct::PIN_CODE;
    my ($x, $y, $code, $direction) = LWcct::atoms($pin);
    my @extra = grep { $_->{tag} ne 'h' && $_->{tag} ne LWcct::PIN_LENGTH } @{ $pin->{kids} };
    push @pins, LWcct::entry('7',
      LWcct::entry('W', "$x $y"),
      LWcct::entry(LWcct::PIN_CODE, $code),
      defined $direction && $direction ne '3' ? LWcct::entry('I', $direction) : '',
      LWcct::entry(LWcct::PIN_LENGTH, LWcct::at(LWcct::kid($pin, LWcct::PIN_LENGTH)) // '8C'),
      (map { LWcct::raw($lib, $_) } @extra),
      LWcct::str_tag('h', LWcct::required($pin, 'h')->{str}));
  }
  return LWcct::entry('9', LWcct::at($list), @pins);
}

# ---------------------------------------------------------------- eigene Typen: Breakout
# Breakout-Typ fuer die Signale (von oben nach unten) erzeugen: LogicWorks erzeugt diese selbst, sie stehen in keiner
# Bibliothek. Symbol: je Signal ein schraeger Strich; Bus-Pin oben (0,46) mit Stummel nach unten ueber die ganze Hoehe.
sub breakout_type {
  my ($signals, $key) = @_;
  my $count  = @$signals;
  my $height = $count * 10;
  my $picture = pack('n*', 0, 0, 0, $height, 10) . "\x11\x01\x01\x00\x0A\x00\x00\x00\x00" . pack('n*', $height, 10)
    . "\x0F\x00\x00\x00\x1E\xA1\x0F\x9C\x00\x08LOGK\xAA\x00\x00\x01"
    . join('', map { "\x20" . pack 'n*', $_ * 10, 0, ($_ - 1) * 10, 10 } reverse 1 .. $count)
    . "\xFF";
  my @pins = (LWcct::entry('7', '(W0 46)', LWcct::entry(LWcct::PIN_CODE, '7'), '(I1)',
    LWcct::entry(LWcct::PIN_LENGTH, LWcct::hxs(($count - 1) * PIN_SPACING + LWcct::GRID)), LWcct::str_tag('h', 'Bus')));
  for my $i (reverse 0 .. $count - 1) {
    push @pins, LWcct::entry('7', LWcct::entry('W', LWcct::hex_list(PIN_SPACING, $i * PIN_SPACING)),
      LWcct::entry(LWcct::PIN_CODE, '0'), LWcct::entry(LWcct::PIN_LENGTH, 'D2'), LWcct::str_tag('h', $signals->[$i]));
  }
  my ($number) = $key =~ /(\w+)$/;
  return LWcct::entry('8', '(G2)',
    LWcct::entry('l', LWcct::hxs((time & 0xFFFFFFF) + hex $number)),
    LWcct::str_tag('j', 'Breakout'),
    LWcct::entry('U', $key),
    LWcct::entry('c', blob_entry($picture)),
    LWcct::entry(BOX, LWcct::hex_list(0, 0, PIN_SPACING, $count * PIN_SPACING)),
    LWcct::entry('9', LWcct::hex_list($count + 1, $count + 1, 0), @pins));
}

sub blob_entry {
  my ($bytes) = @_;
  return LWcct::entry('r', LWcct::hxs(length $bytes) . " $bytes");
}

# ---------------------------------------------------------------- eigene Typen: Rechteck-Symbol
# Rechteck mit Pins im Abstand 140, wie die AutoSym-Symbole von LogicWorks. $left und $right: Namen von oben nach unten.
# -> { picture, box, width, height, left => { Name -> Hoehe des Pins }, right => { ebenso } }
sub rectangle_symbol {
  my ($title, $left, $right) = @_;
  my $rows   = max(scalar @$left, scalar @$right);
  my $height = 350 + ($rows - 1) * PIN_SPACING + 224;
  my $labels = (longest(@$left) + longest(@$right)) * 6 + 24;
  my $points = 10 * int((max($labels, int(length($title) * 7.5 + 12)) + 9) / 10);
  my ($x0, $y0) = (470, 170);
  my ($x1, $y1) = ($x0 + $points + 1, $y0 + $height / PICTURE_UNIT);
  my %symbol = (width => $points * PICTURE_UNIT, height => $height);
  my @texts;
  for my $side ([ left => $left, $x0 + 5, 1 ], [ right => $right, $x1 - 5, 3 ]) {
    my ($name, $pins, $x, $alignment) = @$side;
    for my $row (0 .. $#$pins) {
      my $y = 350 + $row * PIN_SPACING;
      $symbol{$name}{ $pins->[$row] } = $y;
      push @texts, picture_text($y0 + $y / PICTURE_UNIT, $x, $alignment, $pins->[$row]);
    }
  }
  my $frame = pack 'n4', $y0, $x0, $y1, $x1;
  $symbol{picture} = picture($frame, \@texts, picture_text($y0, int(($x0 + $x1) / 2), 2, $title));
  $symbol{box}     = LWcct::entry(BOX, LWcct::hex_list(map { $_ * PICTURE_UNIT } $x0, $y0, $x1, $y1));
  return \%symbol;
}

sub longest { return max(0, map { length } @_) }

# PICT mit Rahmen, Beschriftungen und Titel, Byte fuer Byte wie von LogicWorks erzeugt
sub picture {
  my ($frame, $texts, $title) = @_;
  my $separator = "\xA1\x03\xE6\x00\x04KGOL\xA1\x03\xE7\x00\x04KGOL";
  return "\x00\x00$frame\x11\x01\x01\x00\x0A$frame\x0A" . "\x00" x 8 . "\x34$frame\x38$separator"
    . "\x2C\x00\x08\x00\x00\x05Arial\xA1\x0F\x9F\x00\x0ALOGKArial\x00\x04\x00\x0D\x00\x09"
    . "\xA1\x0F\x9E\x00\x06LOGK\x00\x00\x0E\x00\x00\x00\x21\xA1\x0F\x9D\x00\x08LOGK\xAA\x00\x00\x00"
    . "\x0F\x00\x00\x00\x1E\xA1\x0F\x9C\x00\x08LOGK\xAA\x00\x00\x01"
    . join($separator, @$texts)
    . "\x04\x01\x0D\x00\x0C$title\xFF";
}

# Text im Bild; Ausrichtung 1 links, 2 Mitte, 3 rechts
sub picture_text {
  my ($y, $x, $alignment, $text) = @_;
  return "\xA1\x0F\x9B" . pack('n', 14 + length $text) . 'LOGK' . pack('n3', $y, $x, $alignment)
    . "\x00\x20" . pack('n', length $text) . $text;
}

# Pin-Eintrag am Rechteck; Eingaenge und bidirektionale Pins stehen links (x = 0)
sub rectangle_pin {
  my ($symbol, $name, $code) = @_;
  my $right = $code eq '1';
  my ($x, $y) = $right ? ($symbol->{width}, $symbol->{right}{$name}) : (0, $symbol->{left}{$name});
  return LWcct::entry('7',
    LWcct::entry('W', LWcct::hex_list($x, $y)),
    LWcct::entry(LWcct::PIN_CODE, $code),
    $right ? '' : '(I2)',
    LWcct::entry(LWcct::PIN_LENGTH, '8C'),
    LWcct::str_tag('h', $name));
}

# Typ-Eintrag mit Rechteck-Symbol; $inputs und $outputs sind Listen [Name, Pin-Art]
sub rectangle_type {
  my (%type) = @_;
  my @pins = map { rectangle_pin($type{symbol}, @$_) } @{ $type{inputs} }, @{ $type{outputs} };
  my ($in, $out) = (scalar @{ $type{inputs} }, scalar @{ $type{outputs} });
  return LWcct::entry('8',
    LWcct::entry('l', LWcct::hxs($type{serial_base} + time % 0xFFFFFF)), '(m0)',
    LWcct::str_tag('j', $type{name}),
    LWcct::entry('U', $type{key}),
    LWcct::entry('c', blob_entry($type{symbol}{picture})),
    $type{symbol}{box},
    LWcct::keyed_attr('DateStamp.Symbol', '8000', time + MAC_EPOCH),
    @{ $type{attributes} },
    $type{data} // '',
    LWcct::entry('9', LWcct::hex_list($in + $out, $in, $out), @pins),
    $type{circuit} // '');
}

# ---------------------------------------------------------------- Instanzkopie
# LogicWorks simuliert eine Unterschaltung nur, wenn das Bauteil diese Kopie traegt (geprueft 2026-11-05: ohne sie
# blieben alle Ausgaenge des Bausteins Z). Aufbau wie in von LogicWorks gespeicherten Dateien:
# (E(G20000)(1 Ansicht der Typschaltung) je inneres Bauteil (<Nr [Datum] je Ausgangspin (>(Y Nr Pin)(T2))
# [verschachtelte Kopie])). Ground/+5V-Pins: T0. Breakouts: Eintrag fuer Bus-Pin 1.
sub inst_copy {
  my ($m, $key) = @_;
  my $circuit = LWcct::circuit_of_type($m, $key) or return '';
  my $view    = LWcct::kid($circuit->{node}, '1');
  my $text    = $view ? LWcct::raw($m, $view) : '';
  $text =~ s/\([{I][0-9A-F]+\)//g;    # wie LogicWorks: ohne ({..) und (I..)
  my @devices = sort { hex $a->{id} <=> hex $b->{id} } grep { LWcct::type_of($m, $_) } LWcct::devices($circuit);
  return LWcct::entry('E', '(G20000)', $text, map { inst_device($m, $_) } @devices);
}

sub inst_device {
  my ($m, $device) = @_;
  my $type = LWcct::type_of($m, $device);
  my ($stamp) = reverse grep { (LWcct::at(LWcct::kid($_, LWcct::ATTRIBUTE_ID)) // '') eq '4F' }
    LWcct::kids($device->{node}, LWcct::ATTRIBUTE);
  my @pins;
  for my $number (1 .. @{ $type->{pins} }) {
    my $io = $type->{pins}[ $number - 1 ]{io};
    next unless $io =~ /^[1237-9]$/;
    my $level = $io =~ /^[89]$/ ? '(T0)' : '(T2)';
    push @pins, LWcct::entry('>', LWcct::entry('Y', "$device->{id} " . LWcct::hxs($number)), $level);
  }
  return LWcct::entry('<', $device->{id}, $stamp ? LWcct::raw($m, $stamp) : '', @pins,
    LWcct::is_subcircuit($type) ? inst_copy($m, $type->{key}) : '');
}

1;

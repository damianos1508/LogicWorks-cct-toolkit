package LWcct;
# Lesen und Schreiben von LogicWorks-4-Schaltungen (.cct / .clf)
# Format: binaersichere S-Ausdruecke. Zahlen hexadezimal. Strings (g<len> "text). Blobs (r<len> bytes).
# Formatbeschreibung: docs/FORMAT.md
use strict;
use warnings;
use Cwd ();
use File::Basename ();
use File::Temp ();
use Getopt::Long ();
use List::Util qw(max min);

# Eintraege, deren Kennung kein druckbares Zeichen ist
use constant {
  NAME_POSITION => "\x82",
  ATTRIBUTE     => "\x83",
  ATTRIBUTE_ID  => "\x84",
  ATTRIBUTE_KEY => "\x85",
  PIN_CODE      => "\x88",
  LIB_BLOCK     => "\x8B",
  JUSTIFICATION => "\x91",
  PIN_LENGTH    => "\x95",
};
use constant {
  VISIBLE_NAME       => '151106',
  HIDDEN_NAME        => '141106',
  DEFAULT_PIN_LENGTH => 0x8C,
  GRID               => 70,
};

# Richtung eines Pins vom Koerper weg: R rechts, 2 links, 1 unten, 0 oben
our %DIRECTION = (R => [1, 0], 2 => [-1, 0], 1 => [0, 1], 0 => [0, -1]);

my $HEX = qr/-?[0-9A-F]+/;

# ---------------------------------------------------------------- Dateien und Aufruf
sub slurp {
  my ($file) = @_;
  open my $fh, '<:raw', $file or die "Kann $file nicht oeffnen: $!\n";
  local $/;
  my $bytes = <$fh> // '';
  close $fh;
  return $bytes;
}

sub write_file {
  my ($file, $bytes) = @_;
  open my $fh, '>:raw', $file or die "$file: $!\n";
  print $fh $bytes or die "$file: $!\n";
  close $fh or die "$file: $!\n";
  return;
}

# Schaltung schreiben; was sich nicht wieder lesen laesst, kommt nicht in die Datei
sub save {
  my ($file, $raw) = @_;
  load_raw($raw, $file);
  write_file($file, $raw);
  return;
}

# Zwischendatei, die am Programmende verschwindet -> Pfad
sub temp_file {
  my ($suffix, $bytes) = @_;
  my ($fh, $file) = File::Temp::tempfile(SUFFIX => $suffix, UNLINK => 1);
  close $fh;
  write_file($file, $bytes // '');
  return $file;
}

# anderes Werkzeug dieses Ordners starten
sub run_tool {
  my ($tool, @args) = @_;
  system($^X, File::Basename::dirname(__FILE__) . "/$tool", @args) == 0 or die "$tool fehlgeschlagen\n";
  return;
}

# anderes Werkzeug starten und seine Ausgabe liefern (ohne Shell: Namen aus Bauplan und Bibliothek fuehren nichts aus)
sub tool_output {
  my ($tool, @args) = @_;
  open my $pipe, '-|', $^X, File::Basename::dirname(__FILE__) . "/$tool", @args or die "$tool: $!\n";
  my $output = do { local $/; <$pipe> } // '';
  close $pipe or die "$tool fehlgeschlagen $output\n";
  return $output;
}

# raw-hex-Datei: ein Wort je Adresse ab 0, beliebige Trennzeichen
sub hex_words {
  my ($file) = @_;
  return map { hex } slurp($file) =~ /([0-9A-Fa-f]+)/g;
}

# Werkzeuge schreiben immer eine neue Datei; gleich ist auch ./NAME, Ordner/../NAME oder andere Gross-/Kleinschreibung
sub refuse_overwrite {
  my ($out, @inputs) = @_;
  my $target = full_path($out);
  die "Ausgabe darf nicht die Eingabe sein\n" if grep { defined && full_path($_) eq $target } @inputs;
  return;
}

sub full_path {
  my ($file) = @_;
  my $dir = Cwd::abs_path(File::Basename::dirname($file)) // return lc $file;
  return lc "$dir/" . File::Basename::basename($file);
}

# Optionen aus @ARGV lesen (Schreibweise wie Getopt::Long); uebrig bleiben die Dateinamen.
# Unbekannte Optionen und eine falsche Zahl von Dateinamen zeigen den Aufruf, statt still uebergangen zu werden.
sub options {
  my ($usage, $files, @spec) = @_;
  my ($least, $most) = ref $files ? @$files : ($files, $files);
  my $parser = Getopt::Long::Parser->new(config => [qw(no_auto_abbrev no_ignore_case permute)]);
  my (%option, @problems);
  {
    local $SIG{__WARN__} = sub { push @problems, $_[0] };
    $parser->getoptions(\%option, @spec) or push @problems, "\n";
  }
  die 'Falsche Option: ', @problems, "Aufruf: $usage\n" if @problems;
  die "Aufruf: $usage\n" if @ARGV < $least || defined $most && @ARGV > $most;
  return %option;
}

# ---------------------------------------------------------------- Laden / Parsen
sub load {
  my ($file) = @_;
  my $m = load_raw(slurp($file), $file);
  return $m->{top} ? $m : die "$file: enthaelt keine Schaltung (Bibliotheken .clf liest lw-clf)\n";
}

# Modell aus Rohtext (z. B. nach einer Aenderung im Speicher)
sub load_raw {
  my ($raw, $file) = @_;
  my $where = $file // 'Eingabe';
  die "$where: keine LogicWorks-Datei (beginnt nicht mit (F)\n" unless $raw =~ /^\(F/;
  my $m = { file => $file, raw => $raw };
  eval {
    $m->{root} = parse($raw);
    build_model($m);
    1;
  } or die "$where: $@";
  return $m;
}

# Baum aus { tag, start, end, kids, atoms, parent } und je nach Eintrag str (Text) oder blob ([Stelle, Laenge]).
# Gelesen wird nur der erste Datensatz: Restbytes dahinter (in echten Bibliotheken alte Reste) gehoeren nicht zum Modell.
sub parse {
  my ($raw) = @_;
  my $root = { tag => 'ROOT', kids => [], start => 0, end => length $raw, atoms => '' };
  my $node = $root;
  pos($raw) = 0;
  while ($raw =~ /\G([^()]*)([()])/gc) {
    $node->{atoms} .= $1;
    my $at = pos($raw) - 1;
    if ($2 eq '(') {
      ($node, pos($raw)) = open_record(\$raw, $at, $node);
      next;
    }
    die "')' ohne passende '(' (Byte $at)\n" if $node == $root;
    $node->{end} = $at + 1;
    $node = $node->{parent};
    last if $node == $root;
  }
  die "Record '$node->{tag}' nicht geschlossen (Byte " . length($raw) . ")\n" unless $node == $root;
  return $root;
}

# Eintrag ab '(' anlegen -> (Knoten, Stelle hinter Kennung und Text bzw. Binaerblock)
sub open_record {
  my ($raw, $start, $parent) = @_;
  my $tag  = substr $$raw, $start + 1, 1;
  my $node = { tag => $tag, start => $start, kids => [], atoms => '', parent => $parent };
  push @{ $parent->{kids} }, $node;
  my $pos  = $start + 2;
  my $head = $pos < length $$raw ? substr $$raw, $pos, 16 : '';
  if ($tag eq 'r' && $head =~ /^([0-9A-F]+) / || $tag eq LIB_BLOCK && $head =~ /^([0-9A-F]+)"/) {
    $node->{blob} = [ $pos + $+[0], hex $1 ];
    $pos += $+[0] + hex $1;
  }
  elsif ($head =~ /^ ?([0-9A-F]+) "/) {
    $node->{str} = substr $$raw, $pos + $+[0], hex $1;
    $pos += $+[0] + hex $1;
  }
  die "Laengenangabe reicht ueber das Dateiende (Byte $start)\n" if $pos > length $$raw;
  return ($node, $pos);
}

# ---------------------------------------------------------------- Baum
sub kids {
  my ($node, $tag) = @_;
  return $node ? grep { $_->{tag} eq $tag } @{ $node->{kids} } : ();
}

sub kid {
  my ($node, $tag) = @_;
  my ($first) = kids($node, $tag);
  return $first;
}

sub walk {
  my ($node, $visit) = @_;
  $visit->($node);
  walk($_, $visit) for @{ $node->{kids} };
  return;
}

# Zahlen und Kuerzel eines Eintrags ohne seine Unter-Eintraege
sub at {
  my ($node) = @_;
  return $node ? $node->{atoms} =~ s/^\s+|\s+$//gr : undef;
}

sub atoms {
  my ($node) = @_;
  return split ' ', at($node) // '';
}

sub raw {
  my ($m, $node) = @_;
  return substr $m->{raw}, $node->{start}, $node->{end} - $node->{start};
}

sub blob {
  my ($m, $node) = @_;
  return substr $m->{raw}, $node->{blob}[0], $node->{blob}[1];
}

sub required {
  my ($node, $tag) = @_;
  return kid($node, $tag) // die "Eintrag ($node->{tag} ohne ($tag (Byte $node->{start})\n";
}

# Texte ohne die Leerzeichen, mit denen Bibliotheken Namen auffuellen
sub text_of {
  my ($node) = @_;
  return defined $node && defined $node->{str} ? $node->{str} =~ s/\s+$//r : undef;
}

# Unter-Eintraege eines Rohtexts "(X..(..)(..))" als einzelne Texte
sub split_entries {
  my ($raw) = @_;
  my $node = parse($raw)->{kids}[0];
  return map { substr $raw, $_->{start}, $_->{end} - $_->{start} } @{ $node->{kids} };
}

# Aenderungen [Stelle, Laenge, neuer Text] auf einen Text anwenden
sub apply_edits {
  my ($text, @edits) = @_;
  substr($text, $_->[0], $_->[1]) = $_->[2] for sort { $b->[0] <=> $a->[0] } @edits;
  return $text;
}

# Aenderung, die einen Knoten ersetzt; $base = Anfang des Textausschnitts
sub replace_node {
  my ($node, $text, $base) = @_;
  return [ $node->{start} - ($base // 0), $node->{end} - $node->{start}, $text ];
}

# ---------------------------------------------------------------- Zahlen und Byte-Schablonen
sub hx {
  my ($hex) = @_;
  return 0 unless defined $hex && length $hex;
  $hex =~ /^(-?)([0-9A-F]{1,8})$/ or die "'" . $hex =~ s/[^ -~]/?/gr . "' ist keine Hexadezimalzahl\n";
  return $1 ? -hex $2 : hex $2;
}

sub hxs {
  my ($number) = @_;
  return $number < 0 ? sprintf('-%X', -$number) : sprintf('%X', $number);
}

# kleinste freie Nummer ab 1; sie gilt danach als belegt
sub free_number {
  my ($used) = @_;
  my $number = 1;
  $number++ while $used->{$number};
  $used->{$number} = 1;
  return $number;
}

sub hex_list { return join ' ', map { hxs(int $_) } @_ }

sub normkey { return join ' ', split ' ', $_[0] // '' }

sub entry {
  my ($tag, @content) = @_;
  return "($tag" . join('', @content) . ')';
}

sub str_tag {
  my ($tag, $text) = @_;
  return entry($tag, sprintf('%X', length $text), qq( "$text));
}

sub name_attr {
  my ($x, $y, $name) = @_;
  my $position = entry(NAME_POSITION, '1', entry('^', entry(JUSTIFICATION, '7'), entry('W', hex_list($x, $y))));
  return entry(ATTRIBUTE, entry('G', VISIBLE_NAME), $position, str_tag('g', $name));
}

sub hidden_name_attr {
  my ($name) = @_;
  return entry(ATTRIBUTE, entry('G', HIDDEN_NAME), str_tag('g', $name));
}

# Attribut mit dem Namen eines Netzes oder Bauteils, sichtbar oder nicht
sub is_name {
  my ($attribute) = @_;
  my $flags = at(kid($attribute, 'G')) // '';
  return $flags eq VISIBLE_NAME || $flags eq HIDDEN_NAME;
}

# Attribut mit Textschluessel; ohne Wert bleibt es leer
sub keyed_attr {
  my ($key, $flags, $value) = @_;
  return entry(ATTRIBUTE, entry(ATTRIBUTE_KEY, str_tag('g', $key)), entry('G', $flags),
    defined $value ? str_tag('g', $value) : ());
}

# Attribut 37 = Delay.Dev (Verzoegerung, bei Clock Hoch- und Tiefzeit)
sub delay_attr {
  my ($value) = @_;
  return entry(ATTRIBUTE, entry(ATTRIBUTE_ID, '37'), entry('G', '1041002'), str_tag('g', $value));
}

sub attribute_key {
  my ($attribute) = @_;
  my $text = kid(kid($attribute, ATTRIBUTE_KEY), 'g');
  return $text ? $text->{str} : '';
}

# Leitungsstuecke "(=(G flags)x1 y1 x2 y2)" eines Texts als [x1, y1, x2, y2, flags]
sub segments {
  my ($raw) = @_;
  my @segments;
  while ($raw =~ /\(=(?:\(G([0-9A-F]+)\))?($HEX) ($HEX) ($HEX) ($HEX)\)/g) {
    push @segments, [ (map { hx($_) } $2, $3, $4, $5), hex($1 // 0) ];
  }
  return @segments;
}

# ---------------------------------------------------------------- Modell
sub build_model {
  my ($m) = @_;
  $m->{types}    = {};
  $m->{circuits} = [];
  walk($m->{root}, sub { read_type($m, $_[0]) if $_[0]{tag} eq '8' });
  walk($m->{root}, sub { read_circuit($m, $_[0]) if grep { is_device($_) } @{ $_[0]{kids} } });
  ($m->{top}) = grep { $_->{owner} eq 'top' } @{ $m->{circuits} };
  # oberste Ebene ohne Bauteile (z. B. leere Huelle mit Baustein-Typen)
  my $entry = circuit_entry($m);
  $m->{top} = read_circuit($m, $entry) if !$m->{top} && $entry;
  $m->{uidnode} = id_counter($m->{root});
  return;
}

# Schaltungs-Eintrag (E ..) der obersten Ebene
sub circuit_entry {
  my ($m) = @_;
  return kid($m->{root}{kids}[0], 'E');
}

sub is_device { return $_[0]{tag} eq '<' && kid($_[0], 'W') }

# Zaehler fuer Objekt-IDs "(}xxx)" der obersten Ebene, nicht der eines Bauteils oder Typs
sub id_counter {
  my ($node) = @_;
  return $node if $node->{tag} eq '}';
  for my $child (grep { $_->{tag} ne '<' && $_->{tag} ne '8' } @{ $node->{kids} }) {
    my $found = id_counter($child);
    return $found if $found;
  }
  return;
}

sub read_type {
  my ($m, $node) = @_;
  my ($name, $key) = (kid($node, 'j'), kid($node, 'U'));
  return unless $name && $key;
  my $type = { key => normkey(at($key)), name => text_of($name) // '', node => $node, pins => [] };
  $type->{pins} = [ map { read_type_pin($_) } kids(kid($node, '9'), '7') ];
  $type->{mirw} = picture_width($m, $node);
  $m->{types}{ $type->{key} } = $type;
  return;
}

sub read_type_pin {
  my ($node) = @_;
  my ($name, $direction, $length) = (kid($node, 'h'), kid($node, 'I'), kid($node, PIN_LENGTH));
  my ($x, $y) = map { hx($_) } atoms(kid($node, 'W'));
  # Art: 0 Eingang, 1 Ausgang, 2 Tristate, 3 Quelle (Schalter/Keyboard), 7 Bus-Pin (Breakout), 8 Ground, 9 +5V
  my $io = at(kid($node, PIN_CODE)) // '0';
  return {
    name => $name ? $name->{str} : '?',
    x    => $x // 0,
    y    => $y // 0,
    io   => $io,
    out  => $io =~ /^[12389]$/ ? 1 : 0,
    dir  => at($direction) // 'R',
    len  => $length ? hx(at($length)) : DEFAULT_PIN_LENGTH,
    inv  => (at(kid($node, 'G')) // '') eq '1' ? 1 : 0,    # G1 = Inversionskreis (LOW-aktiv)
  };
}

# Breite des Symbolbilds (Rahmen oben links unten rechts ab Byte 2), x 14 aufs Raster aufgerundet
sub picture_width {
  my ($m, $type_node) = @_;
  my $picture = kid(kid($type_node, 'c'), 'r');
  return unless $picture && $picture->{blob} && $picture->{blob}[1] >= 10;
  my ($left, $right) = unpack 'x4 n x2 n', blob($m, $picture);
  return GRID * int((($right - $left) * 14 + GRID - 1) / GRID);
}

sub read_circuit {
  my ($m, $node) = @_;
  my $circuit = {
    node => $node, owner => owner_of($node),
    dev  => {}, devorder => [], nets => [], buses => [],
    pin2net => {}, pin2bus => {},
  };
  read_device($m, $circuit, $_) for grep { is_device($_) } @{ $node->{kids} };
  read_net($circuit, $_) for grep { kid($_, '@') } kids($node, 'B');
  read_bus($circuit, $_) for grep { kid($_, '@') } kids($node, 'C');
  push @{ $m->{circuits} }, $circuit;
  return $circuit;
}

# 'top', 'type:SCHLUESSEL' (Schaltung einer Typdefinition) oder 'inst:NUMMER' (Kopie in einem Bauteil)
sub owner_of {
  my ($circuit_node) = @_;
  my $node = $circuit_node;
  while ($node = $node->{parent}) {
    return 'type:' . normkey(at(kid($node, 'U'))) if $node->{tag} eq '8' && kid($node, 'j');
    if (is_device($node)) {
      $circuit_node->{instnode} = $node;
      return 'inst:' . at($node);
    }
  }
  return 'top';
}

sub read_device {
  my ($m, $circuit, $node) = @_;
  my $id = at($node);
  my ($x, $y) = map { hx($_) } atoms(kid($node, 'W'));
  my $device = {
    id    => $id, node => $node, type => normkey(at(kid($node, 'X'))),
    x     => $x // 0, y => $y // 0,
    flags => at(kid($node, 'I')) // '', attrs => {},
  };
  for my $attribute (kids($node, ATTRIBUTE)) {
    my ($number, $flags, $value) = (kid($attribute, ATTRIBUTE_ID), kid($attribute, 'G'), kid($attribute, 'g'));
    if    ($number) { $device->{attrs}{ at($number) } = $value ? $value->{str} : '' }
    elsif ($value && $flags && at($flags) eq VISIBLE_NAME) { $device->{name} = $value->{str} }
  }
  my $type = $m->{types}{ $device->{type} };
  $device->{tname} = $type ? $type->{name} : "?$device->{type}";
  $circuit->{dev}{$id} = $device;
  push @{ $circuit->{devorder} }, $id;
  return;
}

sub read_net {
  my ($circuit, $node) = @_;
  my $drawing = kid($node, '@');
  my $net     = { id => at($node), node => $node, atnode => $drawing, groups => [], pins => [] };
  my (undef, $level) = atoms(kid($node, '`'));
  $net->{level} = defined $level && $level =~ /^[01]$/ ? $level : undef;
  for my $part (kids($drawing, '?')) {
    my $group = { node => $part, name => attached_text($part), pins => [ map { read_pin($_) } kids($part, '>') ] };
    $net->{name} //= $group->{name};
    $circuit->{pin2net}{"$_->{dev}.$_->{pin}"} = $net for @{ $group->{pins} };
    push @{ $net->{pins} },   @{ $group->{pins} };
    push @{ $net->{groups} }, $group;
  }
  push @{ $circuit->{nets} }, $net;
  return;
}

# Anschluss (>(Y Bauteil Pin)..); label = Beschriftung, bei Breakouts der Signalname
sub read_pin {
  my ($node) = @_;
  my ($device, $number) = atoms(required($node, 'Y'));
  die "Anschluss ohne Bauteil und Pin (Byte $node->{start})\n" unless defined $number;
  return { dev => $device, pin => hx($number), node => $node, label => attached_text($node) };
}

# Text des letzten Attributs mit Text, undef ohne
sub attached_text {
  my ($node) = @_;
  my @texts = grep { defined } map { kid($_, 'g') } kids($node, ATTRIBUTE);
  return @texts ? $texts[-1]{str} : undef;
}

# Bus (C(@id(?..(>(Y Bauteil 1)..)..))(D Netznummern)): Linien zu den Bus-Pins der Breakouts, D = gebuendelte Netze
sub read_bus {
  my ($circuit, $node) = @_;
  my $drawing = kid($node, '@');
  my %net     = map { $_->{id} => $_ } @{ $circuit->{nets} };
  my @members = map { $net{$_} // { id => $_, name => "?N$_" } } atoms(kid($node, 'D'));
  my $bus     = { id => at($drawing), node => $node, atnode => $drawing, pins => [], members => \@members };
  for my $part (kids($drawing, '?')) {
    $bus->{name} //= attached_text($part);
    push @{ $bus->{pins} }, map { read_pin($_) } kids($part, '>');
  }
  $circuit->{pin2bus}{"$_->{dev}.$_->{pin}"} = $bus for @{ $bus->{pins} };
  push @{ $circuit->{buses} }, $bus;
  return;
}

# ---------------------------------------------------------------- Abfragen
# Bauteile in Dateireihenfolge
sub devices {
  my ($circuit) = @_;
  return map { $circuit->{dev}{$_} } @{ $circuit->{devorder} };
}

# Typen in fester Reihenfolge (nach Schluessel)
sub types {
  my ($m) = @_;
  return map { $m->{types}{$_} } sort keys %{ $m->{types} };
}

sub type_named {
  my ($m, $name) = @_;
  my ($type) = grep { $_->{name} eq $name } types($m);
  return $type;
}

sub type_of {
  my ($m, $device) = @_;
  return $m->{types}{ $device->{type} };
}

# Typ mit eigener Innenschaltung
sub is_subcircuit {
  my ($type) = @_;
  return kid($type->{node}, 'E') ? 1 : 0;
}

# Gespiegelt (IA): x' = mirror_w - x (Breakout 0x8C). Geprueft an allen Pin-Stummeln des Korpus (wie Cct.placement
# der Java-Bibliothek). Ohne Symbolbild bleibt als Naeherung min + max + 70; sie stimmt nur bei Pins auf beiden Seiten.
sub mirror_w {
  my ($type) = @_;
  return 0x8C          if $type->{name} eq 'Breakout';
  return $type->{mirw} if $type->{mirw};
  my @x = map { $_->{x} } @{ $type->{pins} };
  return @x ? min(@x) + max(@x) + GRID : 0;
}

# Pin eines ungedrehten Bauteils -> (x, y am Koerper, x, y am Ende des Stummels)
sub pin_line {
  my ($type, $device, $pin) = @_;
  my $direction = $DIRECTION{ $pin->{dir} } or die "$type->{name}.$pin->{name}: Richtung $pin->{dir} unbekannt\n";
  my ($vx, $vy) = @$direction;
  my $x = $pin->{x};
  ($x, $vx) = (mirror_w($type) - $x, -$vx) if $device->{flags} =~ /A/;
  ($x, my $y) = ($device->{x} + $x, $device->{y} + $pin->{y});
  return ($x, $y, $x + $vx * $pin->{len}, $y + $vy * $pin->{len});
}

sub pin_info {
  my ($m, $device, $number) = @_;
  my $type = type_of($m, $device);
  return $type ? $type->{pins}[ $number - 1 ] : undef;
}

sub pin_name {
  my ($m, $device, $number) = @_;
  my $pin = pin_info($m, $device, $number);
  return $pin ? $pin->{name} : "p$number";
}

# Pinnummer zu Name (genau, sonst ohne Gross-/Kleinschreibung) oder Nummer
sub pin_no {
  my ($m, $device, $ref) = @_;
  return $ref if $ref =~ /^\d+$/;
  my $type  = type_of($m, $device) or return undef;
  my @names = map { $_->{name} } @{ $type->{pins} };
  for my $same (sub { $_[0] eq $ref }, sub { lc $_[0] eq lc $ref }) {
    my ($index) = grep { $same->($names[$_]) } 0 .. $#names;
    return $index + 1 if defined $index;
  }
  return undef;
}

sub dev_label {
  my ($device) = @_;
  return "#$device->{id}" . ($device->{name} ? "[$device->{name}]" : '');
}

sub dev_name { return $_[0]{name} // "#$_[0]{id}" }
sub net_name { return $_[0]{name} // "N$_[0]{id}" }

# Bauteil per Name oder #hexid; undef, wenn es keins gibt
sub find_dev {
  my ($circuit, $ref) = @_;
  return $circuit->{dev}{ uc $1 } if $ref =~ /^#([0-9A-Fa-f]+)$/;
  my @named = grep { ($_->{name} // '') eq $ref } devices($circuit);
  die "Bauteil '$ref' ist nicht eindeutig (" . @named . " Treffer). Verwende #<id>.\n" if @named > 1;
  return $named[0] // $circuit->{dev}{ uc $ref };
}

# Unterschaltung zu einem Bauteil (Instanzkopie bevorzugt)
sub circuit_for_instance {
  my ($m, $device) = @_;
  my ($copy) = grep { $_->{node}{instnode} && $_->{node}{instnode} == $device->{node} } @{ $m->{circuits} };
  return $copy // circuit_of_type($m, $device->{type});
}

# Instanzkopien eines Typs in allen Bauteilen entfernen -> Aenderungen fuer apply_edits
sub drop_instance_copies {
  my ($type_key, @circuits) = @_;
  my @devices = grep { $_->{type} eq $type_key } map { devices($_) } @circuits;
  return map { replace_node($_, '') } map { kids($_->{node}, 'E') } @devices;
}

sub circuit_of_type {
  my ($m, $key) = @_;
  my ($circuit) = grep { $_->{owner} eq "type:$key" } @{ $m->{circuits} };
  return $circuit;
}

1;

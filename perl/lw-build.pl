#!/usr/bin/perl
# lw-build: Schaltung per Bauplan (Textdatei) aendern - Bauteile entfernen/einfuegen, Pins verbinden, Leitungen zeichnen.
#
#   perl lw-build.pl <ein.cct> <bauplan.txt> <aus.cct>
#
# Bauplan, ein Befehl pro Zeile (# = Kommentar). REF = Bauteilname, #id oder Bereich #E..#1D. PIN = Pinname oder -nummer.
#   delete REF...                     Bauteile entfernen (ihre Pins werden aus den Netzen geloest)
#   disconnect REF.PIN...             Pins aus ihren Netzen loesen
#   place NAME TYP [@x,y[,s]]         neues Bauteil, Name NAME (s = gespiegelt). Fehlt der Typ in der Datei, wird er aus
#                                     den Bibliotheken geholt (LogicWorks-LIBS, dann LW_LIBDIRS, sonst *.clf im
#                                     aktuellen Ordner). "Typ {Gruppe Nr}" meint genau diesen Typ der Datei.
#   library DATEI.clf                 Typen bevorzugt aus dieser Bibliothek holen
#   connect NETZ REF.PIN...           Pins ins Netz NETZ legen. Gibt es NETZ noch nicht, wird das noch namenlose Netz des
#                                     ersten angeschlossenen Pins so genannt, sonst ein neues angelegt.
#   gate NAME TYP PIN=NETZ... [@x,y]  place + connect in einem Schritt, z. B.  gate G1 NAND-2 INA=Push INB=Push OUT=nPush
#   nand2 NAME A B Y [@x,y]           Kurzform fuer NAND-2 mit INA=A INB=B OUT=Y
#   rename ALT NEU                    Netz umbenennen
#   grid x,y,dx,dy,zeilen             Raster fuer Bauteile ohne @x,y (Standard: rechts neben der Schaltung)
#   anordnen [@x,y]                   alle Bauteile ohne @x,y nach Signalfluss in Spalten anordnen
#   bus NAME X                        senkrechte Busleitung bei x = X anlegen
#   breakout BUS s0,s1,... @Y [links] Breakout an den Bus setzen (Signale von oben nach unten, nach rechts oder links);
#                                     jedes Signal wird mit dem gleichnamigen Netz verbunden
#   busjoin BUS1 BUS2... Y            Buslinien unten bei y = Y waagrecht zu einem Bus verbinden
#   wire NETZ... | wire alle          Netze als Leitungen zeichnen (alle: die von lw-build angelegten)
#   wire zuerst NETZ...               diese Netze vor den anderen legen, in dieser Reihenfolge
#   wire anbinden NETZ... | alle      Pins mit Namens-Stummel an die Zeichnung ihres Netzes anschliessen
# Koordinaten dezimal oder 0x.. hexadezimal (LogicWorks-Einheiten, Raster 70).
# Ohne wire werden neue Verbindungen als Anschlussstummel mit Netznamen gezeichnet ("Verbindung per Name"). wire und
# anordnen wirken am Ende des Bauplans. Danach prueft lw-build die Ausgabedatei mit lw-check. Exit-Code 1, wenn eine
# Verbindung nicht gezeichnet werden konnte.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use List::Util qw(max min);
use LWbuses;
use LWcct;
use LWedit;
use LWlayout;
use LWlib;
use LWwires;

use constant GRID => LWcct::GRID;

# Befehl => [Aufruf, kleinste und groesste Zahl der Worte dahinter, Funktion]
my %COMMAND = (
  delete     => [ 'delete REF...',                    1, undef, \&delete_devices ],
  disconnect => [ 'disconnect REF.PIN...',            1, undef, \&disconnect ],
  place      => [ 'place NAME TYP [@x,y]',            2, undef, \&place ],
  gate       => [ 'gate NAME TYP PIN=NETZ... [@x,y]', 2, undef, \&gate ],
  nand2      => [ 'nand2 NAME A B Y [@x,y]',          4, 4,     \&gate ],
  connect    => [ 'connect NETZ REF.PIN...',          2, undef, \&connect_net ],
  rename     => [ 'rename ALT NEU',                   2, 2,     \&rename_net ],
  library    => [ 'library DATEI.clf',                1, undef, sub { } ],    # wirkt schon beim Holen der Typen
  grid       => [ 'grid x,y,dx,dy,zeilen',            1, 1,     \&set_grid ],
  anordnen   => [ 'anordnen [@x,y]',                  0, 0,     \&request_layout ],
  bus        => [ 'bus NAME X',                       2, 2,     \&add_bus ],
  breakout   => [ 'breakout BUS SIG,SIG,... @y [links]',  2, 3, \&add_breakout ],
  busjoin    => [ 'busjoin BUS1 BUS2... Y',           3, undef, \&join_buses ],
  wire       => [ 'wire NETZ... | wire alle | wire zuerst NETZ... | wire anbinden NETZ...|alle', 1, undef, \&request_wires ],
);

LWcct::options('perl lw-build.pl <ein.cct> <bauplan.txt> <aus.cct>', 3);
my ($in, $plan_file, $out) = @ARGV;
LWcct::refuse_overwrite($out, $in, $plan_file);

my @plan  = read_plan($plan_file);
my $m     = load_types(LWcct::load($in), @plan);
my $edit  = LWedit->new($m);
my $buses = LWbuses->new($edit);
my $grid  = default_grid();
my $layout;                                        # linke obere Ecke fuer anordnen
my %wires = (draw => [], first => [], attach => []);

with_line($_, $COMMAND{ $_->{name} }[3]) for @plan;
$buses->check;
$edit->connect_open_pins;
LWlayout::arrange($edit, @$layout) if $layout;
my @undrawn = draw_wires();
$edit->name_split_nets;

LWcct::save($out, $edit->text(sub { $buses->text(@_) }));
printf "geschrieben: %s  (%d Bauteile, %d Netze, naechste Objekt-ID %s)\n",
  $out, scalar $edit->devices, scalar $edit->live_nets, LWcct::hxs($edit->{next_object});
system($^X, "$FindBin::Bin/lw-check.pl", $out);    # nur Anzeige: Zwischenstaende duerfen z. B. offene Eingaenge haben

if (@undrawn) {
  warn 'FEHLER: ', scalar @undrawn,
    " Netz(e) nur per Namen verbunden. Bauteile anders setzen (Abstand, \@x,y) und neu bauen.\n";
  exit 1;
}

# ---------------------------------------------------------------- Bauplan lesen
# -> Befehle { line, name, words, position }; position = Text hinter @ oder undef
sub read_plan {
  my ($file) = @_;
  my @lines = split /\r?\n/, LWcct::slurp($file);
  my @plan;
  for my $number (1 .. @lines) {
    my $text = $lines[ $number - 1 ];
    $text =~ s/^\s*#.*//;
    $text =~ s/#(?![0-9A-Fa-f]+(?:[.\s]|$)).*//;    # #1A und #1A.PIN sind Bauteile
    my ($name, @words) = split ' ', $text or next;
    my ($position) = map { /^\@(.+)/ } reverse @words;
    my %command = (line => $number, name => lc $name, words => [ grep { !/^\@./ } @words ], position => $position);
    with_line(\%command, \&check_command);
    push @plan, \%command;
  }
  return @plan;
}

sub with_line {
  my ($command, $action) = @_;
  eval { $action->($command); 1 } or die "Bauplan Zeile $command->{line}: $@";
  return;
}

sub check_command {
  my ($command) = @_;
  my $entry = $COMMAND{ $command->{name} } or die "unbekannter Befehl '$command->{name}'\n";
  my ($usage, $least, $most) = @$entry;
  my @words = @{ $command->{words} };
  die "$usage\n" if @words < $least || defined $most && @words > $most;
  if ($command->{name} eq 'nand2') {
    my ($name, $a, $b, $y) = @words;
    $command->{words} = [ $name, 'NAND-2', "INA=$a", "INB=$b", "OUT=$y" ];
  }
  split_gate($command) if $command->{name} =~ /^(?:gate|nand2)$/;
  $command->{type} = join ' ', @words[ 1 .. $#words ] if $command->{name} eq 'place';
  return;
}

# NAME TYP... PIN=NETZ... -> type und nets (Pin -> Netz)
sub split_gate {
  my ($command) = @_;
  my (undef, @words) = @{ $command->{words} };
  my @type;
  push @type, shift @words while @words && $words[0] !~ /=/;
  for my $word (@words) {
    my ($pin, $net) = $word =~ /^([^=]+)=(.+)$/ or die "erwarte PIN=NETZ statt '$word'\n";
    $command->{nets}{$pin} = $net;
  }
  $command->{type} = join ' ', @type;
  # ein offener STB-Ausgang laesst LogicWorks beim Laden abstuerzen: dann die Fassung ohne STB
  $command->{type} = 'Hex Keyboard wo/STB'
    if $command->{type} eq 'Hex Keyboard' && !grep { uc eq 'STB' } keys %{ $command->{nets} };
  return;
}

sub coordinates {
  my ($text) = @_;
  return map { coordinate($_) } split /,/, $text;
}

sub coordinate {
  my ($text) = @_;
  return "${1}1" * hex $2 if $text =~ /^(-?)0x([0-9a-f]+)$/i;
  return $text + 0 if $text =~ /^[-+]?\d+$/;
  die "'$text' ist keine ganze Zahl\n";
}

# ---------------------------------------------------------------- fehlende Typen holen
# Typen des Bauplans, die in der Datei fehlen, einfuegen -> neues Modell
sub load_types {
  my ($m, @plan) = @_;
  with_line($_, \&prefer_library) for grep { $_->{name} eq 'library' } @plan;
  my %known = map { ($_->{name} => 1) } LWcct::types($m);
  my @missing;
  for my $name (map { $_->{type} // () } @plan) {
    next if $name =~ /\{[0-9A-F]+ [0-9A-F]+\}$/;    # Typ mit Schluessel ist in der Datei
    push @missing, $name unless $known{$name}++;
  }
  my %is_block = map { ($_ => 1) } grep { my (undef, $node) = LWlib::find_type($_); $node && LWlib::is_block($node) } @missing;
  $m = insert_block($m, $_) for grep { $is_block{$_} } @missing;
  if (my @simple = grep { !$is_block{$_} } @missing) {
    my ($raw, $imported) = LWlib::import_types($m, @simple);
    printf "  Typ aus Bibliothek uebernommen: %-22s [%s] aus %s\n", @$_ for @$imported;
    $m = LWcct::load_raw($raw, $in);
  }
  my @signal_lists = map { $_->{words}[1] } grep { $_->{name} eq 'breakout' } @plan;
  return insert_breakout_types($m, @signal_lists);
}

sub prefer_library {
  my ($command) = @_;
  my $name = join ' ', @{ $command->{words} };
  my ($file) = grep { -e } $name, map { "$_/$name" } $FindBin::Bin, @LWlib::LIBDIRS;
  push @LWlib::PREFER, $file // die "Bibliothek $name nicht gefunden\n";
  return;
}

# Baustein (Bibliothekseintrag mit Innenschaltung): auspacken und mit dem Symbol der Bibliothek einfuegen
sub insert_block {
  my ($m, $name) = @_;
  my ($lib) = LWlib::find_type($name);
  my $before = LWcct::temp_file('.cct', $m->{raw});
  my ($inner, $after) = map { LWcct::temp_file('.cct') } 1 .. 2;
  LWcct::tool_output('lw-clf.pl', 'extract', $lib->{file}, $name, $inner);
  LWcct::tool_output('lw-baustein.pl', $before, $inner, $name, $after, '--symbol', $lib->{file});
  printf "  Baustein aus Bibliothek uebernommen: %s aus %s\n", $name, $lib->{file};
  return LWcct::load_raw(LWcct::slurp($after), $in);
}

# Breakout-Typen, die fuer die Signallisten "s0,s1,.." noch fehlen, erzeugen
sub insert_breakout_types {
  my ($m, @signal_lists) = @_;
  my $used  = LWlib::used_keys($m);
  my %known = breakout_types($m);
  my $text  = '';
  for my $signals (grep { !$known{$_}++ } @signal_lists) {
    my $key = LWlib::new_key($used, LWlib::BREAKOUT_GROUP);
    $text .= LWlib::breakout_type([ split /,/, $signals ], $key);
    print "  Breakout-Typ erzeugt: [$key] $signals\n";
  }
  return $text ? LWcct::load_raw(LWlib::insert_types($m, $text), $in) : $m;
}

# Signale von oben nach unten "s0,s1,.." -> Breakout-Typ
sub breakout_types {
  my ($m) = @_;
  my %types;
  for my $type (grep { $_->{name} eq 'Breakout' } LWcct::types($m)) {
    my (undef, @pins) = @{ $type->{pins} };
    $types{ join ',', map { $_->{name} } sort { $a->{y} <=> $b->{y} } @pins } = $type;
  }
  return %types;
}

# ---------------------------------------------------------------- Befehle: Bauteile und Netze
sub delete_devices {
  my ($command) = @_;
  for my $ref (@{ $command->{words} }) {
    $edit->delete_device($_) for $edit->find_devices($ref);
  }
  return;
}

sub disconnect {
  my ($command) = @_;
  $edit->detach($edit->find_pin($_)) for @{ $command->{words} };
  return;
}

sub connect_net {
  my ($command) = @_;
  my ($net, @refs) = @{ $command->{words} };
  $edit->connect_pins($net, map { $edit->find_pin($_) } @refs);
  return;
}

sub rename_net {
  my ($command) = @_;
  my ($old, $new) = @{ $command->{words} };
  $edit->rename_net($edit->net_named($old) // die("Netz $old nicht gefunden\n"), $new);
  return;
}

sub gate {
  my ($command) = @_;
  my $device = place($command);
  my $nets   = $command->{nets} // {};
  $edit->connect_pins($nets->{$_}, $edit->pin_of($device, $_)) for sort keys %$nets;
  return;
}

sub place {
  my ($command) = @_;
  my $name = $command->{words}[0];
  my $type = $edit->find_type($command->{type});
  my %place = defined $command->{position} ? fixed_place($name, $type, $command->{position}) : next_grid_place();
  return $edit->place($type, name => $name, %place);
}

# @x,y[,s] so verschoben, dass die Pins im Raster liegen; sonst kann wire ihre Netze nicht zeichnen
sub fixed_place {
  my ($name, $type, $position) = @_;
  my ($at_x, $at_y, $mirror, @more) = split /,/, $position;
  die "erwarte \@x,y oder \@x,y,s statt \@$position\n" if @more || !defined $at_y || lc($mirror // 's') ne 's';
  my %place = (x => coordinate($at_x), y => coordinate($at_y), flags => defined $mirror ? 'A' : '');
  if (my $pin = $type->{pins}[0]) {
    my ($pin_x, $pin_y) = LWcct::pin_line($type, \%place, $pin);
    my ($dx, $dy) = map { my $over = $_ % GRID; $over > GRID / 2 ? $over - GRID : $over } $pin_x, $pin_y;
    $place{x} -= $dx;
    $place{y} -= $dy;
    print "  $name: \@$at_x,$at_y -> \@$place{x},$place{y} (Pins ins 70er-Raster)\n" if $dx || $dy;
  }
  return %place;
}

# ---------------------------------------------------------------- Befehle: Anordnung
sub default_grid {
  my @devices = $edit->devices;
  my ($x, $y) = @devices ? (max(map { $_->{x} } @devices) + 2100, min(map { $_->{y} } @devices)) : (0, 0);
  return { x => $x, y => $y, dx => 1890, dy => 630, rows => 13, placed => 0 };
}

sub set_grid {
  my ($command) = @_;
  my @numbers = coordinates($command->{words}[0]);
  die "grid x,y,dx,dy,zeilen (zeilen ab 1)\n" unless @numbers == 5 && $numbers[4] >= 1;
  $grid = { placed => 0 };
  @$grid{qw(x y dx dy rows)} = @numbers;
  return;
}

sub next_grid_place {
  my $row    = $grid->{placed} % $grid->{rows};
  my $column = ($grid->{placed}++ - $row) / $grid->{rows};
  return (x => $grid->{x} + $column * $grid->{dx}, y => $grid->{y} + $row * $grid->{dy}, flags => '', auto => 1);
}

sub request_layout {
  my ($command) = @_;
  my @corner = defined $command->{position} ? coordinates($command->{position}) : @$grid{qw(x y)};
  die "anordnen [\@x,y]\n" unless @corner == 2;
  $layout = \@corner;
  return;
}

# ---------------------------------------------------------------- Befehle: Busse und Leitungen
sub add_bus {
  my ($command) = @_;
  my ($name, $x) = @{ $command->{words} };
  $buses->add_line($name, coordinate($x));
  return;
}

sub join_buses {
  my ($command) = @_;
  my @names = @{ $command->{words} };
  my $y     = coordinate(pop @names);
  $buses->join_lines($y, @names);
  return;
}

sub add_breakout {
  my ($command) = @_;
  my ($bus, $signals, $side) = @{ $command->{words} };
  die "breakout braucht \@y\n" unless defined $command->{position};
  die "erwarte 'links' statt '$side'\n" if defined $side && lc $side ne 'links';
  my %types = breakout_types($m);
  $buses->add_breakout($bus, $types{$signals}, [ split /,/, $signals ], coordinate($command->{position}), defined $side);
  return;
}

sub request_wires {
  my ($command) = @_;
  my ($first, @names) = @{ $command->{words} };
  if    (lc $first eq 'zuerst')   { push @{ $wires{first} },  map { split /,/ } @names }
  elsif (lc $first eq 'anbinden') { push @{ $wires{attach} }, @names }
  else                            { push @{ $wires{draw} },   $first, @names }
  return;
}

# -> Meldungen zu nicht gezeichneten Netzen
sub draw_wires {
  return unless @{ $wires{draw} } || @{ $wires{attach} };
  my ($drawn, @failed) = LWwires::draw($edit, $buses, %wires);
  print "  Leitungen gezeichnet: $drawn Netze\n";
  warn "  FEHLER nicht gezeichnet (nur per Namen verbunden): $_\n" for @failed;
  return @failed;
}

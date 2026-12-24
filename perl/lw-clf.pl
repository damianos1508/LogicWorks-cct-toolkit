#!/usr/bin/perl
# lw-clf: LogicWorks-Bibliotheken (.clf) lesen und schreiben
#
#   perl lw-clf.pl list [LIB.clf]                    Bauteile mit Art und Pinnamen; ohne LIB alle Bibliotheken von LogicWorks
#   perl lw-clf.pl extract   LIB.clf NAME DATEI          Block auspacken (Unterschaltung als .cct, PROM/RAM als Rohdaten)
#   perl lw-clf.pl set LIB.clf NAME --circuit X.cct [--symbol H.cct] [--target NEU.clf]
#        Unterschaltung aus einer Schaltung mit Port In/Out (z. B. *_innen.cct). Das Symbol bleibt das des
#        vorhandenen Eintrags; fuer einen neuen Eintrag kommt es aus dem Typ NAME in H.cct.
#   perl lw-clf.pl set LIB.clf NAME --from H.cct [--target NEU.clf]
#        Eintrag aus dem Typ NAME in H.cct: Unterschaltung (Innenschaltung + Symbol) oder PROM/RAM (Daten + Symbol).
#   Mehrere Eintraege auf einmal: "set LIB.clf NAME1,NAME2,... --from H.cct"
#   perl lw-clf.pl copy LIB.clf --target NEU.clf    unveraendert neu schreiben (Pruefung, raeumt alte Fassungen weg)
#   Beim Schreiben bleibt die vorige Fassung als LIB.clf.bak.
#
# Aufbau einer .clf (geprueft an drei mit LogicWorks erstellten Bibliotheken, 2026-12-02):
#   (F1(y<8 hex: Position des Verzeichnisses>)  je Bauteil  (\x8E(\x8F Name auf 32 Zeichen)(\x8B<hex Laenge>"<Block>))
#   und (8(\x8F Name)(l..)(m0)[(wGruppe)](c PICT)(\x9B Box) Attribute (9 Pins))   dann
#   (t(u(g "Name)(x<hex Pos. des 8-Eintrags>)(~<8 hex Pos. des \x8E-Eintrags>))...))
#   Block einer Unterschaltung = eine Schaltungsdatei: (F41000103 D(9 n(7(\x88 0|1)(h Port))..)(\x85 Timing.Save)
#   Typen (8..) und die Schaltung (E..); Ports nach y, dann x sortiert. Block eines PROM = Inhalt von (e(r..)).
#   \x8D/\x8C-Eintraege sind alte Fassungen ohne Verzeichniseintrag; beim Schreiben fallen sie weg.
#   Grundbausteine von LogicWorks (Gatter, Flipflops, Schalter ...) haben keinen Block, im Verzeichnis steht (~00000000).
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use LWcct;
use LWlib;
use LWlogic;

use constant {
  BLOCK_ENTRY => "\x8E",
  NAME_LENGTH => 32,
  FILE_HEAD   => '(F1(y%08X)',
};
my %PORT_CODE = (In => 0, Out => 1, Bidir => 2);
my %COMMAND   = (    # Name -> [Funktion, kleinste und groesste Zahl der Angaben dahinter]
  list    => [ \&list_libraries, 0, 1 ],
  extract => [ \&extract_block,  3, 3 ],
  set     => [ \&set_entries,    2, 2 ],
  copy    => [ \&copy_library,   1, 1 ],
);

my $usage  = 'perl lw-clf.pl list|extract|set|copy LIB.clf ... (siehe Kopf der Datei)';
my %option = LWcct::options($usage, [1], 'circuit=s', 'symbol=s', 'from=s', 'target=s');
my ($command, @arguments) = @ARGV;
my ($run, $least, $most) = @{ $COMMAND{$command} // die "unbekannter Befehl $command\nAufruf: $usage\n" };
die "Aufruf: $usage\n" if @arguments < $least || @arguments > $most;
$run->(@arguments);

# ---------------------------------------------------------------- Befehle
sub list_libraries {
  my ($file) = @_;
  my @files = defined $file ? $file : LWlib::libfiles();
  die 'keine Bibliothek gefunden (' . join(', ', @LWlib::LIBDIRS) . ")\n" unless @files;
  for my $library (@files) {
    print "== $library\n" unless defined $file;
    for my $entry (@{ read_library($library) }) {
      my $block = $entry->{block};
      my $kind  = !defined $block ? 'Grundbaustein' : $block =~ /^\(F/ ? 'Unterschaltung' : 'PROM/RAM-Daten';
      printf "%-32s %-15s %8s  %s\n", $entry->{name}, $kind, defined $block ? length($block) . ' B' : '', "@{ $entry->{pins} }";
    }
  }
  return;
}

sub extract_block {
  my ($file, $name, $out) = @_;
  LWcct::refuse_overwrite($out, $file);
  my ($entry) = grep { $_->{name} eq $name } @{ read_library($file) } or die "$name nicht in $file\n";
  my $block = $entry->{block} // die "$name ist ein Grundbaustein von LogicWorks, er hat keinen Block zum Auspacken\n";
  LWcct::write_file($out, $block);
  print "$name -> $out (" . length($block) . " Byte)\n";
  return;
}

sub copy_library {
  my ($file) = @_;
  my $target = $option{target} // die "--target fehlt\n";
  write_library($target, read_library($file));
  print "geschrieben: $target (" . (-s $target) . " Byte)\n";
  return;
}

sub set_entries {
  my ($file, $names) = @_;
  my $target = $option{target} // $file;
  LWcct::refuse_overwrite($target, @option{qw(circuit from symbol)});
  die "LogicWorks laeuft - bitte erst schliessen (es haelt Bibliotheken offen)\n" if logicworks_runs();
  my $entries = -e $file ? read_library($file) : [];
  for my $name (split /,/, $names) {
    my ($old) = grep { $_->{name} eq $name } @$entries;
    my $new = new_entry($name, $old);
    if ($old) {
      %$old = %$new;
      print "ersetzt: $name\n";
      next;
    }
    push @$entries, $new;
    print "neu:     $name\n";
  }
  write_library($target, $entries);
  print "geschrieben: $target (" . @$entries . ' Eintraege, ' . (-s $target) . " Byte)\n";
  return;
}

# LW_PROGRAMM und LW_CLF_TROTZDEM sind nur fuer den Test. tasklist ohne Schalter: Git Bash macht aus /FI einen Pfad.
sub logicworks_runs {
  return if $ENV{LW_CLF_TROTZDEM};
  my $program = $ENV{LW_PROGRAMM} // 'LogicWorks.exe';
  return `tasklist` =~ /^\Q$program\E\s/mi;
}

# ---------------------------------------------------------------- Bibliothek lesen und schreiben
# -> [{ name, symbol => Text des 8-Eintrags, block => Inhalt oder undef, pins => [Namen] }, ..]
sub read_library {
  my ($file) = @_;
  my $lib  = { raw => LWcct::slurp($file) };
  my $root = LWcct::parse($lib->{raw})->{kids}[0];
  die "$file: keine Bibliothek\n" unless $lib->{raw} =~ /^\(F1\(/;
  my $directory = LWcct::kid($root, 't') or die "$file: kein Verzeichnis (t)\n";
  my %node_at   = map { $_->{start} => $_ } @{ $root->{kids} };
  my @entries;
  for my $record (LWcct::kids($directory, 'u')) {
    my $name = LWcct::required($record, 'g')->{str};
    my ($symbol_at, $block_at) = map { hex LWcct::at(LWcct::required($record, $_)) } 'x', '~';
    my ($symbol, $block) = @node_at{ $symbol_at, $block_at };
    die "$file: Verzeichnis zeigt fuer $name ins Leere\n"
      unless $symbol && $symbol->{tag} eq '8' && (!$block_at || $block && $block->{tag} eq BLOCK_ENTRY);
    my @pins = grep { defined } map { LWcct::kid($_, 'h') } LWcct::kids(LWcct::kid($symbol, '9'), LWcct::PIN_CODE);
    push @entries, {
      name   => $name,
      symbol => LWcct::raw($lib, $symbol),
      block  => $block_at ? LWcct::blob($lib, LWcct::required($block, LWcct::LIB_BLOCK)) : undef,
      pins   => [ map { $_->{str} } @pins ],
    };
  }
  return \@entries;
}

# Erst in eine Zwischendatei schreiben und gegenlesen; die Bibliothek wird erst danach ersetzt, die alte bleibt als .bak
sub write_library {
  my ($file, $entries) = @_;
  my $new = "$file.tmp";
  LWcct::write_file($new, library_text($entries));
  if (my $difference = difference($entries, $new)) {
    unlink $new;
    die "Gegenlesen: $difference";
  }
  if (-e $file) {
    unlink "$file.bak";
    rename $file, "$file.bak" or die "$file.bak: $!\n";
  }
  rename $new, $file or die "$file: $! (neue Fassung liegt in $new)\n";
  return;
}

sub library_text {
  my ($entries) = @_;
  my $head_length = length sprintf FILE_HEAD, 0;
  my ($body, $directory) = ('', '');
  for my $entry (@$entries) {
    my $block_at = 0;
    if (defined $entry->{block}) {
      $block_at = $head_length + length $body;
      my $block = LWcct::entry(LWcct::LIB_BLOCK, sprintf('%X"', length $entry->{block}), $entry->{block});
      $body .= LWcct::entry(BLOCK_ENTRY, padded_name($entry->{name}), $block);
    }
    my $symbol_at = $head_length + length $body;
    $body .= $entry->{symbol};
    $directory .= LWcct::entry('u', LWcct::str_tag('g', $entry->{name}),
      LWcct::entry('x', LWcct::hxs($symbol_at)), LWcct::entry('~', sprintf '%08X', $block_at));
  }
  return sprintf(FILE_HEAD, $head_length + length $body) . $body . LWcct::entry('t', $directory) . ')';
}

sub padded_name {
  my ($name) = @_;
  die "Name '$name' laenger als " . NAME_LENGTH . " Zeichen\n" if length $name > NAME_LENGTH;
  return LWcct::entry(LWlib::LIB_NAME, sprintf(' %X "%-*s', length $name, NAME_LENGTH, $name));
}

# Unterschied zwischen den Eintraegen und der geschriebenen Datei; '' = gleich
sub difference {
  my ($entries, $file) = @_;
  my $written = eval { read_library($file) } or return $@;
  return "Anzahl falsch\n" unless @$written == @$entries;
  for my $i (0 .. $#$entries) {
    my ($is, $should) = ($written->[$i], $entries->[$i]);
    return "$should->{name} weicht ab\n"
      unless $is->{symbol} eq $should->{symbol} && ($is->{block} // '') eq ($should->{block} // '');
  }
  return '';
}

# ---------------------------------------------------------------- neuer Eintrag aus einer .cct
sub new_entry {
  my ($name, $old) = @_;
  if (defined $option{circuit}) {
    my $m = LWcct::load($option{circuit});
    my $symbol = $old ? $old->{symbol} : symbol_from_file($name);
    return { name => $name, block => circuit_block($m, $m->{top}), symbol => $symbol };
  }
  my $file = $option{from} // die "--circuit oder --from angeben\n";
  my $m    = LWcct::load($file);
  my $type = LWcct::type_named($m, $name) or die "Typ $name nicht in $file\n";
  return { name => $name, block => type_block($m, $type), symbol => library_symbol($m, $type) };
}

sub symbol_from_file {
  my ($name) = @_;
  my $file = $option{symbol} // die "$name ist neu: --symbol H.cct mit dem Typ $name angeben\n";
  my $m    = LWcct::load($file);
  my $type = LWcct::type_named($m, $name) or die "Typ $name nicht in $file\n";
  return library_symbol($m, $type);
}

sub type_block {
  my ($m, $type) = @_;
  return circuit_block($m, LWcct::circuit_of_type($m, $type->{key})) if LWcct::is_subcircuit($type);
  return LWcct::blob($m, LWlogic::prom_data_node($type)) if LWcct::kid($type->{node}, 'e');
  die "$type->{name}: weder Unterschaltung noch PROM-Daten - einfache Bauteile gehoeren in die LogicWorks-Bibliotheken\n";
}

# Typ-Eintrag einer .cct -> (8 ..) einer .clf; Unterschaltungen stehen ohne Gruppe in der Bibliothek
sub library_symbol {
  my ($m, $type) = @_;
  my $node    = $type->{node};
  my ($group) = split ' ', $type->{key};
  my $raw     = sub { my ($tag) = @_; my $kid = LWcct::kid($node, $tag); $kid ? LWcct::raw($m, $kid) : '' };
  my $box     = LWcct::kid($node, LWlib::BOX);
  my @own     = grep { !LWlib::is_library_attribute($_) } LWcct::kids($node, LWcct::ATTRIBUTE);
  return LWcct::entry('8',
    padded_name($type->{name}), $raw->('l'), '(m0)',
    $group eq LWlib::SUBCIRCUIT_GROUP ? '' : LWcct::entry('w', $group),
    $raw->('c'),
    $box ? LWlib::swapped_box($box) : '',
    (map { LWcct::raw($m, $_) } @own),
    library_pins($m, LWcct::required($node, '9')));
}

sub library_pins {
  my ($m, $list) = @_;
  my %known = map { $_ => 1 } 'W', 'I', 'h', LWcct::PIN_CODE, LWcct::PIN_LENGTH;
  my @pins;
  for my $pin (LWcct::kids($list, '7')) {
    my ($x, $y)   = LWcct::atoms(LWcct::kid($pin, 'W'));
    my $code      = LWcct::at(LWcct::kid($pin, LWcct::PIN_CODE)) // '0';
    my $direction = LWcct::at(LWcct::kid($pin, 'I')) // '3';
    my $length    = LWcct::at(LWcct::kid($pin, LWcct::PIN_LENGTH)) // '8C';
    push @pins, LWcct::entry(LWcct::PIN_CODE, "$x $y $code $direction",
      LWcct::str_tag('h', LWcct::required($pin, 'h')->{str}),
      (map { LWcct::raw($m, $_) } grep { !$known{ $_->{tag} } } @{ $pin->{kids} }),
      $length eq '8C' ? '' : LWcct::entry(LWcct::PIN_LENGTH, $length));
  }
  return LWcct::entry('9', LWcct::at($list), @pins);
}

# ---------------------------------------------------------------- Block einer Unterschaltung
sub circuit_block {
  my ($m, $circuit) = @_;
  my %needed;
  collect_types($m, $circuit, \%needed);
  my @types = grep { $needed{ LWcct::normkey(LWcct::at(LWcct::kid($_, 'U'))) } } LWcct::kids($m->{root}{kids}[0], '8');
  my ($head) = $m->{raw} =~ /^(\(F\w+ \w+)/;
  return ($head // '(F41000103 D') . port_list($circuit)
    . LWcct::entry(LWcct::ATTRIBUTE_KEY, '(G10)', LWcct::entry(LWcct::ATTRIBUTE_ID, '64'), LWcct::str_tag('g', 'Timing.Save'))
    . join('', map { LWcct::raw($m, $_) } @types, $circuit->{node}) . ')';
}

# Typschluessel, die eine Schaltung mit ihren Unterschaltungen braucht
sub collect_types {
  my ($m, $circuit, $needed) = @_;
  for my $key (map { $_->{type} } LWcct::devices($circuit)) {
    next if $needed->{$key}++;
    my $inner = LWcct::circuit_of_type($m, $key) or next;
    collect_types($m, $inner, $needed);
  }
  return;
}

# Ports der Schaltung nach y, dann x
sub port_list {
  my ($circuit) = @_;
  my @ports;
  for my $device (sort { $a->{y} <=> $b->{y} || $a->{x} <=> $b->{x} } LWcct::devices($circuit)) {
    my ($kind) = $device->{tname} =~ /^Port (In|Out|Bidir)$/ or next;
    my $name = $device->{name} // die "Port ohne Namen (#$device->{id})\n";
    push @ports, LWcct::entry('7', LWcct::entry(LWcct::PIN_CODE, $PORT_CODE{$kind}), LWcct::str_tag('h', $name));
  }
  return LWcct::entry('9', LWcct::hxs(scalar @ports), @ports);
}

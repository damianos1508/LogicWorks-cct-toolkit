#!/usr/bin/perl
# lw-test: Testablauf aus einer Testdatei (.lwt) mit lw-sim simulieren und Soll mit Ist vergleichen
#   perl lw-test.pl <test.lwt> [weitere.lwt ...] [--circuit X.cct] [--quiet] [--html DATEI] [--schritte VON-BIS]
#     --circuit X.cct   andere Schaltung statt der in der Testdatei (z. B. eine Kopie mit eingebautem Fehler)
#     --quiet             nur fehlerhafte Schritte und das Ergebnis ausgeben
#     --html DATEI        Tabelle (Nr, Eingaben, Soll, Ist, OK, Kommentar) als HTML-Ausschnitt schreiben
#     --schritte VON-BIS  nur diese Schritte vergleichen (Nummern wie in der Ausgabe, ab 0); simuliert wird ab 0 bis BIS
# Exit-Code 0 = alle Schritte richtig, 1 = mindestens ein Fehler, 2 = Fehler in der Testdatei
#
# Aufbau der Testdatei (Zeilen mit # am Anfang und alles ab " # " sind Kommentar):
#   schaltung ../X.cct                    Pfad relativ zur Testdatei
#   schritt 100                           Dauer eines Schritts in Zeiteinheiten (Standard 100)
#   abtasten 95                           Ablesezeitpunkt im Schritt (Standard: schritt - 5)
#   start 0                               Beginn des ersten Schritts (Standard 0)
#   eingang NAME REF[,REF..] [ruhe V] [puls VON BIS] [ab T]
#       REF = #id, Bauteilname oder Port-In-Name der obersten Ebene (Schalter 1 Bit, Hex Keyboard 4 Bit).
#       Mehrere REF = hoeherwertiges Bauteil zuerst (z. B. DI #3,#2 fuer zwei Hex-Tastaturen).
#       ohne puls: Pegel, gilt ab Schrittbeginn (+ab) bis zur naechsten Zuweisung; Anfangswert = ruhe (Standard 0)
#       mit puls:  Wert gilt nur von +VON bis +BIS im Schritt, sonst der Ruhewert (z. B. Taster, Reset LOW-aktiv)
#   takt NAME REF HOCH TIEF               in jedem Schritt: REF = 1 ab +HOCH, = 0 ab +TIEF (Handtakt am Schalter)
#   ausgang NAME SPEC[,SPEC..]            SPEC = alles, was lw-sim --watch kennt: REF.PIN, Netzname, INST/Netz.
#       Mehrere Bits = hoechstwertiges zuerst. Bereich REF.D3..D0 wird in der geschriebenen Reihenfolge erweitert.
#   simopt ARG ...                        zusaetzliche Optionen fuer lw-sim (z. B. --rom ...)
#   einbinden DATEI.lwt                   Festlegungen und Schritte einer anderen Testdatei uebernehmen (ohne deren schaltung)
#   gegenprobe                            Schaltung enthaelt absichtlich einen Fehler: bestanden, wenn der Test ihn findet
#   Schrittzeile:  NAME=WERT ... -> NAME=SOLL ...   [# Kommentar]     ("nichts" = keine Eingabe in diesem Schritt)
# Werte: Hex wie an Tastatur/Anzeige (A1), binaer mit genau so vielen Stellen wie Bits (C=01, SP=011),
#        0x.. / 0b.. erzwingen die Schreibweise. Soll zusaetzlich: Z = hochohmig, - = egal, binaer auch je Bit (0b1-0).
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use File::Basename qw(basename dirname);
use File::Spec ();
use List::Util qw(max min sum0);
use LWcct;

use constant {
  DEEPEST_INCLUDE => 5,
  WIDEST_INPUT    => 30,    # Spaltenbreite der Eingaben in der Ausgabe
};
my %DIRECTIVE = (
  schaltung  => \&read_circuit_line,
  gegenprobe => sub { $_[0]{counter_check} = 1 },
  schritt    => \&read_number,
  abtasten   => \&read_number,
  start      => \&read_number,
  eingang    => \&read_input,
  takt       => \&read_clock,
  ausgang    => \&read_output,
  simopt     => sub { my ($test, undef, @words) = @_; push @{ $test->{sim_options} }, @words },
);

my $usage  = 'perl lw-test.pl <test.lwt> [...] [--circuit X.cct] [--quiet] [--html DATEI] [--schritte VON-BIS]';
my %option = LWcct::options($usage, [1], 'circuit=s', 'quiet', 'html=s', 'schritte=s');
die "--schritte VON-BIS, z. B. --schritte 100-199\n" if defined $option{schritte} && $option{schritte} !~ /^\d+-\d+$/;
LWcct::refuse_overwrite($option{html}, @ARGV, $option{circuit}) if defined $option{html};

my ($right, $total, $failed_files, @html) = (0, 0, 0);
for my $file (@ARGV) {
  my $result = eval { run_test($file) };
  if (!$result) {
    print "FEHLER IN DER TESTDATEI $file: $@";
    exit 2;
  }
  $right += $result->{right};
  $total += $result->{total};
  $failed_files++ if $result->{right} != $result->{total};
}
printf "\nGESAMT: %d/%d Pruefungen richtig in %d Testdateien (Gegenprobe = 1 Pruefung)%s\n",
  $right, $total, scalar @ARGV, $failed_files ? ", $failed_files mit Fehlern" : '' if @ARGV > 1;
if (defined $option{html}) {
  LWcct::write_file($option{html}, join '', @html);
  print "HTML-Tabelle: $option{html}\n";
}
exit($right == $total ? 0 : 1);

# -> { right, total }: Zahl der richtigen und aller Pruefungen
sub run_test {
  my ($file) = @_;
  my $test = read_test($file);
  LWcct::refuse_overwrite($option{html}, $test->{circuit}) if defined $option{html};
  my ($first, $last) = step_range($test);
  my ($rows, $notes) = simulate($test, $last);
  my $steps = $test->{steps};
  printf "lw-test: %s  (Schaltung %s, %d Schritte%s)\n", basename($file), basename($test->{circuit}), scalar @$steps,
    defined $option{schritte} ? ", geprueft $first bis $last" : '';
  push @html, '<!-- lw-test ' . escape(basename($file)) . " -->\n",
    "<tr><th>Nr.</th><th>Eingaben</th><th>Soll</th><th>Ist</th><th>OK</th><th>Kommentar</th></tr>\n";
  my $width = min(WIDEST_INPUT, max(map { length $_->{text} } @$steps));
  my $right = grep { report_step($test, $_, $rows->[$_], $width) } $first .. $last;
  print "  Hinweis lw-sim: $_\n" for @$notes;
  return report_result($test, $right, $last - $first + 1);
}

sub step_range {
  my ($test) = @_;
  my $final = $#{ $test->{steps} };
  return (0, $final) unless defined $option{schritte};
  my ($first, $last) = split /-/, $option{schritte};
  die "--schritte $option{schritte}: erlaubt ist VON <= BIS <= $final (letzter Schritt dieser Datei)\n"
    if $first > $last || $last > $final;
  return ($first, $last);
}

# ---------------------------------------------------------------- Testdatei lesen
# -> { circuit, schritt, abtasten, start, counter_check, clock, sim_options,
#      inputs => [..], outputs => [..], steps => [{ line, text, set => [[Eingang, Wert]], expected => .., comment }] }
sub read_test {
  my ($file) = @_;
  my $test = { schritt => 100, start => 0, inputs => [], outputs => [], steps => [], sim_options => [] };
  for my $line (source_lines($file, 0)) {
    local $_ = $line->{text};
    next if /^\s*(?:#|$)/;
    my $comment = s/\s+#\s(.*)$// ? $1 : '';
    s/^\s+|\s+$//g;
    next unless length;
    my $where = 'Zeile ' . ($line->{file} eq $file ? '' : basename($line->{file}) . ':') . $line->{number};
    my ($word, @rest) = split ' ';
    if (my $read = $DIRECTIVE{ lc $word }) {
      $read->($test, { %$line, where => $where, word => lc $word }, @rest);
      next;
    }
    push @{ $test->{steps} }, read_step($test, $where, $_, $comment);
  }
  $test->{circuit} = File::Spec->rel2abs($option{circuit}) if defined $option{circuit};
  complete_test($test);
  return $test;
}

# Zeilen { file, number, text } einschliesslich eingebundener Dateien
sub source_lines {
  my ($file, $depth) = @_;
  die "einbinden zu tief verschachtelt\n" if $depth > DEEPEST_INCLUDE;
  die "$file kann nicht gelesen werden\n" unless -f $file && -r _;
  my @lines;
  my $number = 0;
  for my $text (split /\r?\n/, LWcct::slurp($file)) {
    $number++;
    if ($text =~ /^\s*einbinden\s+(\S+)/) {
      push @lines, source_lines(File::Spec->rel2abs($1, dirname($file)), $depth + 1);
      next;
    }
    next if $depth && $text =~ /^\s*(?:schaltung|gegenprobe)\b/;    # die einbindende Datei bestimmt Schaltung und Art
    push @lines, { file => $file, number => $number, text => $text };
  }
  return @lines;
}

sub read_circuit_line {
  my ($test, $line, $path) = @_;
  die "$line->{where}: schaltung DATEI.cct\n" unless defined $path;
  $test->{circuit} = File::Spec->rel2abs($path, dirname($line->{file}));
  return;
}

sub read_number {
  my ($test, $line, $value) = @_;
  $test->{ $line->{word} } = whole_number($value) ? $value : die "$line->{where}: Zahl erwartet\n";
  return;
}

sub whole_number { return defined $_[0] && $_[0] =~ /^\d+$/ }

sub read_input {
  my ($test, $line, $name, $references, @words) = @_;
  die "$line->{where}: eingang NAME REF\n" unless defined $references && length $references;
  my $input = { name => $name, references => [ split /,/, $references ], rest => '0', offset => 0 };
  while (defined(my $word = shift @words)) {
    if    ($word eq 'ruhe') { $input->{rest} = shift @words // die "$line->{where}: ruhe WERT\n" }
    elsif ($word eq 'puls') { $input->{pulse} = [ splice @words, 0, 2 ] }
    elsif ($word eq 'ab') {
      $input->{offset} = shift @words;
      die "$line->{where}: ab T mit T = Zahl ab 0\n" unless whole_number($input->{offset});
    }
    else { die "$line->{where}: unbekannt '$word'\n" }
  }
  add_named($test->{inputs}, $input);
  return;
}

sub read_clock {
  my ($test, $line, $name, $reference, $rise, $fall) = @_;
  die "$line->{where}: takt NAME REF HOCH TIEF\n" unless whole_number($rise) && whole_number($fall);
  $test->{clock} = { name => $name, reference => $reference, rise => $rise, fall => $fall };
  return;
}

sub read_output {
  my ($test, $line, $name, $specs) = @_;
  my @signals = map { expand_range($_) } split /,/, $specs // '';
  die "$line->{where}: ausgang NAME SPEC\n" unless @signals;
  add_named($test->{outputs}, { name => $name, signals => \@signals });
  return;
}

# "REF.D3..D0" -> REF.D3, REF.D2, REF.D1, REF.D0
sub expand_range {
  my ($spec) = @_;
  my ($prefix, $from, $to) = $spec =~ m{^(.+\.[A-Za-z/]*?)(\d+)\.\.[A-Za-z/]*?(\d+)$} or return $spec;
  return map { "$prefix$_" } $from <= $to ? $from .. $to : reverse $to .. $from;
}

# eine zweite Festlegung mit gleichem Namen ersetzt die erste
sub add_named {
  my ($list, $item) = @_;
  my ($old) = grep { $_->{name} eq $item->{name} } @$list;
  if ($old) { %$old = %$item }
  else      { push @$list, $item }
  return;
}

sub named {
  my ($list, $name) = @_;
  my ($item) = grep { $_->{name} eq $name } @$list;
  return $item;
}

sub read_step {
  my ($test, $where, $text, $comment) = @_;
  my ($inputs, $expected) = split /\s*->\s*/, $text, 2;
  my @set    = pairs($where, 'Zuweisung NAME=WERT', grep { $_ ne 'nichts' } split ' ', $inputs // '');
  my @expect = pairs($where, 'Erwartung NAME=WERT', split ' ', $expected // '');
  for my $name (map { $_->[0] } @set) {
    die "$where: Eingang '$name' ist nicht mit 'eingang' festgelegt\n" unless named($test->{inputs}, $name);
  }
  for my $name (map { $_->[0] } @expect) {
    die "$where: Ausgang '$name' ist nicht mit 'ausgang' festgelegt\n" unless named($test->{outputs}, $name);
  }
  return { where => $where, text => $inputs, set => \@set, expected => \@expect, comment => $comment };
}

sub pairs {
  my ($where, $kind, @tokens) = @_;
  return map { /^([^=]+)=(.+)$/ ? [ $1, $2 ] : die "$where: '$_' ist keine $kind\n" } @tokens;
}

# Angaben pruefen und die Bitbreite der Eingaenge aus den Bauteiltypen ergaenzen
sub complete_test {
  my ($test) = @_;
  my $circuit = $test->{circuit} // die "keine Zeile 'schaltung'\n";
  die "Schaltung $circuit nicht gefunden\n" unless -f $circuit;
  die "keine Schritte\n"                    unless @{ $test->{steps} };
  my $length = $test->{schritt};
  $test->{abtasten} //= $length - 5;
  die "abtasten ($test->{abtasten}) muss kleiner als schritt ($length) sein\n" unless $test->{abtasten} < $length;

  my $top = LWcct::load($circuit)->{top};
  for my $input (@{ $test->{inputs} }) {
    my $what = "Eingang $input->{name}";
    $input->{widths} = [ map { source_width($top, $_, $what) } @{ $input->{references} } ];
    $input->{width}  = sum0(@{ $input->{widths} });
    $input->{rest}   = [ bits_of($input->{rest}, $input->{width}, "$what ruhe") ];
    next unless $input->{pulse};
    my ($from, $to) = @{ $input->{pulse} };
    die "$what: puls VON BIS mit 0 <= VON < BIS <= $length\n"
      unless whole_number($from) && whole_number($to) && $from < $to && $to <= $length;
  }
  if (my $clock = $test->{clock}) {
    die "takt: 0 <= HOCH < TIEF <= $length\n" unless $clock->{rise} < $clock->{fall} && $clock->{fall} <= $length;
    source_width($top, $clock->{reference}, 'Takt');
  }
  return;
}

sub source_width {
  my ($top, $reference, $what) = @_;
  my $device = LWcct::find_dev($top, $reference) or die "$what: Bauteil '$reference' nicht gefunden\n";
  return $device->{tname} =~ /^Hex Keyboard/ ? 4 : 1;
}

# ---------------------------------------------------------------- Werte
# Text -> Liste von Bits (hoechstwertiges zuerst): 0, 1, Z, - (egal)
sub bits_of {
  my ($text, $width, $what) = @_;
  return ('-') x $width if $text =~ /^[-xX]$/;
  return ('Z') x $width if $text =~ /^[zZ]$/;
  my ($binary) = $text =~ /^0b([01zZxX-]+)$/;
  $binary //= $text if $width > 1 && length $text == $width && $text =~ /^[01zZ-]+$/;
  if (defined $binary) {
    die "$what: $text hat " . length($binary) . " Bit, erwartet $width\n" if length $binary > $width;
    return ((0) x ($width - length $binary), map { /[xX-]/ ? '-' : uc } split //, $binary);
  }
  my ($digits) = $text =~ /^(?:0x)?([0-9A-Fa-f]+)$/ or die "$what: Wert '$text' nicht lesbar\n";
  my $value = hex $digits;
  die "$what: $text passt nicht in $width Bit\n" if $value >= 2**$width;
  return map { $value >> $_ & 1 } reverse 0 .. $width - 1;
}

# Bits -> Anzeige: unter 4 Bit binaer, sonst hex; Z, - und X bleiben sichtbar
sub show_bits {
  my @bits = @_;
  for my $symbol ('Z', '-') {
    return $symbol unless grep { $_ ne $symbol } @bits;
  }
  return join '', @bits if @bits < 4 || grep { !/^[01]$/ } @bits;
  return sprintf '%0*X', int((@bits + 3) / 4), number_of(@bits);
}

sub number_of {
  my @bits  = @_;
  my $value = 0;
  $value = 2 * $value + $_ for @bits;
  return $value;
}

# ---------------------------------------------------------------- Simulation
# -> (Zeilen mit Werten der Ausgaenge je Schritt 0 .. $last, Hinweise von lw-sim)
sub simulate {
  my ($test, $last) = @_;
  my ($start, $length) = @$test{qw(start schritt)};
  my $schedule = schedule($test);
  my @command  = (
    $^X, "$FindBin::Bin/lw-sim.pl", $test->{circuit},
    '--time',   $start + ($last + 1) * $length,
    '--sample', $start + $test->{abtasten} . ",$length",
    '--watch',  join(',', map { @{ $_->{signals} } } @{ $test->{outputs} }),
    @{ $test->{sim_options} },
  );
  for my $reference (sort keys %$schedule) {
    my $values = $schedule->{$reference};
    push @command, '--set', "$reference=" . join ',', map { "$values->{$_}\@$_" } sort { $a <=> $b } keys %$values;
  }
  open my $sim, '-|', @command or die "lw-sim startet nicht\n";
  my @lines = map { s/\r?\n\z//r } <$sim>;
  close $sim;
  die 'lw-sim meldet einen Fehler (Exit ' . ($? >> 8) . ")\n" if $?;

  my (@rows, @notes, $in_table);
  for my $line (@lines) {
    if ($line =~ /^\s+t\s/) {
      $in_table = 1;
      next;
    }
    if ($in_table && $line =~ /^\s*\d+\s+(.*)$/) {
      push @rows, [ split ' ', $1 ];
      next;
    }
    $in_table = 0;
    push @notes, $line if $line =~ /\S/;
  }
  die 'lw-sim lieferte ' . @rows . ' Zeilen statt ' . ($last + 1) . "\n" unless @rows > $last;
  return (\@rows, \@notes);
}

# Zeitplan je Bauteil: { REF => { Zeit => Wert } }
sub schedule {
  my ($test) = @_;
  my ($length, $clock) = @$test{qw(schritt clock)};
  my %schedule;
  set_input(\%schedule, $_, $_->{rest}, 0) for @{ $test->{inputs} };
  $schedule{ $clock->{reference} }{0} = 0 if $clock;
  my $time = $test->{start};
  for my $step (@{ $test->{steps} }) {
    for my $assignment (@{ $step->{set} }) {
      my ($name, $value) = @$assignment;
      my $input = named($test->{inputs}, $name);
      my @bits  = bits_of($value, $input->{width}, "$step->{where}, Eingang $name");
      die "$step->{where}: Eingang $name braucht 0/1 oder Z\n" if grep { $_ eq '-' } @bits;
      if ($input->{pulse}) {
        my ($from, $to) = @{ $input->{pulse} };
        set_input(\%schedule, $input, \@bits, $time + $from);
        set_input(\%schedule, $input, $input->{rest}, $time + $to);
        next;
      }
      set_input(\%schedule, $input, \@bits, $time + $input->{offset});
    }
    if ($clock) {
      $schedule{ $clock->{reference} }{ $time + $clock->{rise} } = 1;
      $schedule{ $clock->{reference} }{ $time + $clock->{fall} } = 0;
    }
    $time += $length;
  }
  return \%schedule;
}

# Bits eines Eingangs auf seine Bauteile verteilen: je Bauteil eine Hexziffer oder Z
sub set_input {
  my ($schedule, $input, $bits, $time) = @_;
  my @rest = @$bits;
  for my $i (0 .. $#{ $input->{references} }) {
    my @digit = splice @rest, 0, $input->{widths}[$i];
    $schedule->{ $input->{references}[$i] }{$time} = (grep { $_ eq 'Z' } @digit) ? 'Z' : sprintf '%X', number_of(@digit);
  }
  return;
}

# ---------------------------------------------------------------- Vergleich und Ausgabe
# Schritt vergleichen und ausgeben -> richtig?
sub report_step {
  my ($test, $number, $row, $width) = @_;
  my $step   = $test->{steps}[$number];
  my @values = @$row;
  my %actual = map { $_->{name} => [ splice @values, 0, scalar @{ $_->{signals} } ] } @{ $test->{outputs} };
  my @wrong;
  for my $expectation (@{ $step->{expected} }) {
    my ($name, $value) = @$expectation;
    my @is     = @{ $actual{$name} };
    my @should = bits_of($value, scalar @is, "$step->{where}, Ausgang $name");
    push @wrong, "$name soll $value" if grep { $should[$_] ne '-' && $should[$_] ne $is[$_] } 0 .. $#should;
  }
  my $inputs = length $step->{text} ? $step->{text} : 'nichts';
  my $is     = join ' ', map { "$_->{name}=" . show_bits(@{ $actual{ $_->{name} } }) } @{ $test->{outputs} };
  my $should = join ' ', map { "$_->[0]=$_->[1]" } @{ $step->{expected} };
  printf "  %3d  %-${width}s  %-34s %s\n", $number, $inputs, $is, @wrong ? 'FEHLER: ' . join(', ', @wrong) : 'ok'
    if @wrong || !$option{quiet};
  push @html, sprintf "<tr><td>%d</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td class=\"l\">%s</td></tr>\n",
    $number, (map { escape($_) } $inputs, $should, $is), @wrong ? '✗' : '✓', escape($step->{comment});
  return !@wrong;
}

sub report_result {
  my ($test, $right, $total) = @_;
  if ($test->{counter_check}) {    # Schaltung mit eingebautem Fehler: der Test MUSS ihn finden
    my $found = $right < $total;
    printf "ERGEBNIS GEGENPROBE: %s (%d von %d Schritten weichen ab)%s\n",
      $found ? 'Fehler erkannt, Test ist wirksam' : 'Fehler NICHT erkannt',
      $total - $right, $total, $found ? '' : '  <<< TEST ZU SCHWACH';
    return { right => $found ? 1 : 0, total => 1 };
  }
  printf "ERGEBNIS: %d/%d Schritte richtig%s\n", $right, $total, $right == $total ? '' : '  <<< FEHLER';
  return { right => $right, total => $total };
}

sub escape {
  my ($text) = @_;
  my %entity = ('&' => '&amp;', '<' => '&lt;', '>' => '&gt;');
  return $text =~ s/([&<>])/$entity{$1}/gr;
}

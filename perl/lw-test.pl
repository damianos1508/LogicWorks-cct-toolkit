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
#   gegenprobe                            Schaltung enthaelt absichtlich einen Fehler: der Test gilt als bestanden, wenn er ihn findet
#   Schrittzeile:  NAME=WERT ... -> NAME=SOLL ...   [# Kommentar]     ("nichts" = keine Eingabe in diesem Schritt)
# Werte: Hex wie an Tastatur/Anzeige (A1), binaer mit genau so vielen Stellen wie Bits (C=01, SP=011),
#        0x.. / 0b.. erzwingen die Schreibweise. Soll zusaetzlich: Z = hochohmig, - = egal, binaer auch je Bit (0b1-0).
use strict; use warnings; use FindBin; use lib $FindBin::Bin; use LWcct; use File::Basename; use File::Spec;

my (@files, $over, $quiet, $html, $range);
while (@ARGV) { my $o = shift;
  if    ($o eq '--circuit') { $over = shift }
  elsif ($o eq '--schritte')  { $range = shift // ''; $range =~ /^\d+-\d+$/ or die "--schritte VON-BIS, z. B. --schritte 100-199\n" }
  elsif ($o eq '--quiet')     { $quiet = 1 }
  elsif ($o eq '--html')      { $html = shift }
  elsif ($o =~ /^--/)         { die "Unbekannte Option $o\n" }
  else                        { push @files, $o } }
die "Aufruf: perl lw-test.pl <test.lwt> [...] [--circuit X.cct] [--quiet] [--html DATEI] [--schritte VON-BIS]\n" unless @files;

my ($sum_ok, $sum_n, $bad_files, @html) = (0, 0, 0);
for my $f (@files) {
  my $r = eval { run_test($f) };
  if (!$r) { print "FEHLER IN DER TESTDATEI $f: $@"; exit 2 }
  $sum_ok += $r->[0]; $sum_n += $r->[1]; $bad_files++ if $r->[0] != $r->[1];
}
if (@files > 1) { printf "\nGESAMT: %d/%d Pruefungen richtig in %d Testdateien (Gegenprobe = 1 Pruefung)%s\n", $sum_ok, $sum_n, scalar(@files), $bad_files ? ", $bad_files mit Fehlern" : '' }
if ($html) { open my $h, '>:raw', $html or die "Kann $html nicht schreiben\n"; print $h @html; close $h; print "HTML-Tabelle: $html\n" }
exit($sum_ok == $sum_n ? 0 : 1);

# ---------------------------------------------------------------- Werte
sub bits_of {                     # Text -> Liste von Bits (hoechstwertiges zuerst): 0, 1, Z, -
  my ($s, $w, $what) = @_;
  return ('-') x $w if $s =~ /^(-|x|X)$/;
  return ('Z') x $w if $s =~ /^[zZ]$/;
  my $bin;
  if    ($s =~ /^0b([01zZxX-]+)$/)                       { $bin = $1 }
  elsif ($s =~ /^[01zZ-]+$/ && length($s) == $w && $w > 1) { $bin = $s }
  if (defined $bin) {
    die "$what: $s hat " . length($bin) . " Bit, erwartet $w\n" if length($bin) > $w;
    $bin = ('0' x ($w - length $bin)) . $bin;
    return map { /[xX-]/ ? '-' : uc } split //, $bin }
  my ($hx) = $s =~ /^(?:0x)?([0-9A-Fa-f]+)$/ or die "$what: Wert '$s' nicht lesbar\n";
  my $v = hex $hx; die "$what: $s passt nicht in $w Bit\n" if $v >= 2**$w;
  return map { ($v >> ($w - 1 - $_)) & 1 } 0 .. $w - 1;
}
sub show {                        # Bits -> Anzeige: < 4 Bit binaer, sonst hex; Z, -, X sichtbar lassen
  my @b = @_;
  return 'Z' if !grep { $_ ne 'Z' } @b;
  return '-' if !grep { $_ ne '-' } @b;
  if (grep { !/^[01]$/ } @b) { return join '', @b }
  return join '', @b if @b < 4;
  my $v = 0; $v = $v * 2 + $_ for @b; my $d = int((@b + 3) / 4); sprintf "%0${d}X", $v;
}
sub esc { my $s = shift; $s =~ s/&/&amp;/g; $s =~ s/</&lt;/g; $s =~ s/>/&gt;/g; $s }

# ---------------------------------------------------------------- Test ausfuehren
sub run_test {
  my $file = shift;
  my @src;                                                    # [Datei, Zeilennr., Text] inkl. eingebundener Dateien
  my $read; $read = sub { my ($f, $depth, $inc) = @_; die "einbinden zu tief verschachtelt\n" if $depth > 5;
    open my $fh, '<:raw', $f or die "$f kann nicht gelesen werden\n"; my $n = 0;
    while (my $l = <$fh>) { $n++; $l =~ s/\r?\n$//;
      if ($l =~ /^\s*einbinden\s+(\S+)/) { $read->(File::Spec->rel2abs($1, dirname($f)), $depth + 1, 1); next }
      next if $inc && $l =~ /^\s*(schaltung|gegenprobe)\b/;   # die einbindende Datei bestimmt Schaltung und Art
      push @src, [ $f, $n, $l ] } close $fh };
  $read->($file, 0, 0);
  my %t = (schritt => 100, start => 0); my (%in, @inorder, %out, @outorder, @steps, @simopt, $clk);
  for my $sl (@src) { my ($sf, $ln, $l) = @$sl; my $dir = dirname($sf); $ln = basename($sf) . ":$ln" if $sf ne $file;
    next if $l =~ /^\s*(#|$)/;
    my $com = $l =~ s/\s+#\s(.*)$// ? $1 : ''; $l =~ s/^\s+|\s+$//g; next unless length $l;
    my @w = split ' ', $l; my $k = lc $w[0];
    if    ($k eq 'schaltung') { $t{cct} = File::Spec->rel2abs($w[1], $dir) }
    elsif ($k eq 'gegenprobe') { $t{gegen} = 1 }
    elsif ($k =~ /^(schritt|abtasten|start)$/) { $w[1] =~ /^\d+$/ or die "Zeile $ln: Zahl erwartet\n"; $t{$k} = $w[1] }
    elsif ($k eq 'eingang') { my %e = (name => $w[1], refs => [ split /,/, $w[2] // '' ], ruhe => 0, ab => 0);
      @{ $e{refs} } or die "Zeile $ln: eingang NAME REF\n";
      for (my $i = 3; $i < @w; $i++) {
        if    ($w[$i] eq 'ruhe') { $e{ruhe_s} = $w[++$i] }
        elsif ($w[$i] eq 'puls') { $e{puls} = [ $w[$i + 1], $w[$i + 2] ]; $i += 2 }
        elsif ($w[$i] eq 'ab')   { $e{ab} = $w[++$i] }
        else { die "Zeile $ln: unbekannt '$w[$i]'\n" } }
      $in{ $e{name} } = \%e; push @inorder, $e{name} }
    elsif ($k eq 'takt') { @w >= 5 or die "Zeile $ln: takt NAME REF HOCH TIEF\n"; $clk = { name => $w[1], ref => $w[2], hoch => $w[3], tief => $w[4] } }
    elsif ($k eq 'ausgang') { my @spec;
      for my $s (split /,/, $w[2] // '') {
        if ($s =~ /^(.+)\.([A-Za-z\/]*?)(\d+)\.\.([A-Za-z\/]*?)(\d+)$/) { my ($p, $n, $a, $b) = ($1, $2, $3, $5);
          push @spec, map { "$p.$n$_" } ($a <= $b ? ($a .. $b) : reverse($b .. $a)) }
        else { push @spec, $s } }
      @spec or die "Zeile $ln: ausgang NAME SPEC\n";
      $out{ $w[1] } = { name => $w[1], spec => \@spec }; push @outorder, $w[1] }
    elsif ($k eq 'simopt') { push @simopt, @w[1 .. $#w] }
    else { my ($lhs, $rhs) = split /\s*->\s*/, $l, 2; my (@a, @e);
      for my $tok (split ' ', $lhs // '') { next if $tok eq 'nichts';
        my ($n, $v) = $tok =~ /^([^=]+)=(.+)$/ or die "Zeile $ln: '$tok' ist keine Zuweisung NAME=WERT\n";
        $in{$n} or die "Zeile $ln: Eingang '$n' ist nicht mit 'eingang' festgelegt\n"; push @a, [ $n, $v ] }
      for my $tok (split ' ', $rhs // '') {
        my ($n, $v) = $tok =~ /^([^=]+)=(.+)$/ or die "Zeile $ln: '$tok' ist keine Erwartung NAME=WERT\n";
        $out{$n} or die "Zeile $ln: Ausgang '$n' ist nicht mit 'ausgang' festgelegt\n"; push @e, [ $n, $v ] }
      push @steps, { ln => $ln, text => $lhs, set => \@a, exp => \@e, com => $com } } }
  $t{cct} = File::Spec->rel2abs($over) if $over;
  $t{cct} or die "keine Zeile 'schaltung'\n"; -f $t{cct} or die "Schaltung $t{cct} nicht gefunden\n";
  @steps or die "keine Schritte\n";
  my ($S, $A0) = ($t{schritt}, $t{abtasten} // $t{schritt} - 5);
  die "abtasten ($A0) muss kleiner als schritt ($S) sein\n" unless $A0 < $S;

  # Bitbreite der Eingaenge aus den Bauteiltypen
  my $m = LWcct::load($t{cct}); my ($top) = grep { $_->{owner} eq 'top' } @{ $m->{circuits} };
  for my $e (values %in) { $e->{w} = [];
    for my $r (@{ $e->{refs} }) { my $d = LWcct::find_dev($top, $r) or die "Eingang $e->{name}: Bauteil '$r' nicht gefunden\n";
      push @{ $e->{w} }, ($d->{tname} =~ /^Hex Keyboard/ ? 4 : 1) }
    my $w = 0; $w += $_ for @{ $e->{w} }; $e->{width} = $w;
    $e->{ruhe} = [ bits_of($e->{ruhe_s} // '0', $w, "Eingang $e->{name} ruhe") ];
    if ($e->{puls}) { my ($a, $b) = @{ $e->{puls} }; die "Eingang $e->{name}: puls VON BIS mit 0 <= VON < BIS <= $S\n" unless $a =~ /^\d+$/ && $b =~ /^\d+$/ && $a < $b && $b <= $S } }
  if ($clk) { die "takt: 0 <= HOCH < TIEF <= $S\n" unless $clk->{hoch} < $clk->{tief} && $clk->{tief} <= $S; LWcct::find_dev($top, $clk->{ref}) or die "Takt: Bauteil '$clk->{ref}' nicht gefunden\n" }

  # Zeitplaene je Bauteil: Bits -> Ziffer je REF
  my %ev;                                                     # ref -> { t => wert }
  my $put = sub { my ($e, $bits, $t) = @_; my $i = 0;
    for my $k (0 .. $#{ $e->{refs} }) { my $w = $e->{w}[$k]; my @b = @{$bits}[ $i .. $i + $w - 1 ]; $i += $w;
      my $v = (grep { $_ eq 'Z' } @b) ? 'Z' : do { my $x = 0; $x = $x * 2 + $_ for @b; sprintf "%X", $x };
      $ev{ $e->{refs}[$k] }{$t} = $v } };
  $put->($in{$_}, $in{$_}{ruhe}, 0) for @inorder;
  if ($clk) { $ev{ $clk->{ref} }{0} = 0 }
  for my $k (0 .. $#steps) { my $T0 = $t{start} + $k * $S; my $st = $steps[$k];
    for my $a (@{ $st->{set} }) { my ($n, $v) = @$a; my $e = $in{$n};
      my @b = bits_of($v, $e->{width}, "Zeile $st->{ln}, Eingang $n"); die "Zeile $st->{ln}: Eingang $n braucht 0/1 oder Z\n" if grep { $_ eq '-' } @b;
      if ($e->{puls}) { $put->($e, \@b, $T0 + $e->{puls}[0]); $put->($e, $e->{ruhe}, $T0 + $e->{puls}[1]) }
      else { $put->($e, \@b, $T0 + $e->{ab}) } }
    if ($clk) { $ev{ $clk->{ref} }{ $T0 + $clk->{hoch} } = 1; $ev{ $clk->{ref} }{ $T0 + $clk->{tief} } = 0 } }

  my @watch = map { @{ $out{$_}{spec} } } @outorder;
  my ($von, $bis) = $range ? split(/-/, $range) : (0, $#steps);
  die "--schritte $range: erlaubt ist VON <= BIS <= $#steps (letzter Schritt dieser Datei)\n" if $von > $bis || $bis > $#steps;
  my $n = $bis - $von + 1;
  my $Tend = $t{start} + ($bis + 1) * $S;
  my @args = ("$FindBin::Bin/lw-sim.pl", $t{cct}, '--time', $Tend, '--sample', ($t{start} + $A0) . ",$S", '--watch', join(',', @watch), @simopt);
  for my $r (sort keys %ev) { push @args, '--set', "$r=" . join(',', map { "$ev{$r}{$_}\@$_" } sort { $a <=> $b } keys %{ $ev{$r} }) }
  open my $p, '-|', $^X, @args or die "lw-sim startet nicht\n"; my @lines = <$p>; close $p;
  die "lw-sim meldet einen Fehler (Exit " . ($? >> 8) . ")\n" if $?;
  my (@rows, @notes, $inrows);
  for (@lines) { s/\r?\n$//;
    if (/^\s+t\s/) { $inrows = 1; next }
    if ($inrows && /^\s*(\d+)\s+(.*)$/) { push @rows, [ split ' ', $2 ]; next }
    $inrows = 0; push @notes, $_ if /\S/ }
  die "lw-sim lieferte " . scalar(@rows) . " Zeilen statt " . ($bis + 1) . "\n" unless @rows > $bis;

  # vergleichen
  printf "lw-test: %s  (Schaltung %s, %d Schritte%s)\n", basename($file), basename($t{cct}), scalar @steps, $range ? ", geprueft $von bis $bis" : '';
  my $ok = 0; my $wtxt = 0; $wtxt = length($_->{text}) > $wtxt ? length($_->{text}) : $wtxt for @steps; $wtxt = 30 if $wtxt > 30;
  push @html, "<!-- lw-test " . esc(basename($file)) . " -->\n<tr><th>Nr.</th><th>Eingaben</th><th>Soll</th><th>Ist</th><th>OK</th><th>Kommentar</th></tr>\n";
  for my $k ($von .. $bis) { my $st = $steps[$k]; my @act = @{ $rows[$k] }; my %ist; my $i = 0;
    for my $n (@outorder) { my $w = @{ $out{$n}{spec} }; $ist{$n} = [ @act[ $i .. $i + $w - 1 ] ]; $i += $w }
    my @diff;
    for my $x (@{ $st->{exp} }) { my ($n, $v) = @$x; my @s = bits_of($v, scalar @{ $out{$n}{spec} }, "Zeile $st->{ln}, Ausgang $n");
      my @a = @{ $ist{$n} }; my $bad = grep { $s[$_] ne '-' && $s[$_] ne $a[$_] } 0 .. $#s;
      push @diff, "$n soll $v" if $bad }
    my $good = !@diff; $ok++ if $good;
    my $isttxt = join ' ', map { "$_=" . show(@{ $ist{$_} }) } @outorder;
    my $solltxt = join ' ', map { "$_->[0]=$_->[1]" } @{ $st->{exp} };
    printf "  %3d  %-${wtxt}s  %-34s %s\n", $k, $st->{text} eq '' ? 'nichts' : $st->{text}, $isttxt, $good ? 'ok' : 'FEHLER: ' . join(', ', @diff)
      if !$quiet || !$good;
    push @html, sprintf "<tr><td>%d</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td class=\"l\">%s</td></tr>\n", $k, esc($st->{text} || 'nichts'), esc($solltxt), esc($isttxt), $good ? '✓' : '✗', esc($st->{com}) }
  print "  Hinweis lw-sim: $_\n" for @notes;
  if ($t{gegen}) {                # Gegenprobe: Schaltung mit eingebautem Fehler, der Test MUSS ihn finden
    my $found = $ok < $n;
    printf "ERGEBNIS GEGENPROBE: %s (%d von %d Schritten weichen ab)%s\n", $found ? 'Fehler erkannt, Test ist wirksam' : 'Fehler NICHT erkannt',
      $n - $ok, $n, $found ? '' : '  <<< TEST ZU SCHWACH';
    return $found ? [ 1, 1 ] : [ 0, 1 ] }
  printf "ERGEBNIS: %d/%d Schritte richtig%s\n", $ok, $n, $ok == $n ? '' : '  <<< FEHLER';
  [ $ok, $n ];
}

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
use strict; use warnings; use FindBin; use lib $FindBin::Bin; use LWcct; use LWlib;

my ($cmd, $lib, @rest) = @ARGV;
die "Aufruf: perl lw-clf.pl list|extract|set|copy LIB.clf ... (siehe Kopf)\n" unless $cmd && ($lib || $cmd eq 'list');
my %o; my @pos; while (@rest) { my $a = shift @rest; if ($a =~ /^--(circuit|symbol|from|target)$/) { $o{$1} = shift @rest } else { push @pos, $a } }

sub slurp { my $f = shift; open my $h, '<:raw', $f or die "$f: $!\n"; local $/; my $s = <$h>; close $h; $s }
sub esc32 { my $n = shift; die "Name '$n' laenger als 32 Zeichen\n" if length $n > 32; "(\x8F " . sprintf('%X', length $n) . " \"$n" . (' ' x (32 - length $n)) . ")" }
sub nm { my $k = shift; for my $t ("\x8F", 'j') { my $x = LWcct::kid($k, $t) or next; (my $n = $x->{str}) =~ s/\s+$//; return $n } '' }

# ---------------------------------------------------------------- Bibliothek lesen / schreiben
sub lib_read {
  my $f = shift; my $s = slurp($f); my $r = LWcct::parse($s); my $F = $r->{kids}[0];
  die "$f: keine Bibliothek\n" unless $F && $F->{tag} eq 'F' && substr($s, 0, 4) eq '(F1(';
  my %at; $at{ $_->{start} } = $_ for @{ $F->{kids} };
  my ($T) = grep { $_->{tag} eq 't' } @{ $F->{kids} } or die "$f: kein Verzeichnis (t)\n";
  my @e;
  for my $u (LWcct::kids($T, 'u')) {
    my $name = LWcct::kid($u, 'g')->{str}; my $x = hex LWcct::at(LWcct::kid($u, 'x')); my $b = hex LWcct::at(LWcct::kid($u, '~'));
    my ($n8, $nb) = ($at{$x}, $at{$b}); die "$f: Verzeichnis zeigt fuer $name ins Leere\n" unless $n8 && $n8->{tag} eq '8' && (!$b || $nb && $nb->{tag} eq "\x8E");
    my $blob; if ($b) { my $blk = LWcct::kid($nb, "\x8B"); $blob = substr($s, $blk->{blob}[0], $blk->{blob}[1]) }
    my $pl = LWcct::kid($n8, '9'); my @pins = $pl ? map { LWcct::kid($_, 'h')->{str} } grep { $_->{tag} eq "\x88" && LWcct::kid($_, 'h') } @{ $pl->{kids} } : ();
    push @e, { name => $name, sym => substr($s, $n8->{start}, $n8->{end} - $n8->{start}), blob => $blob, pins => \@pins };
  }
  return \@e;
}
sub lib_write {
  my ($f, $e) = @_; my $body = ''; my $off0 = length('(F1(y00000000)'); my $idx = '';
  for my $x (@$e) {
    my $pb = 0; if (defined $x->{blob}) { $pb = $off0 + length $body; $body .= "(\x8E" . esc32($x->{name}) . "(\x8B" . sprintf('%X', length $x->{blob}) . "\"$x->{blob}))" }
    my $ps = $off0 + length $body; $body .= $x->{sym};
    $idx .= "(u" . LWcct::str_tag('g', $x->{name}) . "(x" . sprintf('%X', $ps) . ")(~" . sprintf('%08X', $pb) . "))";
  }
  my $s = sprintf('(F1(y%08X)', $off0 + length $body) . $body . "(t$idx))";
  # erst in eine Zwischendatei schreiben und gegenlesen; die Bibliothek wird erst danach ersetzt, die alte bleibt als .bak
  my $tmp = "$f.tmp"; open my $h, '>:raw', $tmp or die "$tmp: $!\n"; print $h $s; close $h or die "$tmp: $!\n";
  my $chk = eval { lib_read($tmp) }; my $err = $@ || (@$chk == @$e ? '' : "Anzahl falsch\n");
  for my $i (0 .. $#$e) { last if $err; $err = "$e->[$i]{name} weicht ab\n" unless ($chk->[$i]{blob} // '') eq ($e->[$i]{blob} // '') && $chk->[$i]{sym} eq $e->[$i]{sym} }
  if ($err) { unlink $tmp; die "Gegenlesen: $err" }
  if (-e $f) { unlink "$f.bak"; rename $f, "$f.bak" or die "$f.bak: $!\n" }
  rename $tmp, $f or die "$f: $! (neue Fassung liegt in $tmp)\n";
}

# ---------------------------------------------------------------- .cct-Typ -> Bibliotheksform
sub pins_lib {
  my ($m, $pl) = @_; my $r = "(9" . $pl->{atoms} =~ s/^\s+|\s+$//gr;
  for my $p (LWcct::kids($pl, '7')) {
    my ($x, $y) = split ' ', LWcct::at(LWcct::kid($p, 'W'));
    my $code = LWcct::at(LWcct::kid($p, "\x88")) // '0'; my $I = LWcct::kid($p, 'I'); my $dir = $I ? LWcct::at($I) : '3';
    my $len = LWcct::kid($p, "\x95"); my $h = LWcct::kid($p, 'h');
    my $extra = join '', map { LWcct::raw($m, $_) } grep { $_->{tag} !~ /^[W\x88I\x95h]$/ } @{ $p->{kids} };
    $r .= "(\x88$x $y $code $dir" . LWcct::str_tag('h', $h->{str}) . $extra . ($len && LWcct::at($len) ne '8C' ? "(\x95" . LWcct::at($len) . ")" : '') . ")";
  }
  return "$r)";
}
sub sym_lib {                                  # Typ-Eintrag einer .cct -> (8 ..) einer .clf
  my ($m, $t) = @_; my $n = $t->{node}; my $grp = (split ' ', $t->{key})[0];
  my ($l, $c, $box, $attrs, $pins) = ('', '', '', '', '');
  for my $k (@{ $n->{kids} }) {
    my $g = $k->{tag};
    if    ($g eq 'l')    { $l = LWcct::raw($m, $k) }
    elsif ($g eq 'c')    { $c = LWcct::raw($m, $k) }
    elsif ($g eq "\x9B") { my @b = split ' ', LWcct::at($k); $box = "(\x9B$b[1] $b[0] $b[3] $b[2])" }
    elsif ($g eq "\x83") { my $an = LWcct::kid($k, "\x85"); my $key = $an && LWcct::kid($an, 'g') ? LWcct::kid($an, 'g')->{str} : '';
                           $attrs .= LWcct::raw($m, $k) unless $key =~ /^Lib(OS|Date|Path|Name|Type)$/ }
    elsif ($g eq '9')    { $pins = pins_lib($m, $k) }
  }
  my $w = $grp eq '48' ? '' : "(w$grp)";       # Unterschaltungen (Gruppe 48) stehen ohne Gruppe in der Bibliothek
  return "(8" . esc32($t->{name}) . "$l(m0)$w$c$box$attrs$pins)";
}

# ---------------------------------------------------------------- Block einer Unterschaltung
sub portlist {                                 # Ports der Schaltung (oberste Ebene von $c), nach y, dann x
  my ($m, $c) = @_; my @p;
  for my $d (values %{ $c->{dev} }) {
    my $t = LWcct::type_of($m, $d) or next; next unless $t->{name} =~ /^Port (In|Out|Bidir)$/;
    my $code = $1 eq 'In' ? 0 : $1 eq 'Out' ? 1 : 2;
    my ($x, $y) = @{ $d->{pos} // [0, 0] };
    push @p, [$y, $x, $code, $d->{name} // die "Port ohne Namen (#$d->{id})\n"];
  }
  @p = sort { $a->[0] <=> $b->[0] || $a->[1] <=> $b->[1] } @p;
  return "(9" . sprintf('%X', scalar @p) . join('', map { "(7(\x88$_->[2])" . LWcct::str_tag('h', $_->[3]) . ")" } @p) . ")";
}
sub needed_types {                             # Typschluessel, die eine Schaltung (rekursiv) braucht
  my ($m, $c, $seen) = @_;
  for my $d (values %{ $c->{dev} }) {
    my $k = $d->{type} // next; next if $seen->{$k}++;
    my ($sub) = grep { $_->{owner} eq "type:$k" } @{ $m->{circuits} };
    needed_types($m, $sub, $seen) if $sub;
  }
  return $seen;
}
sub blob_sub {
  my ($m, $c, $E) = @_;                        # $c Schaltung (Modell), $E ihr E-Knoten
  my $need = needed_types($m, $c, {});
  my $F = $m->{root}{kids}[0]; my $types = '';
  LWcct::walk($m->{root}, sub { my $n = shift; return unless $n->{tag} eq '8'; my $u = LWcct::kid($n, 'U') or return;
    $types .= LWcct::raw($m, $n) if $need->{ LWcct::normkey(LWcct::at($u)) } && $n->{parent} == $F });
  my $hdr = substr($m->{raw}, 0, 13) =~ /^(\(F\w+ \w+)/ ? $1 : '(F41000103 D';
  return $hdr . portlist($m, $c) . "(\x85(G10)(\x8464)" . LWcct::str_tag('g', 'Timing.Save') . ")" . $types . LWcct::raw($m, $E) . ")";
}
sub dev_pos { my ($m, $c) = @_; for my $d (values %{ $c->{dev} }) { my $w = LWcct::kid($d->{node}, 'W') or next; $d->{pos} = [map { LWcct::hx($_) } split ' ', LWcct::at($w)] } }

# ---------------------------------------------------------------- Befehle
if ($cmd eq 'list') {
  my @libs = $lib ? ($lib) : LWlib::libfiles(); die "keine Bibliothek gefunden (" . join(', ', @LWlib::LIBDIRS) . ")\n" unless @libs;
  for my $f (@libs) {
    print "== $f\n" unless $lib;
    for my $x (@{ lib_read($f) }) {
      my $art = !defined $x->{blob} ? 'Grundbaustein' : substr($x->{blob}, 0, 2) eq '(F' ? 'Unterschaltung' : 'PROM/RAM-Daten';
      printf "%-32s %-15s %8s  %s\n", $x->{name}, $art, defined $x->{blob} ? length($x->{blob}) . ' B' : '', join ' ', @{ $x->{pins} };
    }
  }
  exit 0;
}
if ($cmd eq 'extract') {
  my ($name, $out) = @pos; my ($x) = grep { $_->{name} eq $name } @{ lib_read($lib) } or die "$name nicht in $lib\n";
  die "$name ist ein Grundbaustein von LogicWorks, er hat keinen Block zum Auspacken\n" unless defined $x->{blob};
  open my $h, '>:raw', $out or die "$out: $!\n"; print $h $x->{blob}; close $h; print "$name -> $out (" . length($x->{blob}) . " Byte)\n"; exit 0;
}
if ($cmd eq 'copy') {                         # unveraendert neu schreiben (Pruefung des Schreibens, raeumt alte Fassungen weg)
  my $e = lib_read($lib); lib_write(($o{target} // die "--target fehlt\n"), $e); print "geschrieben: $o{target} (" . (-s $o{target}) . " Byte)\n"; exit 0;
}
die "unbekannter Befehl $cmd\n" unless $cmd eq 'set';
my $e = -e $lib ? lib_read($lib) : [];
my $ziel = $o{target} // $lib;
my $PROG = $ENV{LW_PROGRAMM} // q{LogicWorks.exe};   # LW_PROGRAMM nur fuer den Test
die "LogicWorks laeuft - bitte erst schliessen (es haelt Bibliotheken offen)\n" if !$ENV{LW_CLF_TROTZDEM} && `tasklist` =~ /^\Q$PROG\E\s/mi;   # ohne Schalter: Git Bash macht aus /FI einen Pfad, und 2>NUL wird dort zur Datei NUL
for my $name (split /,/, $pos[0] // die "NAME fehlt\n") {
  my ($old) = grep { $_->{name} eq $name } @$e; my %neu = (name => $name);
  if ($o{circuit}) {
    my $m = LWcct::load($o{circuit}); my ($c) = grep { $_->{owner} eq 'top' } @{ $m->{circuits} }; dev_pos($m, $c);
    my ($E) = grep { $_->{tag} eq 'E' } @{ $m->{root}{kids}[0]{kids} };
    $neu{blob} = blob_sub($m, $c, $E);
    if ($old) { $neu{sym} = $old->{sym} }
    else { my $h = LWcct::load($o{symbol} // die "$name ist neu: --symbol H.cct mit dem Typ $name angeben\n");
           my ($t) = grep { $_->{name} eq $name } values %{ $h->{types} } or die "Typ $name nicht in $o{symbol}\n"; $neu{sym} = sym_lib($h, $t) }
  } elsif ($o{from}) {
    my $m = LWcct::load($o{from}); my @t = grep { $_->{name} eq $name } values %{ $m->{types} } or die "Typ $name nicht in $o{from}\n";
    my $t = $t[0]; my $n = $t->{node};
    if (my $E = LWcct::kid($n, 'E')) {
      my ($c) = grep { $_->{owner} eq "type:$t->{key}" } @{ $m->{circuits} }; dev_pos($m, $c); $neu{blob} = blob_sub($m, $c, $E);
    } elsif (my $d = LWcct::kid($n, 'e')) {
      my $r = LWcct::kid($d, 'r') or die "$name: (e) ohne Daten\n"; $neu{blob} = substr($m->{raw}, $r->{blob}[0], $r->{blob}[1]);
    } else { die "$name: weder Unterschaltung noch PROM-Daten - einfache Bauteile gehoeren in die LogicWorks-Bibliotheken\n" }
    $neu{sym} = sym_lib($m, $t);
  } else { die "--circuit oder --from angeben\n" }
  if ($old) { %$old = %neu; print "ersetzt: $name\n" } else { push @$e, \%neu; print "neu:     $name\n" }
}
lib_write($ziel, $e);
print "geschrieben: $ziel (" . scalar(@$e) . " Eintraege, " . (-s $ziel) . " Byte)\n";

package LWlib;
# Bauteiltypen aus LogicWorks-Bibliotheken (.clf) in eine Schaltung (.cct) uebernehmen.
#
# Ein .clf speichert einen Typ kompakter als die .cct:
#   .clf  (8(\x8F<len> "Name<auf 32 Zeichen aufgefuellt>)(l..)(m..)?(w Gruppe)(c(r PICT))(\x9B a b c d) Attribute (9 n e a Pins))
#         Pin: (\x88 x y code richtung (h "Name)(G..)?(\x95 laenge)?)
#   .cct  (8(l..)(m..)?(j "Name)(U Gruppe Nr)(c(r PICT))(\x9B b a d c) LibOS LibDate LibPath LibName LibType Attribute (9 n e a Pins))
#         Pin: (7(W x y)(\x88 code)(I richtung)?(\x95 laenge)(G..)?(h "Name))   - richtung 3 (rechts) entfaellt, laenge Standard 8C
# Die Typnummer U "Gruppe Nr" ist nur innerhalb der Datei eindeutig; Nr wird fortlaufend vergeben.
use strict; use warnings; use LWcct;

# weitere Ordner mit .clf: LW_LIBDIRS (mit ; getrennt), sonst der aktuelle Ordner
our @LIBDIRS = (q(C:/Program Files (x86)/LogicWorks 4.0/LIBS), split /;/, $ENV{LW_LIBDIRS} // q(.));
our $LIBPATH = 'c:\program files (x86)\logicworks 4.0\program\../Libs\\';
our @PREFER;                                     # Bibliotheksdateien, die zuerst durchsucht werden
my %cache;

my %RANG = ('simulation gates.clf' => 1, 'simulation logic.clf' => 2, 'simulation io.clf' => 3, 'connect.clf' => 4, 'demolib.clf' => 5);   # wie im Kurs benutzt
sub libfiles {
  my @f = @PREFER;
  for my $d (@LIBDIRS) { opendir my $h, $d or next; push @f, map { "$d/$_" } sort { ($RANG{ lc $a } // 9) <=> ($RANG{ lc $b } // 9) || lc $a cmp lc $b } grep { /\.clf$/i } readdir $h }
  @f }

sub load_lib {
  my $f = shift; return $cache{$f} if $cache{$f};
  open my $h, '<:raw', $f or die "Bibliothek $f: $!\n"; local $/; my $s = <$h>; close $h;
  my $r = LWcct::parse($s); my %t;
  for my $n (map { @{ $_->{kids} } } @{ $r->{kids} }) {
    next unless $n->{tag} eq '8'; my $nm = LWcct::kid($n, "\x8F") or next;
    (my $name = $nm->{str}) =~ s/\s+$//; $t{$name} //= $n;
  }
  return $cache{$f} = { file => $f, raw => $s, types => \%t, mtime => (stat $f)[9] };
}

sub find_type {                                # -> (lib, node) ; erste Bibliothek mit diesem Typnamen
  my ($name, $want) = @_;
  for my $f ($want ? ($want) : libfiles()) { my $l = eval { load_lib($f) } or next; return ($l, $l->{types}{$name}) if $l->{types}{$name} }
  return;
}

sub list_types { my %r; for my $f (libfiles()) { my $l = eval { load_lib($f) } or next; push @{ $r{$_} }, $f for keys %{ $l->{types} } } \%r }

sub sub_raw { my ($l, $n) = @_; substr($l->{raw}, $n->{start}, $n->{end} - $n->{start}) }
sub sattr { my ($k, $v, $g) = @_; "(\x83(\x85" . LWcct::str_tag('g', $k) . ")(G" . ($g // '8000') . ")" . LWcct::str_tag('g', $v) . ")" }

# Typ in .cct-Form umwandeln. $idx = Nummer innerhalb der Gruppe. $grp nur fuer Bausteine (Symbol ohne Gruppe (w)).
sub convert {
  my ($l, $n, $idx, $grp) = @_;
  my $nm = LWcct::kid($n, "\x8F"); (my $name = $nm->{str}) =~ s/\s+$//;
  my $w = LWcct::kid($n, 'w'); die "Typ $name: keine Gruppe (w) - kein einfaches Bauteil\n" unless $w || defined $grp;
  $grp = LWcct::at($w) if $w;
  my ($pl) = grep { $_->{tag} eq '9' } @{ $n->{kids} } or die "Typ $name: keine Pinliste\n";
  die "Typ $name ist eine Unterschaltung - Import wird nicht unterstuetzt\n" if grep { $_->{tag} eq 'E' } @{ $n->{kids} };
  my ($head, $attrs, $tail) = ('', '', '');
  my %libg;                                    # G-Code vorhandener Lib*-Attribute bleibt erhalten, nur der Wert wird ersetzt
  for my $k (@{ $n->{kids} }) {
    my $t = $k->{tag};
    if    ($t eq "\x8F") { }
    elsif ($t eq 'w')    { }
    elsif ($t eq 'l' || $t eq 'm' || $t eq 'G') { $head .= sub_raw($l, $k) }
    elsif ($t eq 'c')    { $head .= LWcct::str_tag('j', $name) . "(U$grp " . sprintf("%X", $idx) . ")" . sub_raw($l, $k) }
    elsif ($t eq "\x9B") { my @b = split ' ', LWcct::at($k); $head .= "(\x9B$b[1] $b[0] $b[3] $b[2])" }
    elsif ($t eq "\x83") {
      my $an = LWcct::kid($k, "\x85"); my $key = $an && LWcct::kid($an, 'g') ? LWcct::kid($an, 'g')->{str} : '';
      if ($key =~ /^Lib(OS|Date|Path|Name|Type)$/) { my $G = LWcct::kid($k, 'G'); $libg{$key} = LWcct::at($G) if $G; next }   # unten neu gesetzt
      $attrs .= sub_raw($l, $k);
    }
    elsif ($t eq '9')    { $tail .= pins($l, $k) }
    else                 { $tail .= sub_raw($l, $k) }
  }
  (my $lname = $l->{file}) =~ s{.*/}{};
  my $date = $l->{mtime} + ((localtime $l->{mtime})[8] ? 0 : 3600);   # so traegt LogicWorks das Bibliotheksdatum ein
  my $lib = join '', map { sattr($_->[0], $_->[1], $libg{ $_->[0] }) } ['LibOS', 'Windows'], ['LibDate', $date], ['LibPath', $LIBPATH], ['LibName', $lname], ['LibType', $name];
  return ("(8$head$lib$attrs$tail)", "$grp " . sprintf("%X", $idx), $name);
}

sub pins {
  my ($l, $pl) = @_; my $r = "(9" . LWcct::at($pl);
  for my $p (@{ $pl->{kids} }) {
    die "unerwarteter Pin-Eintrag\n" unless $p->{tag} eq "\x88";
    my ($x, $y, $code, $dir) = split ' ', LWcct::at($p);
    my $h = LWcct::kid($p, 'h'); my $len = LWcct::kid($p, "\x95");
    my $extra = join '', map { sub_raw($l, $_) } grep { $_->{tag} ne 'h' && $_->{tag} ne "\x95" } @{ $p->{kids} };
    $r .= "(7(W$x $y)(\x88$code)" . (defined $dir && $dir ne '3' ? "(I$dir)" : '') . "(\x95" . ($len ? LWcct::at($len) : '8C') . ")$extra" . LWcct::str_tag('h', $h->{str}) . ")";
  }
  return "$r)";
}

# Breakout-Typ fuer n Signale erzeugen (LogicWorks erzeugt diese selbst, sie stehen in keiner Bibliothek).
# @sig von oben nach unten. Symbol: n schraege Striche; Bus-Pin oben (0,46) mit Stummel nach unten ueber die ganze Hoehe.
sub breakout_type {
  my ($sig, $idx) = @_; my $n = @$sig; my $H = $n * 10;
  my $pict = pack('n*', 0, 0, 0, $H, 10) . "\x11\x01\x01\x00\x0A\x00\x00\x00\x00" . pack('n*', $H, 10) .
             "\x0F\x00\x00\x00\x1E\xA1\x0F\x9C\x00\x08LOGK\xAA\x00\x00\x01";
  $pict .= "\x20" . pack('n*', $_ * 10, 0, ($_ - 1) * 10, 10) for reverse 1 .. $n;
  $pict .= "\xFF";
  my $L = ($n - 1) * 0x8C + 0x46;
  my $pins = "(7(W0 46)(\x887)(I1)(\x95" . sprintf("%X", $L) . ")" . LWcct::str_tag('h', 'Bus') . ")";
  for my $i (reverse 0 .. $n - 1) { $pins .= "(7(W8C " . sprintf("%X", $i * 0x8C) . ")(\x880)(\x95D2)" . LWcct::str_tag('h', $sig->[$i]) . ")" }
  my $l = sprintf("%X", (time & 0xFFFFFFF) + $idx);
  return "(8(G2)(l$l)" . LWcct::str_tag('j', 'Breakout') . "(U29 " . sprintf("%X", $idx) . ")(c(r" . sprintf("%X", length $pict) . " $pict))" .
         "(\x9B0 0 8C " . sprintf("%X", $n * 0x8C) . ")(9" . sprintf("%X", $n + 1) . " " . sprintf("%X", $n + 1) . " 0$pins))";
}

# Einfuegestelle fuer neue (abhaengigkeitsfreie) Typen: VOR dem ersten vorhandenen Typ. LogicWorks liest die Typen
# der Reihe nach; eine Unterschaltung (Typ mit eigener Schaltung), die einen neuen Typ benutzt, muss ihn schon kennen.
# Am Ende der Typliste (vor E) eingefuegt, meldet LogicWorks sonst "Serious error ... code 3028".
sub is_block { my $n = shift; !LWcct::kid($n, 'w') }   # Bibliothekseintrag ohne Gruppe = Baustein mit Innenschaltung

sub type_pos { my $m = shift; my $F = $m->{root}{kids}[0]; my ($first) = grep { $_->{tag} eq '8' } @{ $F->{kids} };
  return $first->{start} if $first; my ($E) = grep { $_->{tag} eq 'E' } @{ $F->{kids} } or die "kein Schaltungs-Eintrag (E)\n"; $E->{start} }
# Belegte Typnummern (Gruppe -> {Nr}) aller Typ-Eintraege der Datei, auch der namenlosen (z. B. AND/NAND im
# 74181 aus 7400DEVS). $m->{types} kennt nur Typen mit Namen; ohne diese Pruefung bekommen neue Typen dieselbe
# Nummer, LogicWorks verwechselt die Gatter und stuerzt beim Zeichnen ab (gesehen 2026-11-03).
sub used_keys {
  my $m = shift; my %used;
  LWcct::walk($m->{root}, sub { my $n = shift; return unless $n->{tag} eq '8'; my $u = LWcct::kid($n, 'U') or return;
    my ($g, $i) = split ' ', LWcct::normkey(LWcct::at($u)); $used{$g}{ hex $i } = 1 });
  return %used;
}
sub insert_raw { my ($m, $txt) = @_; my $raw = $m->{raw}; substr($raw, type_pos($m), 0) = $txt; $raw }

# Typen in den Rohtext einer .cct einfuegen (vor dem Schaltungs-Eintrag E). Liefert neuen Rohtext und Liste der Schluessel.
sub import_types {
  my ($m, $names, $libfile) = @_;
  my $F = $m->{root}{kids}[0]; my ($E) = grep { $_->{tag} eq 'E' } @{ $F->{kids} } or die "kein Schaltungs-Eintrag (E)\n";
  my %used = used_keys($m);
  my ($ins, @done) = ('');
  for my $name (@$names) {
    my ($l, $n) = find_type($name, $libfile) or die "Typ '$name' in keiner Bibliothek gefunden (" . join(', ', @LIBDIRS) . ")\n";
    my $grp = LWcct::at(LWcct::kid($n, 'w')); my $i = 1; $i++ while $used{$grp}{$i}; $used{$grp}{$i} = 1;
    my ($txt, $key) = convert($l, $n, $i); $ins .= $txt; push @done, [$name, $key, $l->{file}];
  }
  my $raw = $m->{raw}; substr($raw, type_pos($m), 0) = $ins;
  return ($raw, \@done);
}

# Instanzkopie fuer einen Baustein (Typ mit eigener Schaltung). LogicWorks simuliert eine Unterschaltung nur, wenn das
# Bauteil diese Kopie traegt (geprueft 2026-11-05: ohne sie blieben alle Ausgaenge des Bausteins Z). Aufbau wie in von
# LogicWorks gespeicherten Dateien: (E(G20000)(1 Ansicht der Typschaltung) je inneres Bauteil (<Nr [Datum] je
# Ausgangspin (>(Y Nr Pin)(T2)) [verschachtelte Kopie]) ). Ground/+5V-Pins: T0. Breakouts: Eintrag fuer Bus-Pin 1.
sub inst_copy {
  my ($m, $key) = @_;
  my ($c) = grep { $_->{owner} eq "type:$key" } @{ $m->{circuits} } or return '';
  my $E = $c->{node}; my $v = LWcct::kid($E, '1'); my $view = $v ? LWcct::raw($m, $v) : ''; $view =~ s/\(\{[0-9A-F]+\)//g; $view =~ s/\(I[0-9A-F]+\)//g;   # wie LogicWorks: ohne ({..) und (I..)
  my $s = "(E(G20000)$view";
  for my $id (sort { hex $a <=> hex $b } keys %{ $c->{dev} }) {
    my $d = $c->{dev}{$id}; my $t = LWcct::type_of($m, $d) or next;
    my $stamp = ''; for my $a (LWcct::kids($d->{node}, "\x83")) { my $aid = LWcct::kid($a, "\x84"); $stamp = LWcct::raw($m, $a) if $aid && LWcct::at($aid) eq '4F' }
    my $pins = '';
    for my $i (1 .. @{ $t->{pins} }) { my $io = $t->{pins}[ $i - 1 ]{io};
      $pins .= "(>(Y$id " . sprintf('%X', $i) . ")(T" . ($io =~ /^[89]$/ ? 0 : 2) . "))" if $io =~ /^[1237-9]$/ }
    my $sub = LWcct::kid($t->{node}, 'E') ? inst_copy($m, $t->{key}) : '';
    $s .= "(<$id$stamp$pins$sub)";
  }
  return "$s)";
}

1;

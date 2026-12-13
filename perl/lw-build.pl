#!/usr/bin/perl
# lw-build: Schaltung per Bauplan (Textdatei) aendern - Bauteile entfernen/einfuegen, Pins verbinden.
#
#   perl lw-build.pl <ein.cct> <bauplan.txt> <aus.cct>
#
# Bauplan, ein Befehl pro Zeile (# = Kommentar). REF = Bauteilname, #id oder Bereich #E..#1D. PIN = Pinname oder -nummer.
#   delete REF...                     Bauteile entfernen (ihre Pins werden aus den Netzen geloest)
#   disconnect REF.PIN...             Pins aus ihren Netzen loesen
#   place NAME TYP [@x,y]             neues Bauteil, Name NAME. Fehlt der Typ in der Datei, wird er aus den
#                                     Bibliotheken geholt (LogicWorks-LIBS, dann LW_LIBDIRS, sonst *.clf im aktuellen Ordner)
#   library DATEI.clf                 Typen bevorzugt aus dieser Bibliothek holen (vor den place-Befehlen angeben)
#   connect NETZ REF.PIN...           Pins ins Netz NETZ legen. Gibt es NETZ noch nicht, wird das Netz des ersten
#                                     schon angeschlossenen Pins uebernommen und umbenannt, sonst neu angelegt.
#   gate NAME TYP PIN=NETZ... [@x,y]  place + connect in einem Schritt, z. B.  gate G1 NAND-2 INA=Push INB=Push OUT=nPush
#   nand2 NAME A B Y [@x,y]           Kurzform fuer NAND-2 mit INA=A INB=B OUT=Y
#   rename ALT NEU                    Netz umbenennen
#   grid x,y,dx,dy,zeilen             Raster fuer Bauteile ohne @x,y (Standard: rechts neben der Schaltung)
#   bus NAME X                        senkrechte Busleitung bei x = X anlegen
#   breakout BUS s0,s1,... @Y [links] Breakout an den Bus setzen (Signale von oben nach unten, nach rechts oder links);
#                                     jedes Signal wird mit dem gleichnamigen Netz verbunden
# Koordinaten dezimal oder 0x.. hexadezimal (LogicWorks-Einheiten, Raster 70).
# Neue Verbindungen werden als kurze Anschlussstummel mit Netznamen gezeichnet ("Verbindung per Name"),
# so wie man es in LogicWorks auch mit Netz-Labels macht. Danach prueft lw-build die Ausgabedatei (wie lw-check).
use strict; use warnings; use FindBin; use lib $FindBin::Bin; use LWcct; use LWlib; use LWroute; use File::Temp ();

my ($in, $plan, $out) = @ARGV;
die "Aufruf: perl lw-build.pl <ein.cct> <bauplan.txt> <aus.cct>\n" unless $out;
LWcct::nicht_ueberschreiben($out, $in, $plan);
my $m = LWcct::load($in);
our (@BRK, %BKEY, %BUS, %pinlabel, @WIRE, $LAYOUT, %FIRST, @ANB);   # Breakout-Signallisten, Signalliste -> Typschluessel, Busse, Pin -> Signalname

# Hex Keyboard ohne STB-Anschluss: die Fassung wo/STB, denn ein offener STB-Ausgang laesst LogicWorks beim Laden abstuerzen
sub kbd { my ($tn, @pins) = @_; return ($tn eq q{Hex Keyboard} && !grep { uc($_) eq q{STB} } @pins) ? q{Hex Keyboard wo/STB} : $tn }

# ---------------------------------------------------------------- fehlende Typen aus Bibliotheken holen
{ open my $pf, '<', $plan or die "Bauplan $plan: $!\n"; my (%need, @order, $lib);
  my %have = map { $_->{name} => 1 } values %{ $m->{types} };
  while (my $l = <$pf>) { $l =~ s/\s+#\s.*$//; $l =~ s/^\s*#\s.*$//; my @w = grep { !/^@/ } split ' ', $l; next unless @w; my $cmd = lc shift @w; my $tn;
    if ($cmd eq 'library') { my $f = join ' ', @w; $f = "$FindBin::Bin/$f" unless -e $f; ($lib) = grep { -e } ($f, map { "$_/" . join(' ', @w) } @LWlib::LIBDIRS); die "Bibliothek @w nicht gefunden\n" unless $lib; push @LWlib::PREFER, $lib }
    elsif ($cmd eq 'place') { $tn = join ' ', @w[1 .. $#w] }
    elsif ($cmd eq 'gate')  { my @t; shift @w; while (@w && $w[0] !~ /=/) { push @t, shift @w } $tn = join ' ', @t; $tn = kbd($tn, map { (split /=/)[0] } @w) }
    elsif ($cmd eq 'nand2') { $tn = 'NAND-2' }
    elsif ($cmd eq 'breakout') { die "breakout BUS SIG,SIG,... \@y [links]\n" unless @w >= 2; push @BRK, [ split /,/, $w[1] ] }
    $tn =~ s/\s*\{[0-9A-F]+ [0-9A-F]+\}$// if defined $tn;   # "Typ {Schluessel}": Typ ist in der Datei
    push @order, $tn if defined $tn && !$have{$tn} && !$need{$tn}++ }
  # Bausteine (Eintraege mit Innenschaltung) aus Bibliotheken: Innenschaltung auspacken, mit lw-baustein und dem
  # Symbol der Bibliothek einfuegen. Danach sind sie Typen der Datei wie jedes andere Bauteil.
  for my $tn (grep { my ($l, $n) = LWlib::find_type($_); $n && LWlib::is_block($n) } @order) {
    my ($l) = LWlib::find_type($tn); my $dir = File::Temp::tempdir(CLEANUP => 1);
    open my $h, '>:raw', "$dir/vorher.cct" or die "$dir: $!\n"; print $h $m->{raw}; close $h;
    for my $c (["$FindBin::Bin/lw-clf.pl", 'extract', $l->{file}, $tn, "$dir/innen.cct"],
               ["$FindBin::Bin/lw-baustein.pl", "$dir/vorher.cct", "$dir/innen.cct", $tn, "$dir/nachher.cct", '--symbol', $l->{file}]) {
      # ohne Shell: Typ- und Dateinamen kommen aus Bauplan und Bibliothek, ein " oder & darin darf nichts ausfuehren
      open my $p, '-|', $^X, @$c or die "Baustein $tn: $!\n"; my $o = do { local $/; <$p> } // ''; close $p;
      die "Baustein $tn aus $l->{file} fehlgeschlagen $o\n" if $? }
    open $h, '<:raw', "$dir/nachher.cct" or die "$dir: $!\n"; local $/; $m = LWcct::load_raw(scalar <$h>, $in); close $h;
    printf "  Baustein aus Bibliothek uebernommen: %s aus %s\n", $tn, $l->{file};
    @order = grep { $_ ne $tn } @order }
  if (@order) {
    my ($r, $done) = LWlib::import_types($m, \@order);
    printf "  Typ aus Bibliothek uebernommen: %-22s [%s] aus %s\n", @$_ for @$done;
    $m = LWcct::load_raw($r, $in) }
  # Breakout-Typen: vorhandenen mit gleichen Signalnamen wiederverwenden, sonst neu erzeugen
  if (@BRK) {
    my (%exist, $txt); $txt = ''; my %used = LWlib::used_keys($m);
    for my $t (values %{ $m->{types} }) {
      next unless $t->{name} eq 'Breakout'; my @p = @{ $t->{pins} }; shift @p; $exist{ join ',', map { $_->{name} } sort { $a->{y} <=> $b->{y} } @p } = $t->{key} }
    for my $s (@BRK) { my $k = join ',', @$s; next if $BKEY{$k};
      if ($exist{$k}) { $BKEY{$k} = $exist{$k}; next }
      my $i = 1; $i++ while $used{29}{$i}; $used{29}{$i} = 1; $txt .= LWlib::breakout_type($s, $i); $BKEY{$k} = "29 " . sprintf("%X", $i);
      print "  Breakout-Typ erzeugt: [$BKEY{$k}] $k\n" }
    $m = LWcct::load_raw(LWlib::insert_raw($m, $txt), $in) if $txt } }
my $c = $m->{top} or die "keine oberste Schaltung\n";
my $raw = $m->{raw};
die "Objekt-Zaehler (}..) nicht gefunden\n" unless $m->{uidnode};
my $uid = hex LWcct::at($m->{uidnode});
# Zaehler 0 (z. B. Bausteine aus Bibliotheken wie 74_245): hinter der hoechsten benutzten Objekt-ID weiterzaehlen
unless ($uid) { $uid = 1; while ($raw =~ /\(z([0-9A-F]+)\)/g) { $uid = hex($1) + 1 if hex($1) >= $uid } }
my ($H, $X) = (\&LWcct::hxs, \&LWcct::hx);

# ---------------------------------------------------------------- Arbeitsmodell
my %dev  = map { $_ => { %{ $c->{dev}{$_} }, raw => LWcct::raw($m, $c->{dev}{$_}{node}) } } @{ $c->{devorder} };
my @order = @{ $c->{devorder} };
my (@nets, %p2n, %attach);           # p2n: "id.n" -> net ; attach: "id.n" -> roher (>..)-Eintrag
for my $n (@{ $c->{nets} }) {
  my $an = $n->{atnode}; my $net = { name => $n->{name}, groups => [] };
  $net->{head} = substr($raw, $n->{node}{start}, $an->{start} - $n->{node}{start});
  $net->{tail} = substr($raw, $an->{end}, $n->{node}{end} - $an->{end});
  $net->{athead} = "(\@" . LWcct::at($an) . join('', map { LWcct::raw($m, $_) } grep { $_->{tag} ne '?' } @{ $an->{kids} });
  for my $g (@{ $n->{groups} }) {
    my @k = map { "$_->{dev}.$_->{pin}" } @{ $g->{pins} };
    $attach{"$_->{dev}.$_->{pin}"} = LWcct::raw($m, $_->{node}) for @{ $g->{pins} };
    push @{ $net->{groups} }, { raw => LWcct::raw($m, $g->{node}), pins => \@k, name => $g->{name} };
  }
  for my $g (@{ $net->{groups} }) { $p2n{$_} = $net for @{ $g->{pins} } }
  push @nets, $net;
}
my $epos = $c->{node}{end} - 1;   # leere oberste Ebene: Bauteile und Netze vor das Ende des E-Eintrags
my %firstdev = @order ? (start => $c->{dev}{ $order[0] }{node}{start}, end => $c->{dev}{ $order[-1] }{node}{end}) : (start => $epos, end => $epos);
my %firstnet = @{ $c->{nets} } ? (start => $c->{nets}[0]{node}{start}, end => $c->{nets}[-1]{node}{end}) : (start => $firstdev{end}, end => $firstdev{end});
my @gp = (undef); my $placed = 0;
{ my ($mx, $my) = (-1e9, 1e9); for (values %dev) { $mx = $_->{x} if $_->{x} > $mx; $my = $_->{y} if $_->{y} < $my } @gp = ($mx + 2100, $my, 1890, 630, 13) }

# ---------------------------------------------------------------- Hilfen
sub num { my $v = shift; $v =~ /^(-?)0x([0-9a-f]+)$/i ? ($1 ? -1 : 1) * hex($2) : $v + 0 }
sub ftype { my $n = shift;
  if ($n =~ /^(.*?)\s*\{([0-9A-F]+ [0-9A-F]+)\}$/) {   # "Typname {Gruppe Nr}": genau dieser Typ der Datei
    my ($nm, $k) = ($1, $2); my ($t) = grep { $_->{name} eq $nm && LWcct::normkey($_->{key}) eq $k } values %{ $m->{types} }; die "Typ '$nm' mit Schluessel $k nicht in der Datei\n" unless $t; return $t }
  my @t = grep { $_->{name} eq $n } values %{ $m->{types} }; die "Typ '$n' kommt in der Datei nicht vor (einmal in LogicWorks platzieren und speichern)\n" unless @t;
  # gleichnamige Typen (z. B. Port In mit Pin PIN1 und mit Pin PORT aus 74xx-Bausteinen): den nehmen, den die oberste
  # Ebene schon am haeufigsten benutzt, sonst den mit dem kleinsten Schluessel - immer gleich, nicht zufaellig
  my %use; $use{ LWcct::normkey($_->{type}) }++ for values %dev;
  (sort { ($use{ LWcct::normkey($b->{key}) } // 0) <=> ($use{ LWcct::normkey($a->{key}) } // 0) || $a->{key} cmp $b->{key} } @t)[0] }
sub dref {
  my $r = shift; my @ids;
  return sort { hex $a <=> hex $b } keys %dev if lc $r eq 'alle';
  if ($r =~ /^#([0-9A-Fa-f]+)\.\.#?([0-9A-Fa-f]+)$/) { for my $i (hex $1 .. hex $2) { push @ids, sprintf("%X", $i) if $dev{ sprintf("%X", $i) } } return @ids }
  if ($r =~ /^#([0-9A-Fa-f]+)$/) { my $i = uc $1; die "Bauteil #$i gibt es nicht\n" unless $dev{$i}; return ($i) }
  my @h = grep { ($dev{$_}{name} // '') eq $r } keys %dev; die "Bauteil '$r' nicht gefunden\n" unless @h; die "Bauteil '$r' mehrdeutig, #id verwenden\n" if @h > 1; @h }
sub pins { join ' ', map { $_->{name} } @{ LWcct::type_of($m, $dev{ $_[0] })->{pins} } }
sub pref {
  my $s = shift; my ($r, $p) = $s =~ /^(.+)\.([^.]+)$/ or die "erwarte REF.PIN statt '$s'\n";
  my ($id) = dref($r); my $no = LWcct::pin_no($m, $dev{$id}, $p) or die "Pin '$p' an $r unbekannt, Pins: " . pins($id) . "\n";
  my $t = LWcct::type_of($m, $dev{$id}); die "Pin $no an $r gibt es nicht\n" if $no > @{ $t->{pins} }; "$id.$no" }
sub nameattr { LWcct::name_attr(@_) }
sub stub_of {                         # (>..)-Eintrag fuer einen Pin: alter Eintrag oder aus Typdaten berechnet
  my $k = shift; return $attach{$k} if $attach{$k};
  my ($id, $no) = split /\./, $k; my $d = $dev{$id}; my $t = LWcct::type_of($m, $d); my $p = $t->{pins}[$no - 1];
  my ($px, $py, $dir) = ($p->{x}, $p->{y}, $p->{dir});
  my %vec = (R => [1, 0], 2 => [-1, 0], 1 => [0, 1], 0 => [0, -1]); my $v = $vec{$dir} or die "Pin $k: Richtung $dir unbekannt\n";
  if ($d->{flags} =~ /A/) { $px = ($t->{name} eq 'Breakout' ? 0x8C : LWcct::mirror_w($t)) - $px; $v = [ -$v->[0], $v->[1] ] }
  die "Pin $k: Bauteil ist gedreht (I$d->{flags}) - nicht unterstuetzt\n" if $d->{flags} =~ /[^A]/;
  my @pin = ($d->{x} + $px, $d->{y} + $py); my @o = ($pin[0] + $v->[0] * $p->{len}, $pin[1] + $v->[1] * $p->{len});
  my $pinfirst = ($pin[0] < $o[0] || $pin[1] < $o[1]);
  my @pts = $pinfirst ? (@pin, @o) : (@o, @pin);
  my $T = $p->{io} =~ /^[127]$/ ? '(T2)' : $p->{io} =~ /^[89]$/ ? '(T0)' : '';
  my $lab = defined $pinlabel{$k} ? "(\x83(\x843)(G1103108)(\x821(^(\x91" . ($d->{flags} =~ /A/ ? '8' : '6') . ")(W" . $H->($pin[0]) . " " . $H->($pin[1] + 0x1C) . ")))" . LWcct::str_tag('g', $pinlabel{$k}) . ")" : '';
  my $att = "(>(Y$id " . sprintf("%X", $no) . ")(=(G" . ($pinfirst ? 'C' : '14') . ")" . join(' ', map { $H->($_) } @pts) . ")$T$lab)";
  $attach{$k} = $att; return $att }
sub stubgroup {                       # eigene Gruppe "Stummel + Name" fuer einen Pin
  my ($k, $name) = @_; my $att = stub_of($k);
  my ($g, @x) = $att =~ /\(=\((G[0-9A-F]+)\)(-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+)\)/ or die "Stummel $k?\n";
  my ($x1, $y1, $x2, $y2) = map { $X->($_) } @x; my ($lx, $ly) = $g eq 'G14' ? ($x1, $y1) : ($x2, $y2);
  my ($mnx, $mxx) = (sort { $a <=> $b } $x1, $x2, $lx - 0x200, $lx + 0x200)[0, -1]; my ($mny, $mxy) = (sort { $a <=> $b } $y1, $y2)[0, -1];
  my @bb = ($mnx, $mny - 0xB3, $mxx, $mxy + 0x5B);
  # an Breakout-Pins steht der Signalname schon als Pin-Beschriftung; der Netzname wird dort nur unsichtbar gefuehrt (wie LogicWorks)
  my $na = !defined $name ? '' : defined $pinlabel{$k} ? "(\x83(G141106)" . LWcct::str_tag('g', $name) . ")" : nameattr($lx, $ly, $name);
  my $r = "(?(z" . $H->($uid++) . ")(Z" . join(' ', map { $H->($_) } @bb) . ")" . $na . "$att)";
  return { raw => $r, pins => [$k], name => $name, stub => 1 } }
# ---- gezeichnete Gruppen: zerlegen, Drahtrest kuerzen, zusammensetzen (Zeichnung bleibt erhalten)
# Gruppe = (?(z..)(Z bbox)[Name](= x1 y1 x2 y2)...(>(Y id pin)..(=(G..) Stummel))...). Abzweigpunkt: (G1)/(G2) am
# 1./2. Endpunkt eines Leitungsstuecks, jeder Knoten mit 3+ Enden (Leitungen + Pin-Enden) genau einmal.
sub gparse { my $raw = shift; my (@pre, @segs, @atts); my $i = 2; my $L = length $raw;
  while ($i < $L - 1) { if (substr($raw, $i, 1) ne '(') { $i++; next }
    my ($d, $j) = (0, $i); do { my $ch = substr($raw, $j, 1); $d++ if $ch eq '('; $d-- if $ch eq ')'; $j++ } while ($d > 0 && $j < $L);
    my $it = substr($raw, $i, $j - $i); $i = $j;
    if ($it =~ /^\(=(?:\(G([0-9A-F]+)\))?(-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+)\)$/) { push @segs, { f => hex($1 // '0'), c => [ map { $X->($_) } $2, $3, $4, $5 ] } }
    elsif ($it =~ /^\(>\(Y([0-9A-F]+) ([0-9A-F]+)\)/) { my ($id, $pn) = ($1, hex $2); my ($g, @c) = $it =~ /\(=\((G[0-9A-F]+)\)(-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+)\)/;
      push @atts, { raw => $it, key => "$id.$pn", g => $g // '', c => [ map { $X->($_) } @c ] } }
    else { push @pre, $it } }
  return { pre => \@pre, segs => \@segs, atts => \@atts } }
sub onseg { my ($p, $s) = @_; my ($x1, $y1, $x2, $y2) = @{ $s->{c} }; my ($x, $y) = @$p;
  return $x == $x1 && $y >= ($y1 < $y2 ? $y1 : $y2) && $y <= ($y1 < $y2 ? $y2 : $y1) if $x1 == $x2;
  return $y == $y1 && $x >= ($x1 < $x2 ? $x1 : $x2) && $x <= ($x1 < $x2 ? $x2 : $x1) if $y1 == $y2; 0 }
sub outer { my ($a, $G) = @_; my @c = @{ $a->{c} }; return unless @c == 4; my @p = ([ @c[0, 1] ], [ @c[2, 3] ]);   # Ende des Stummels, an dem die Leitung ansetzt
  for my $p (@p) { return $p if grep { onseg($p, $_) } @{ $G->{segs} } }
  for my $p (@p) { return $p if grep { $_ != $a && @{ $_->{c} } == 4 && ("@{$_->{c}}[0,1]" eq "@$p" || "@{$_->{c}}[2,3]" eq "@$p") } @{ $G->{atts} } }
  return $a->{g} eq 'G14' ? $p[0] : $p[1] }
sub gbuild { my $G = shift; my %deg;
  for my $s (@{ $G->{segs} }) { $deg{"$s->{c}[0],$s->{c}[1]"}++; $deg{"$s->{c}[2],$s->{c}[3]"}++ }
  for my $a (@{ $G->{atts} }) { my $o = outer($a, $G) or next; $deg{"$o->[0],$o->[1]"}++ }
  my %done; for my $s (@{ $G->{segs} }) { my $f = $s->{f} & ~3; for my $e ([0, 1, 1], [2, 3, 2]) { my $p = "$s->{c}[$e->[0]],$s->{c}[$e->[1]]"; $f |= $e->[2] if $deg{$p} >= 3 && !$done{$p}++ } $s->{f} = $f }
  my (@xs, @ys); for my $s (@{ $G->{segs} }, @{ $G->{atts} }) { my @c = @{ $s->{c} }; push @xs, @c[0, 2] if @c == 4; push @ys, @c[1, 3] if @c == 4 }
  my @pre = @{ $G->{pre} };
  if (@xs) { my @bb = ((sort { $a <=> $b } @xs)[0] - 0x5B, (sort { $a <=> $b } @ys)[0] - 0x5B, (sort { $b <=> $a } @xs)[0] + 0x5B, (sort { $b <=> $a } @ys)[0] + 0x5B);
    for (@pre) { $_ = "(Z" . join(' ', map { $H->($_) } @bb) . ")" if /^\(Z-?[0-9A-F]+ / } }
  "(?" . join('', @pre) . join('', map { "(=" . ($_->{f} ? sprintf('(G%X)', $_->{f}) : '') . join(' ', map { $H->($_) } @{ $_->{c} }) . ")" } @{ $G->{segs} }) . join('', map { $_->{raw} } @{ $G->{atts} }) . ")" }
sub gprune { my ($G, $k) = @_;          # Pin k entfernen und die Leitung bis zum naechsten Abzweig/Pin zurueckbauen
  my ($a) = grep { $_->{key} eq $k } @{ $G->{atts} } or return; $G->{atts} = [ grep { $_ != $a } @{ $G->{atts} } ];
  my %anch = map { my $p = outer($_, $G); $p ? ("$p->[0],$p->[1]" => 1) : () } @{ $G->{atts} };
  while (1) { my %deg; for (@{ $G->{segs} }) { $deg{"$_->{c}[0],$_->{c}[1]"}++; $deg{"$_->{c}[2],$_->{c}[3]"}++ }
    my $rm; SEG: for my $s (@{ $G->{segs} }) { for my $e ([0, 1], [2, 3]) { my @pt = ($s->{c}[ $e->[0] ], $s->{c}[ $e->[1] ]); my $p = "$pt[0],$pt[1]";
        next if $deg{$p} > 1 || $anch{$p}; next if grep { $_ != $s && onseg(\@pt, $_) } @{ $G->{segs} };   # T auf eine Leitungsmitte: bleibt
        $rm = $s; last SEG } }
    last unless $rm; $G->{segs} = [ grep { $_ != $rm } @{ $G->{segs} } ] } }
sub detach {                          # Pin aus seinem Netz loesen. Gezeichnete Gruppe: Drahtrest zum Pin entfernen, Rest bleibt gezeichnet
  my $k = shift; my $net = delete $p2n{$k} or return;
  my @ng;
  for my $g (@{ $net->{groups} }) {
    if (!grep { $_ eq $k } @{ $g->{pins} }) { push @ng, $g; next }
    my @rest = grep { $_ ne $k } @{ $g->{pins} };
    my $G = $g->{stub} ? undef : gparse($g->{raw});
    if ($G && @{ $G->{segs} }) { gprune($G, $k); push @ng, { %$g, raw => gbuild($G), pins => \@rest } if @rest; next }
    push @ng, map { stubgroup($_, $net->{name}) } @rest;
  }
  $net->{groups} = \@ng; $net->{dirty} = 1 }
sub set_name {
  my ($net, $name) = @_; return if defined $net->{name} && $net->{name} eq $name;
  for my $g (@{ $net->{groups} }) {
    if ($g->{raw} =~ /\(\x83\(G1[45]1106\)/) { $g->{raw} =~ s/(\(\x83\(G1[45]1106\)(?:\(\x821\(\^\(\x917\)\(W[^)]*\)\)\))?)\(g[0-9A-F]+ "[^)]*\)/$1 . LWcct::str_tag('g', $name)/e }
    else { my ($a) = $g->{raw} =~ /(\(>\(Y[^)]+\)(?:\(G[0-9A-F]+\))?\(=\(G[0-9A-F]+\)[^)]*\))/;   # LogicWorks setzt teils (G2000) vor die Punkte
      die "set_name: kein Anschluss in Gruppe von Netz '$name'\n" unless $a; my ($gg, @x) = $a =~ /\(=\((G[0-9A-F]+)\)(\S+) (\S+) (\S+) (\S+)\)/;
      my ($lx, $ly) = $gg eq 'G14' ? ($X->($x[0]), $X->($x[1])) : ($X->($x[2]), $X->($x[3]));
      $g->{raw} =~ s/^(\(\?(?:\(G[0-9A-F]+\))?\(z[0-9A-F]+\)\(Z[^)]*\))/$1 . nameattr($lx, $ly, $name)/e or die "Gruppe ohne Kopf?\n" }
    $g->{name} = $name }
  $net->{name} = $name; $net->{dirty} = 1 }
sub netnamed { my $n = shift; my @h = grep { defined $_->{name} && $_->{name} eq $n && @{ $_->{groups} } } @nets; $h[0] }
sub connect_pins {
  my ($name, @keys) = @_;
  my $net = netnamed($name);
  unless ($net) { my ($k) = grep { $p2n{$_} } @keys; $net = $k ? $p2n{$k} : undef;
    if ($net && defined $net->{name} && $net->{name} ne $name) { $net = undef }      # benanntes fremdes Netz nicht kapern
    unless ($net) { $net = { name => undef, groups => [], head => "(B0", tail => ")", athead => "(\@0", new => 1 }; push @nets, $net } }
  set_name($net, $name);
  for my $k (@keys) {
    next if $p2n{$k} && $p2n{$k} == $net;
    if ($p2n{$k}) { my $o = $p2n{$k}; warn "  Hinweis: $k wird aus Netz " . ($o->{name} // 'ohne Namen') . " nach $name verlegt\n"; detach($k) }
    push @{ $net->{groups} }, stubgroup($k, $name); $p2n{$k} = $net; $net->{dirty} = 1 } }
sub place {
  my ($name, $tn, $pos) = @_; my $t = ftype($tn);
  my ($x, $y, $mir);
  if ($pos) { my @p = split /,/, $pos; $mir = (@p > 2 && lc $p[2] eq 's'); ($x, $y) = map { num($_) } @p[0, 1];   # @x,y,s = gespiegelt
    # so verschieben, dass die Pins im 70er-Raster liegen; sonst kann wire ihre Netze nicht zeichnen
    if (my $p0 = $t->{pins}[0]) { my $px = $mir ? LWcct::mirror_w($t) - $p0->{x} : $p0->{x};
      my ($ox, $oy) = (($x + $px) % 70, ($y + $p0->{y}) % 70); $x -= $ox > 35 ? $ox - 70 : $ox; $y -= $oy > 35 ? $oy - 70 : $oy;
      print "  $name: \@$p[0],$p[1] -> \@$x,$y (Pins ins 70er-Raster)\n" if $ox || $oy } }
  else { my ($gx, $gy, $dx, $dy, $rows) = @gp; ($x, $y) = ($gx + int($placed / $rows) * $dx, $gy + ($placed % $rows) * $dy); $placed++ }
  my %used = map { hex($_) => 1 } keys %dev; my $i = 1; $i++ while $used{$i}; my $id = sprintf("%X", $i);
  my $key = LWcct::at(LWcct::kid($t->{node}, 'U'));
  die "Name '$name' gibt es schon\n" if grep { ($dev{$_}{name} // '') eq $name } keys %dev;
  $dev{$id} = { id => $id, x => $x, y => $y, flags => ($mir ? 'A' : ''), type => LWcct::normkey($key), key => $key, tname => $t->{name}, name => $name, new => 1, auto => !$pos, z => $uid++ };
  devraw($id); push @order, $id; return $id }
sub devraw { my $id = shift; my $d = $dev{$id};
  # Clock: LogicWorks speichert Hoch-/Tiefzeit (Attribut 37 Delay.Dev) und das erste Taktereignis (A0 3(Y id FFFF)).
  # Fehlt das Ereignis, startet der Takt nie (Zeit bleibt 0, alles X) - geprueft 2026-10-20 an einer eigenen Schaltung.
  my $clk = $d->{tname} =~ /^Clock/;
  $d->{raw} = "(<$id(W" . $H->($d->{x}) . " " . $H->($d->{y}) . ")" . ($d->{flags} eq 'A' ? "(IA)" : '') . "(X$d->{key})(z" . $H->($d->{z}) . ")" . ($clk ? "(\x83(\x8437)(G1041002)(g5 \"10,10))" : '') .
              LWcct::stamp_attr() . nameattr($d->{x} + 0x8C, $d->{y} - 0x14, $d->{name}) . ($clk ? "(A0 3(Y$id FFFF))" : '') .
              (LWcct::kid(LWcct::type_of($m, $d)->{node}, 'E') ? LWlib::inst_copy($m, LWcct::type_of($m, $d)->{key}) : '') . ")" }   # Baustein: Instanzkopie

# ---------------------------------------------------------------- Bauplan ausfuehren
open my $pf, '<', $plan or die "Bauplan $plan: $!\n"; my $ln = 0;
while (my $l = <$pf>) { $ln++; $l =~ s/#(?![0-9A-Fa-f])[^\n]*//; $l =~ s/\s+#\s.*$//; my @w = split ' ', $l; next unless @w;
  my $cmd = lc shift @w; my $pos; @w = grep { /^@(.+)$/ ? do { $pos = $1; 0 } : 1 } @w;
  eval {
    if ($cmd eq 'delete') { for my $r (@w) { for my $id (dref($r)) { my $t = LWcct::type_of($m, $dev{$id}); detach("$id.$_"), delete $attach{"$id.$_"} for 1 .. @{ $t->{pins} }; delete $dev{$id}; @order = grep { $_ ne $id } @order } } }
    elsif ($cmd eq 'disconnect') { detach(pref($_)) for @w }
    elsif ($cmd eq 'place') { die "place NAME TYP\n" unless @w >= 2; place($w[0], join(' ', @w[1 .. $#w]), $pos) }
    elsif ($cmd eq 'connect') { my $n = shift @w; die "connect NETZ REF.PIN...\n" unless @w; connect_pins($n, map { pref($_) } @w) }
    elsif ($cmd eq 'rename') { my $net = netnamed($w[0]) or die "Netz $w[0] nicht gefunden\n"; set_name($net, $w[1]) }
    elsif ($cmd eq "library") { }   # schon im Vorlauf ausgewertet
    elsif ($cmd eq 'bus') { die "bus NAME X\n" unless @w == 2; die "Bus $w[0] gibt es schon\n" if $BUS{ $w[0] }; $BUS{ $w[0] } = { name => $w[0], x => num($w[1]), items => [] } }
    elsif ($cmd eq 'busjoin') {   # busjoin BUS1 BUS2 [BUS3 ...] Y: senkrechte Linien unten waagrecht verbinden (ein Bus)
      my $jy = num(pop @w); die "busjoin BUS1 BUS2 [..] Y\n" unless @w >= 2; for (@w) { die "Bus '$_' unbekannt\n" unless $BUS{$_} }
      $BUS{ $w[0] }{join} = [ @w[1 .. $#w] ]; $BUS{$_}{joined} = $w[0] for @w[1 .. $#w]; $BUS{$_}{jy} = $jy for @w }
    elsif ($cmd eq 'breakout') {
      my ($bn, $sl, @opt) = @w; my $b = $BUS{$bn} or die "Bus '$bn' unbekannt (erst: bus $bn X)\n"; die "breakout braucht \@y\n" unless defined $pos;
      my @sig = split /,/, $sl; my $n = @sig; my $mir = grep { lc $_ eq 'links' } @opt; my $by = num($pos);
      my $key = $BKEY{$sl} or die "intern: kein Breakout-Typ fuer $sl\n";
      my %used = map { hex($_) => 1 } keys %dev; my $i = 1; $i++ while $used{$i}; my $id = sprintf("%X", $i);
      my $bx = $mir ? $b->{x} - 0x8C : $b->{x};
      $dev{$id} = { id => $id, x => $bx, y => $by, flags => ($mir ? 'A' : ''), type => $key, tname => 'Breakout',
                    raw => "(<$id(G2)(W" . $H->($bx) . " " . $H->($by) . ")" . ($mir ? "(IA)" : '') . "(X$key)(z" . $H->($uid++) . "))", new => 1 };
      push @order, $id;
      for my $k (0 .. $n - 1) { my $pk = "$id." . ($n + 1 - $k); $pinlabel{$pk} = $sig[$k]; connect_pins($sig[$k], $pk) }   # Pin 2 = unterstes Signal
      push @{ $b->{items} }, { id => $id, top => $by + 0x46, bot => $by + 0x46 + ($n - 1) * 0x8C + 0x46, sigs => [ map { "$id." . ($n + 1 - $_) } 0 .. $n - 1 ] } }
    elsif ($cmd eq 'grid') { my @g = map { num($_) } split /,/, $w[0]; die "grid x,y,dx,dy,zeilen\n" unless @g == 5; @gp = @g; $placed = 0 }
    elsif ($cmd eq 'nand2' || $cmd eq 'gate') {
      my ($name, $tn, %con);
      if ($cmd eq 'nand2') { die "nand2 NAME A B Y\n" unless @w == 4; ($name, $tn) = ($w[0], 'NAND-2'); %con = (INA => $w[1], INB => $w[2], OUT => $w[3]) }
      else { $name = shift @w; my @t; while (@w && $w[0] !~ /=/) { push @t, shift @w } $tn = join ' ', @t; %con = map { split /=/, $_, 2 } @w; $tn = kbd($tn, keys %con) }
      my $id = place($name, $tn, $pos);
      for my $p (sort keys %con) { my $no = LWcct::pin_no($m, $dev{$id}, $p) or die "Pin $p an $tn unbekannt, Pins: " . pins($id) . "\n"; connect_pins($con{$p}, "$id.$no") } }
    elsif ($cmd eq 'wire') { die "wire NETZ... | wire alle | wire zuerst NETZ... | wire anbinden NETZ...|alle\n" unless @w;
      if (lc $w[0] eq q{zuerst}) { shift @w; $FIRST{$_} = 1 + keys %FIRST for grep { !$FIRST{$_} } map { split q{,} } @w } elsif (lc $w[0] eq 'anbinden') { shift @w; push @ANB, @w } else { push @WIRE, @w } }
    elsif ($cmd eq 'anordnen') { $LAYOUT = defined $pos ? [ map { num($_) } split /,/, $pos ] : [] }
    else { die "unbekannter Befehl '$cmd'\n" }
  }; die "Bauplan Zeile $ln: $@" if $@;
}

# ---------------------------------------------------------------- offene Pins komplexer Bauteile anschliessen
# LogicWorks stuerzt beim Laden ab ("Internal Error, Exception SendUnpackNotifies"), wenn ein neu eingefuegter
# Zaehler/Register/Schieberegister einen offenen Pin hat (geprueft 2026-10-21: Counter-4 mit offenem CO, Reg-4 und
# Shift Reg-8 einzeln, auch mit offenen Eingaengen; Hex Keyboard/Hex Display mit offenem Pin ebenso, 2026-12-10 mit
# offenem STB). Einfache Gatter vertragen offene Pins. Jeder offene Pin bekommt
# daher einen Stummel mit Namen <Bauteil>_<Pin>; ein offener Eingang bleibt ohne Quelle und wird von lw-check gemeldet.
for my $id (grep { $dev{$_}{new} } @order) {
  my $d = $dev{$id}; next if $d->{tname} =~ /^(N?AND|N?OR|XN?OR|NOT|Buffer|Binary|Clock|\+5V|Ground|Breakout|Port)/;
  my $t = LWcct::type_of($m, $d) or next;
  for my $i (1 .. @{ $t->{pins} }) {
    my $p = $t->{pins}[$i - 1]; next if $p2n{"$id.$i"};
    (my $pn = $p->{name}) =~ s{/}{n}g; my $nm = ($d->{name} // "D$id") . "_$pn";
    connect_pins($nm, "$id.$i"); warn "  Hinweis: offener " . ($p->{out} ? "Ausgang" : "EINGANG") . " $nm angeschlossen (sonst stuerzt LogicWorks beim Laden ab)\n";
  }
}

# ---------------------------------------------------------------- anordnen: Bauteile nach Signalfluss in Spalten
# Alle mit place/gate ohne @x,y gesetzten Bauteile werden neu angeordnet: Spalte = laengster Weg von den Quellen
# (Rueckkopplungen werden dabei ignoriert), Bauteile ohne Ausgang (Anzeigen) in die letzte Spalte. Innerhalb einer
# Spalte nach der mittleren Zeile der Vorgaenger sortiert (weniger Kreuzungen). Zwischen den Spalten bleibt ein Kanal,
# breit genug fuer eine senkrechte Leitung je Netz, das dort beginnt.
if ($LAYOUT) {
  my @nodes = grep { $dev{$_} && $dev{$_}{auto} } @order; my %isn = map { $_ => 1 } @nodes;
  my (%succ, %pred, %netsrc);
  for my $n (@nets) { my (@s, @t);
    for my $k (map { @{ $_->{pins} } } @{ $n->{groups} }) { my ($id, $no) = split /\./, $k; next unless $isn{$id}; my $pi = LWcct::pin_info($m, $dev{$id}, $no) or next; push @{ $pi->{out} ? \@s : \@t }, $id }
    for my $s (@s) { $netsrc{$s}++; for my $t (@t) { next if $s eq $t; $succ{$s}{$t} = 1; $pred{$t}{$s} = 1 } } }
  # Rueckwaertskanten (Zyklen) per Tiefensuche finden und weglassen
  my (%st, %back); my $dfs; $dfs = sub { my $v = shift; $st{$v} = 1; for my $w (sort keys %{ $succ{$v} || {} }) { if (($st{$w} // 0) == 1) { $back{"$v>$w"} = 1 } elsif (!$st{$w}) { $dfs->($w) } } $st{$v} = 2 };
  $dfs->($_) for grep { !%{ $pred{$_} || {} } } @nodes; $dfs->($_) for grep { !$st{$_} } @nodes;
  my %col = map { $_ => 0 } @nodes;
  for (1 .. @nodes) { my $ch = 0; for my $s (@nodes) { for my $t (keys %{ $succ{$s} || {} }) { next if $back{"$s>$t"}; if ($col{$t} < $col{$s} + 1) { $col{$t} = $col{$s} + 1; $ch = 1 } } } last unless $ch }
  my $maxc = 0; $maxc = $col{$_} > $maxc ? $col{$_} : $maxc for @nodes;
  for my $v (@nodes) { my $t = LWcct::type_of($m, $dev{$v}); $col{$v} = $maxc if %{ $pred{$v} || {} } && !grep { $_->{out} } @{ $t->{pins} } }
  # so spaet wie moeglich: Bauteile mit Spielraum direkt vor ihren ersten Verbraucher schieben (kuerzere Leitungen).
  # Eingabebauteile (ohne Vorgaenger) bleiben in Spalte 0.
  for my $v (sort { $col{$b} <=> $col{$a} } @nodes) {
    next unless %{ $pred{$v} || {} };
    my @s = grep { !$back{"$v>$_"} && grep { $_->{out} } @{ LWcct::type_of($m, $dev{$_})->{pins} } } keys %{ $succ{$v} || {} }; next unless @s;   # Anzeigen zaehlen nicht
    my $lim = (sort { $a <=> $b } map { $col{$_} } @s)[0] - 1; $col{$v} = $lim if $lim > $col{$v} }
  # Senken mit Pins rechts (Port Out) spiegeln: sie stehen rechts, ihr Pin muss zum Signal nach links zeigen
  for my $v (@nodes) { my $t = LWcct::type_of($m, $dev{$v}); next if grep { $_->{out} } @{ $t->{pins} }; my $mw = LWcct::mirror_w($t);
    $dev{$v}{flags} = q{A} if @{ $t->{pins} } && !grep { $_->{x} * 2 <= $mw } @{ $t->{pins} } }
  # Groesse je Bauteil aus den Pin-Ansatzpunkten (gespiegelt: x' = mirror_w - x)
  my %sz; for my $v (@nodes) { my $t = LWcct::type_of($m, $dev{$v}); my @px = map { $dev{$v}{flags} =~ /A/ ? LWcct::mirror_w($t) - $_->{x} : $_->{x} } @{ $t->{pins} }; my @py = map { $_->{y} } @{ $t->{pins} };
    $sz{$v} = [ (sort { $a <=> $b } @px)[0], (sort { $a <=> $b } @px)[-1], (sort { $a <=> $b } @py)[0], (sort { $a <=> $b } @py)[-1] ] }
  my ($x0, $y0) = @$LAYOUT ? @$LAYOUT : @gp[0, 1];
  my (%row, $x) = (); $x = $x0; my ($yb, $ybot) = ($y0, $y0);   # Bahn: neue Zeile von Spalten, wenn rechts 30000 erreicht waere
  for my $cn (0 .. $maxc) {
    my @in = grep { $col{$_} == $cn } @nodes; next unless @in;
    my %bc = map { my $v = $_; my @p = grep { defined $row{$_} } keys %{ $pred{$v} || {} }; ($v => @p ? (eval { my $s = 0; $s += $row{$_} for @p; $s }) / @p : 1e6) } @in;
    my %ord = map { $nodes[$_] => $_ } 0 .. $#nodes;
    @in = sort { $bc{$a} <=> $bc{$b} || $ord{$a} <=> $ord{$b} } @in;
    my ($cw) = sort { $b <=> $a } map { $sz{$_}[1] - $sz{$_}[0] } @in;
    if ($x > $x0 && $x + 140 + $cw > 30000) { $x = $x0; $yb = $ybot + 1400 }   # LogicWorks speichert Koordinaten mit 16 Bit
    my $w = 0; my $y = $yb; my $nnet = 0;
    for my $v (@in) { my ($a0, $a1, $b0, $b1) = @{ $sz{$v} }; my $d = $dev{$v};
      $d->{x} = $x + 140 - $a0; $d->{y} = $y - $b0; $row{$v} = $y; $y += ($b1 - $b0) + 630; $w = $a1 - $a0 if $a1 - $a0 > $w; $nnet += $netsrc{$v} // 0 }
    $ybot = $y if $y > $ybot;
    $x += $w + 280 + 140 * ($nnet + 1) }
  # Bauteile neu schreiben, ihre Anschluss-Stummel neu berechnen
  my %mv = map { $_ => 1 } @nodes;
  for my $v (@nodes) { devraw($v); my $t = LWcct::type_of($m, $dev{$v}); delete $attach{"$v.$_"} for 1 .. @{ $t->{pins} } }
  for my $n (@nets) { $n->{groups} = [ map { my $g = $_; my ($id) = split /\./, ($g->{pins}[0] // ''); ($g->{stub} && @{ $g->{pins} } == 1 && $mv{$id}) ? stubgroup($g->{pins}[0], $n->{name}) : $g } @{ $n->{groups} } ] }
  printf "  angeordnet: %d Bauteile in %d Spalten\n", scalar @nodes, $maxc + 1;
}

# ---------------------------------------------------------------- Leitungen zeichnen (wire)
# Jedes Netz wird mit dem Router (LWroute.pm) auf dem 70er-Raster gelegt: um Bauteile herum, nie auf einer fremden
# Leitung, Kreuzungen nur senkrecht und ohne Knick, moeglichst wenige Knicke. An Abzweigungen (3+ Enden) setzt LogicWorks einen
# Punkt: Flag 1 = Punkt am 1. Endpunkt, 2 = am 2. Endpunkt; jeder Knoten wird genau einmal markiert (so wie in
# Dateien von LogicWorks selbst). Segmente der Laenge 0 lehnt LogicWorks ab (Fehler 0x3231) - sie entstehen hier nicht.
if (@WIRE || @ANB) {
  my @todo; my %seen;
  for my $w (@WIRE) {
    if (lc $w eq 'alle') { push @todo, grep { my $n = $_; @{ $n->{groups} } && !grep { !$_->{stub} } @{ $n->{groups} } } @nets }
    else { my $n = netnamed($w) or die "wire: Netz $w nicht gefunden\n"; push @todo, $n } }
  @todo = grep { !$seen{"$_"}++ && (map { @{ $_->{pins} } } @{ $_->{groups} }) > 1 } @todo;
  my %todo = map { ("$_" => 1) } @todo;
  my $R = LWroute->new; my $G = $LWroute::G;
  # 1. Bauteilkoerper sperren. Koerper = Rechteck der Pin-Ansatzpunkte, senkrecht um ein Rasterfeld erweitert;
  #    liegen alle Pins auf einer Seite (z. B. Tastatur), reicht der Koerper 6 Felder zur anderen Seite.
  for my $id (keys %dev) { my $d = $dev{$id}; my $t = LWcct::type_of($m, $d) or next; next if $t->{name} eq 'Breakout';
    my @p = @{ $t->{pins} }; next unless @p;
    if ($d->{flags} =~ /[^A]/) {   # gedreht: Koerper aus den gezeichneten Anschluessen (Pin-Punkt -> Ende) ableiten
      my @pts; for my $no (1 .. @p) { my $a = $attach{"$id.$no"} or next;
        my ($g, @c) = $a =~ /\(=\((G[0-9A-F]+)\)(-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+)\)/ or next; @c = map { $X->($_) } @c;
        push @pts, $g eq 'G14' ? [ @c[2, 3], @c[0, 1] ] : [ @c[0, 1], @c[2, 3] ] }
      next unless @pts;
      if (@pts == 1) { my ($px, $py, $ox, $oy) = @{ $pts[0] }; my ($vx, $vy) = ($px <=> $ox, $py <=> $oy); my ($ax, $ay) = ($px + $vx * 420, $py + $vy * 420);
        $R->block_rect((sort { $a <=> $b } $px, $ax)[0] - ($vy ? $G : 0), (sort { $a <=> $b } $py, $ay)[0] - ($vx ? $G : 0), (sort { $b <=> $a } $px, $ax)[0] + ($vy ? $G : 0), (sort { $b <=> $a } $py, $ay)[0] + ($vx ? $G : 0)) }
      else { my @xs = map { $_->[0] } @pts; my @ys = map { $_->[1] } @pts;
        $R->block_rect((sort { $a <=> $b } @xs)[0], (sort { $a <=> $b } @ys)[0] - $G, (sort { $b <=> $a } @xs)[0], (sort { $b <=> $a } @ys)[0] + $G) }
      next }
    my @px = map { my $x = $_->{x}; $d->{flags} =~ /A/ ? undef : $x } @p;
    my ($x0, $x1) = (sort { $a <=> $b } map { $_->{x} } @p)[0, -1]; my ($y0, $y1) = (sort { $a <=> $b } map { $_->{y} } @p)[0, -1];
    if ($x0 == $x1) { my $right = grep { ($_->{dir} // 'R') eq 'R' } @p; if ($right) { $x0 -= 420 } else { $x1 += 420 } }
    if ($d->{flags} =~ /A/) { my $wd = LWcct::mirror_w($t); ($x0, $x1) = ($wd - $x1, $wd - $x0) }
    $R->block_rect($d->{x} + $x0, $d->{y} + $y0 - $G, $d->{x} + $x1, $d->{y} + $y1 + $G) }
  # 2. alle Pin-Stummel: Stummel gesperrt, Ende gehoert dem Netz (oder ist gesperrt, wenn der Pin frei ist)
  my (%pinend, @term);
  for my $id (keys %dev) { my $t = LWcct::type_of($m, $dev{$id}) or next;
    for my $no (1 .. @{ $t->{pins} }) { my $k = "$id.$no"; next if $t->{name} eq 'Breakout' && $no == 1;
      my $a = stub_of($k); my ($g, @c) = $a =~ /\(=\((G[0-9A-F]+)\)(-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+)\)/ or next; @c = map { $X->($_) } @c;
      my ($px, $py, $ox, $oy) = $g eq 'G14' ? (@c[2, 3], @c[0, 1]) : (@c[0, 1], @c[2, 3]);
      $pinend{$k} = [ $ox, $oy ]; push @term, [ $k, $px, $py, $ox, $oy ] } }
  # Busnetze: Ein Netz mit Breakout-Pins wird nicht am Stueck gelegt. Jeder andere Pin kommt zum naechstgelegenen
  # Breakout-Pin des Netzes; jede solche Gruppe wird eine eigene Zeichnung (Router-Kennung Netz#Nr), den Rest traegt der Bus.
  my (%rid, %clu); my $isbrk = sub { my ($id) = split /\./, $_[0]; ($dev{$id}{tname} // '') eq 'Breakout' };
  for my $n (@todo) { my @keys = map { @{ $_->{pins} } } @{ $n->{groups} }; my @bk = grep { $isbrk->($_) && $pinend{$_} } @keys; next unless @bk;
    my %grp = map { ($_ => [$_]) } @bk;
    for my $k (grep { !$isbrk->($_) } @keys) { my $p = $pinend{$k} or next;
      my ($best) = sort { abs($pinend{$a}[0] - $p->[0]) + abs($pinend{$a}[1] - $p->[1]) <=> abs($pinend{$b}[0] - $p->[0]) + abs($pinend{$b}[1] - $p->[1]) } @bk;
      push @{ $grp{$best} }, $k }
    # Breakout ohne eigenen Partner (z. B. dasselbe Signal geht auf zwei Busse): an die Gruppe des naechstgelegenen
    # anderen Pins anhaengen, dann zeichnet der Router von dort eine Leitung zu beiden Breakouts
    my $d = sub { abs($pinend{ $_[0] }[0] - $pinend{ $_[1] }[0]) + abs($pinend{ $_[0] }[1] - $pinend{ $_[1] }[1]) };
    for my $bp (grep { @{ $grp{$_} } == 1 } @bk) { my @nb = grep { !$isbrk->($_) && $pinend{$_} } @keys; next unless @nb;
      my ($p) = sort { $d->($bp, $a) <=> $d->($bp, $b) } @nb; my ($host) = grep { my $h = $_; grep { $_ eq $p } @{ $grp{$h} } } keys %grp;
      next unless $host && $host ne $bp; push @{ $grp{$host} }, $bp; delete $grp{$bp} }
    my $i = 0; $clu{"$n"} = [ map { $i++; my $g = $grp{$_}; $rid{$_} = "$n#$i" for @$g; $g } sort { $pinend{$a}[1] <=> $pinend{$b}[1] || $pinend{$a}[0] <=> $pinend{$b}[0] } grep { $grp{$_} } @bk ] }
  for my $tm (@term) { my ($k, $px, $py, $ox, $oy) = @$tm; my $net = $p2n{$k};
    $R->terminal($net ? ($rid{$k} // "$net") : "frei:$k", $px, $py, $ox, $oy);
    delete $attach{$k} unless $net }
  # 3. vorhandene Leitungen der Netze, die nicht neu gelegt werden, und Busleitungen
  for my $n (grep { !$todo{"$_"} } @nets) { for my $g (@{ $n->{groups} }) {
    while ($g->{raw} =~ /\(=(?:\(G[0-9A-F]+\))?(-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+)\)/g) { $R->existing("$n", map { $X->($_) } $1, $2, $3, $4) } } }
  for my $b (@{ $c->{buses} }) { next unless grep { $dev{ $_->{dev} } && !$dev{ $_->{dev} }{new} } @{ $b->{pins} };   # geloeschter Bus ist kein Hindernis
    my $braw = LWcct::raw($m, $b->{node}); while ($braw =~ /\(=(?:\(G[0-9A-F]+\))?(-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+)\)/g) { $R->existing("bus$b->{id}", map { $X->($_) } $1, $2, $3, $4) } }
  for my $bu (values %BUS) { my @it = sort { $a->{top} <=> $b->{top} } @{ $bu->{items} }; next unless @it; my ($bbot) = sort { $b <=> $a } map { $_->{bot} } @it;
    $bbot = $bu->{jy} - 0x118 if defined $bu->{jy} && $bu->{jy} - 0x118 > $bbot;   # U-Bus: Linie reicht bis zur waagrechten Verbindung
    $R->existing("bus$bu->{name}", $bu->{x}, $it[0]{top} - 0x118, $bu->{x}, $bbot + 0x118);
    if ($bu->{join}) { my @xs = sort { $a <=> $b } map { $BUS{$_}{x} } $bu->{name}, @{ $bu->{join} }; $R->existing("bus$bu->{name}", $xs[0], $bu->{jy}, $xs[-1], $bu->{jy});
      my (undef, $jj) = LWroute::cell(0, $bu->{jy}); my ($i0) = LWroute::cell($xs[0], 0); my ($i1) = LWroute::cell($xs[-1], 0);
      for my $dj (-2, -1, 1, 2) { $R->{noh}{ "$_," . ($jj + $dj) } = 1 for $i0 .. $i1 } }
    # neben der Buslinie (2 Rasterfelder je Seite) keine senkrechten Leitungen: sie saehen aus wie ein Teil des Busses
    my ($bi) = LWroute::cell($bu->{x}, 0); my (undef, $j0) = LWroute::cell(0, $it[0]{top} - 0x118); my (undef, $j1) = LWroute::cell(0, $bbot + 0x118);
    for my $di (-2, -1, 1, 2) { $R->{nov}{ ($bi + $di) . ",$_" } = 1 for $j0 .. $j1 } }
  # 4. Netze legen: grosse Netze zuerst
  my ($wired, @fail) = (0);
  for my $n (sort { ($FIRST{ $a->{name} // "" } || 1e9) <=> ($FIRST{ $b->{name} // "" } || 1e9) || (map { @{ $_->{pins} } } @{ $b->{groups} }) <=> (map { @{ $_->{pins} } } @{ $a->{groups} }) } @todo) {
    my @all = map { @{ $_->{pins} } } @{ $n->{groups} };
    my @off = grep { my $p = $pinend{$_}; $p->[0] % $G || $p->[1] % $G } @all;
    if (@off) { push @fail, ($n->{name} // '?') . " (Pin nicht im 70er-Raster: @off)"; next }
    my (@ng, $bad);
    for my $keys (@{ $clu{"$n"} || [ \@all ] }) {
      if (@$keys == 1) { push @ng, stubgroup($keys->[0], $n->{name}); push @fail, ($n->{name} // '?') . " (Breakout-Pin $keys->[0] ohne Partner)"; next }
      my $rn = $rid{ $keys->[0] } // "$n";
      my ($src) = grep { my ($id, $no) = split /\./; my $pi = LWcct::pin_info($m, $dev{$id}, $no); $pi && $pi->{out} && !$isbrk->($_) } @$keys; $src //= $keys->[0];
      my @ord = ($src, grep { $_ ne $src } @$keys);
      my $edges = $R->route_net($rn, [ map { $pinend{$_} } @ord ]) // $R->route_net($rn, [ map { $pinend{$_} } @ord ], 45);   # 2. Versuch mit groesserem Suchfenster
      unless ($edges) { push @fail, ($n->{name} // '?') . " (kein Weg gefunden)"; $bad = 1; last }
      my $seg = LWroute::segments($edges, [ map { $pinend{$_} } @ord ]);
      my %deg; $deg{"$_->[0],$_->[1]"}++, $deg{"$_->[2],$_->[3]"}++ for @$seg; $deg{ join ',', @{ $pinend{$_} } }++ for @$keys;
      my (%done, $txt) = (); $txt = '';
      for my $s (@$seg) { my $f = 0; for my $e ([0, 1, 1], [2, 3, 2]) { my $p = "$s->[$e->[0]],$s->[$e->[1]]"; $f |= $e->[2] if $deg{$p} >= 3 && !$done{$p}++ }
        $txt .= "(=" . ($f ? "(G$f)" : '') . join(' ', map { $H->($_) } @$s) . ")" }
      my @xs = map { ($_->[0], $_->[2]) } @$seg; my @ys = map { ($_->[1], $_->[3]) } @$seg; push @xs, map { $pinend{$_}[0] } @$keys; push @ys, map { $pinend{$_}[1] } @$keys;
      my @bb = ((sort { $a <=> $b } @xs)[0] - 0x5B, (sort { $a <=> $b } @ys)[0] - 0x5B, (sort { $b <=> $a } @xs)[0] + 0x5B, (sort { $b <=> $a } @ys)[0] + 0x5B);
      my $na = defined $n->{name} ? "(\x83(G141106)" . LWcct::str_tag('g', $n->{name}) . ")" : '';
      push @ng, { raw => "(?(z" . $H->($uid++) . ")(Z" . join(' ', map { $H->($_) } @bb) . ")$na$txt" . join('', map { stub_of($_) } @$keys) . ")", pins => [@$keys], name => $n->{name}, wired => 1 } }
    next if $bad;
    $n->{groups} = \@ng; $n->{dirty} = 1; $wired++;
  }
  # 5. anbinden: Pins, die nur per Namens-Stummel am Netz haengen, mit einer Leitung an die vorhandene Zeichnung
  #    des Netzes anschliessen (T-Abzweig; das getroffene Leitungsstueck wird am Abzweig geteilt, wie LogicWorks es speichert)
  my (@anb, %sa); for my $w (@ANB) {
    if (lc $w eq 'alle') { push @anb, grep { my $n = $_; (grep { $_->{stub} } @{ $n->{groups} }) && (grep { !$_->{stub} } @{ $n->{groups} }) } @nets }
    else { my $n = netnamed($w) or die "wire anbinden: Netz $w nicht gefunden\n"; push @anb, $n } }
  for my $n (grep { !$sa{"$_"}++ } @anb) {
    my @dg = grep { !$_->{stub} } @{ $n->{groups} }; my @sg = grep { $_->{stub} } @{ $n->{groups} };
    unless (@dg && @sg) { push @fail, ($n->{name} // '?') . " (anbinden: keine Zeichnung oder nichts anzubinden)" if !@dg; next }
    my @P = map { gparse($_->{raw}) } @dg; my %seed;
    for my $Gp (@P) { for my $s (@{ $Gp->{segs} }) { my ($x1, $y1, $x2, $y2) = @{ $s->{c} }; my ($i1, $j1) = LWroute::cell($x1, $y1); my ($i2, $j2) = LWroute::cell($x2, $y2);
        my ($di, $dj) = ($i2 <=> $i1, $j2 <=> $j1); my ($i, $j) = ($i1, $j1); while (1) { $seed{"$i,$j"} = 1; last if $i == $i2 && $j == $j2; $i += $di; $j += $dj } }
      for my $a (@{ $Gp->{atts} }) { my $o = outer($a, $Gp) or next; my ($i, $j) = LWroute::cell(@$o); $seed{"$i,$j"} = 1 } }
    my @keys = map { @{ $_->{pins} } } @sg;
    my @off = grep { my $p = $pinend{$_}; $p->[0] % $G || $p->[1] % $G } @keys;
    if (@off) { push @fail, ($n->{name} // '?') . " (Pin nicht im 70er-Raster: @off)"; next }
    my @sd = map { [ split /,/ ] } keys %seed;
    my ($edges, $joins) = $R->route_tree("$n", [ map { $pinend{$_} } @keys ], \@sd);
    ($edges, $joins) = $R->route_tree("$n", [ map { $pinend{$_} } @keys ], \@sd, 45) unless $edges;
    unless ($edges) { push @fail, ($n->{name} // '?') . " (anbinden: kein Weg gefunden)"; next }
    my @jp = map { [ $_->[0] * $G, $_->[1] * $G ] } @$joins;
    my $seg = LWroute::segments($edges, [ (map { $pinend{$_} } @keys), @jp ]);
    # betroffene Gruppen: die, auf deren Leitung oder Pin-Ende ein Anschlusspunkt liegt; dort Leitungsstueck teilen
    my %hit; for my $p (@jp) { for my $gi (0 .. $#P) { my $Gp = $P[$gi]; my $on = 0;
        for my $s (@{ $Gp->{segs} }) { next unless onseg($p, $s); $on = 1; my @c = @{ $s->{c} };
          if ("@c[0,1]" ne "@$p" && "@c[2,3]" ne "@$p") { push @{ $Gp->{segs} }, { f => 0, c => [ @$p, @c[2, 3] ] }; $s->{c} = [ @c[0, 1], @$p ]; $s->{f} &= ~2 } last }
        $on ||= grep { my $o = outer($_, $Gp); $o && "@$o" eq "@$p" } @{ $Gp->{atts} };
        if ($on) { $hit{$gi} = 1; last } } }
    my @hi = sort { $a <=> $b } keys %hit; @hi = (0) unless @hi;
    my $T = $P[ $hi[0] ]; my @pins = map { @{ $dg[$_]{pins} } } @hi;
    for my $gi (@hi[1 .. $#hi]) { push @{ $T->{segs} }, @{ $P[$gi]{segs} }; push @{ $T->{atts} }, @{ $P[$gi]{atts} } }
    push @{ $T->{segs} }, map { { f => 0, c => [@$_] } } @$seg;
    push @{ $T->{atts} }, @{ gparse("(?" . join('', map { stub_of($_) } @keys) . ")")->{atts} };
    my %drop = map { ($_ => 1) } @hi;
    $n->{groups} = [ (map { $dg[$_] } grep { !$drop{$_} } 0 .. $#dg), { %{ $dg[ $hi[0] ] }, raw => gbuild($T), pins => [ @pins, @keys ] } ];
    $n->{dirty} = 1; $wired++ }
  print "  Leitungen gezeichnet: $wired Netze\n";
  warn "  FEHLER nicht gezeichnet (nur per Namen verbunden): $_\n" for @fail; our $NICHT_GEZEICHNET = @fail;
}

# Netze ohne Namen, die durch Aufteilen mehrere Gruppen haben, brauchen einen Namen
my $auto = 0;
for my $n (@nets) { next unless $n->{dirty} && !defined $n->{name} && @{ $n->{groups} } > 1;
  my $nm; do { $nm = "n" . ++$auto } while netnamed($nm); set_name($n, $nm); warn "  Hinweis: Netz ohne Namen wurde aufgeteilt, heisst jetzt $nm\n" }

# ---------------------------------------------------------------- Schreiben
my $devsec = join '', map { $dev{$_}{raw} } sort { hex($a) <=> hex($b) } grep { $dev{$_} } @order;
# Netznummern: vorhandene Netze behalten ihre Nummer (Busse verweisen darauf und teilen sich den Nummernkreis),
# neue Netze bekommen freie Nummern.
my ($k, $netsec) = (0, '');
my %usedid = map { hex($_->{id}) => 1 } @{ $c->{nets} }, @{ $c->{buses} }; my $nextid = 1;
my %alive;
for my $n (grep { @{ $_->{groups} } } @nets) {
  $k++; my $h;
  if ($n->{new}) { $nextid++ while $usedid{$nextid}; $usedid{$nextid} = 1; $h = sprintf("%X", $nextid) }
  else { ($h) = $n->{head} =~ /^\(B([0-9A-F]+)/ }
  $alive{$h} = 1; $n->{outid} = $h;
  (my $head = $n->{head}) =~ s/^\(B[0-9A-F]+/(B$h/; (my $ah = $n->{athead}) =~ s/^\(\@[0-9A-F]+/(\@$h/;
  $netsec .= $head . $ah . join('', map { $_->{raw} } @{ $n->{groups} }) . ")" . $n->{tail} }
# Busse: Signalliste (D ...) von Netzen bereinigen, die es nicht mehr gibt
my $after = substr($raw, $firstnet{end});
for my $b (sort { $b->{node}{start} <=> $a->{node}{start} } @{ $c->{buses} }) {
  die "Bus liegt nicht hinter den Netzen\n" if $b->{node}{start} < $firstnet{end};
  my @live = grep { $dev{ $_->{dev} } && !$dev{ $_->{dev} }{new} } @{ $b->{pins} };   # neue Bauteile mit wiederverwendeter Nummer zaehlen nicht
  if (!@live) { substr($after, $b->{node}{start} - $firstnet{end}, $b->{node}{end} - $b->{node}{start}) = ''; warn "  Hinweis: Bus $b->{id} entfernt (keine Breakouts mehr)\n"; next }
  die "Bus $b->{id}: nur ein Teil seiner Breakouts wurde geloescht - das wird nicht unterstuetzt\n" if @live < @{ $b->{pins} };
  my $d = LWcct::kid($b->{node}, 'D') or next;
  my @ids = split ' ', LWcct::at($d); my @keep = grep { $alive{$_} } @ids; next if @keep == @ids;
  warn "  Hinweis: Bus $b->{id} verliert Signal(e) " . join(',', grep { !$alive{$_} } @ids) . "\n";
  substr($after, $d->{start} - $firstnet{end}, $d->{end} - $d->{start}) = "(D " . join(' ', @keep) . ")" }
# neue Busse: senkrechte Linie bei x; Endstueck oben (G1000), Luecken zwischen den Breakout-Stummeln, Endstueck unten (G2000)
my $bussec = '';
my $busline = sub {                   # eine senkrechte Buslinie: (Segmente, x0, y0, x1, y1); $jy = Ende unten bei der waagrechten Verbindung
  my ($bu, $jy) = @_; my @it = sort { $a->{top} <=> $b->{top} } @{ $bu->{items} }; die "Bus $bu->{name} hat keine Breakouts\n" unless @it;
  for my $s (0, 1) { my @ss = grep { ($dev{ $_->{id} }{flags} =~ /A/ ? 1 : 0) == $s } @it;   # gleiche Seite darf sich nicht ueberlappen
    for my $i (1 .. $#ss) { die "Bus $bu->{name}: Breakouts ueberlappen (y-Abstand zu klein)\n" if $ss[$i]{top} < $ss[ $i - 1 ]{bot} } }
  my @iv; for my $t (@it) { if (@iv && $t->{top} <= $iv[-1][1]) { $iv[-1][1] = $t->{bot} if $t->{bot} > $iv[-1][1] } else { push @iv, [ $t->{top}, $t->{bot} ] } }   # belegte Abschnitte (beide Seiten)
  my ($x, $yt, $yb) = ($bu->{x}, $iv[0][0] - 0x118, $iv[-1][1] + 0x118);
  die "Bus $bu->{name}: Breakouts reichen unter die Verbindung bei y=$jy\n" if defined $jy && $jy < $iv[-1][1] + 0x46;
  my $seg = "(=(G1000)" . join(' ', map { $H->($_) } $x, $yt, $x, $iv[0][0]) . ")";
  $seg .= defined $jy ? "(=" . join(' ', map { $H->($_) } $x, $iv[-1][1], $x, $jy) . ")" : "(=(G2000)" . join(' ', map { $H->($_) } $x, $iv[-1][1], $x, $yb) . ")";
  for my $i (1 .. $#iv) { $seg .= "(=" . join(' ', map { $H->($_) } $x, $iv[ $i - 1 ][1], $x, $iv[$i][0]) . ")" }
  return ($seg, \@it, $x, $yt, $x, defined $jy ? $jy : $yb) };
for my $bu (values %BUS) { die "Bus $bu->{name} hat keine Breakouts\n" unless @{ $bu->{items} } }   # sonst fiele der ganze (verbundene) Bus still weg
for my $bu (sort { $a->{name} cmp $b->{name} } values %BUS) {
  next if $bu->{joined} || !@{ $bu->{items} };
  my ($seg, $it, @bb) = $busline->($bu, $bu->{jy}); my @all = @$it; my $nm = $bu->{name};
  if ($bu->{join}) {                   # U- bzw. Kamm-Bus: weitere Linien, unten waagrecht verbunden (Stuecke zwischen den Linien)
    for my $o (map { $BUS{$_} } @{ $bu->{join} }) {
      my ($seg2, $it2, @bb2) = $busline->($o, $bu->{jy}); push @all, @$it2; $nm .= "+$o->{name}"; $seg .= $seg2;
      @bb = ((sort { $a <=> $b } $bb[0], $bb2[0])[0], (sort { $a <=> $b } $bb[1], $bb2[1])[0], (sort { $b <=> $a } $bb[2], $bb2[2])[0], (sort { $b <=> $a } $bb[3], $bb2[3])[0]) }
    my @xs = sort { $a <=> $b } map { $BUS{$_}{x} } $bu->{name}, @{ $bu->{join} };
    $seg .= "(=" . join(' ', map { $H->($_) } $xs[ $_ - 1 ], $bu->{jy}, $xs[$_], $bu->{jy}) . ")" for 1 .. $#xs }
  my $att = join '', map { stub_of("$_->{id}.1") } @all;
  my %seen; my @ids = grep { !$seen{$_}++ } map { $p2n{$_}{outid} } map { @{ $_->{sigs} } } @all;
  $nextid++ while $usedid{$nextid}; $usedid{$nextid} = 1; my $bid = sprintf("%X", $nextid);
  $bussec .= "(C(\@$bid(?(G3)(\x893)(z" . $H->($uid++) . ")(Z" . join(' ', map { $H->($_) } $bb[0] - 0xCF, $bb[1] - 0x77, $bb[2] + 0x77, $bb[3] + 0x77) . ")$seg$att))(D " . join(' ', @ids) . "))";
  my %nmx = map { ($_->{outid} // '') => $_->{name} } @nets;
  printf "  Bus %s (Nr. %s): %d Breakouts, Signale %s\n", $nm, $bid, scalar @all, join(' ', map { $nmx{$_} // "N$_" } @ids);
}
# Die Netz-Eintraege enthalten die noch ausstehenden Simulationsereignisse: (A Zeit Art (Y Bauteil Pin)) hinter
# den Leitungsgruppen. Ereignisse fuer geloeschte Bauteile oder fuer Nummern, die jetzt ein neues Bauteil traegt,
# muessen weg - sonst schickt LogicWorks sie an das falsche Bauteil ("internal error in the simulator,
# Location = 7309", geprueft 2026-10-23: altes Clock-Ereignis landete auf einem neuen Port Out).
my $dropped = 0;
for ($netsec, $after) { s/\(A[0-9A-F]+ [0-9A-F]+\(Y([0-9A-F]+) [0-9A-F]+\)\)/($dev{$1} && !$dev{$1}{new}) ? $& : do { $dropped++; '' }/ge }
warn "  Hinweis: $dropped Simulationsereignis(se) geloeschter\/neu nummerierter Bauteile entfernt\n" if $dropped;
my $o = substr($raw, 0, $firstdev{start}) . $devsec . substr($raw, $firstdev{end}, $firstnet{start} - $firstdev{end}) . $netsec . $bussec . $after;
my $un = $m->{uidnode}; my $shift = 0;   # Zaehler steht vor den Bauteilen
die "Objekt-Zaehler liegt nicht vor den Bauteilen\n" unless $un->{end} <= $firstdev{start};
substr($o, $un->{start}, $un->{end} - $un->{start}) = "(}" . $H->($uid) . ")";
open my $oh, '>:raw', $out or die "$out: $!\n"; print $oh $o; close $oh;
printf "geschrieben: %s  (%d Bauteile, %d Netze, naechste Objekt-ID %s)\n", $out, scalar(grep { $dev{$_} } @order), $k, $H->($uid);
system($^X, "$FindBin::Bin/lw-check.pl", $out);

# Verbindungen muessen gezeichnet sein: blieb bei wire etwas nur per Namen verbunden, ist der Bau fehlgeschlagen
if (our $NICHT_GEZEICHNET) { warn "FEHLER: $NICHT_GEZEICHNET Netz(e) nur per Namen verbunden. Bauteile anders setzen (Abstand, \@x,y) und neu bauen.\n"; exit 1 }

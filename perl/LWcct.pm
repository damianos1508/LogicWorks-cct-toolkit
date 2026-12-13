package LWcct;
# Lesen und Schreiben von LogicWorks-4-Schaltungen (.cct / .clf)
# Format: binaersichere S-Ausdruecke. Zahlen hexadezimal. Strings (g<len> "text). Blobs (r<len> bytes).
# Siehe README.md fuer die Formatbeschreibung.
use strict; use warnings;
our $VERSION = '0.1';

# ---------------------------------------------------------------- Laden / Parsen
sub load {
  my ($file) = @_;
  open my $f, '<:raw', $file or die "Kann $file nicht oeffnen: $!\n";
  local $/; my $s = <$f>; close $f;
  return load_raw($s, $file);
}
sub load_raw {                                 # Modell aus Rohtext (z. B. nach einer Aenderung im Speicher)
  my ($s, $file) = @_; my $wo = $file // 'Eingabe';
  die "$wo: keine LogicWorks-Datei (beginnt nicht mit (F)\n" unless $s =~ /^\(F/;
  my $root = eval { parse($s) } or die "$wo: $@";
  my $m = { file => $file, raw => $s, root => $root };
  build_model($m);
  return $m;
}

sub parse {
  my ($s) = @_; my $L = length $s;
  my $root = { tag => 'ROOT', kids => [], start => 0, end => $L, atoms => '' };
  my $cur = $root; my $pos = 0;
  while ($pos < $L) {
    my $c = substr($s, $pos, 1);
    if ($c eq '(') {
      my $tag = substr($s, $pos + 1, 1);
      my $node = { tag => $tag, start => $pos, kids => [], atoms => '', parent => $cur };
      push @{ $cur->{kids} }, $node; $pos += 2;
      if ($tag eq 'r' && substr($s, $pos, 16) =~ /^([0-9A-F]+) /) {           # Binaerblock
        my $len = hex $1; $pos += length($1) + 1; $node->{blob} = [$pos, $len]; $pos += $len;
      } elsif ($tag eq "\x8B" && substr($s, $pos, 16) =~ /^([0-9A-F]+)"/) {   # Bibliothek (.clf): eingebettete Datei bzw. PROM-Daten
        my $len = hex $1; $pos += length($1) + 1; $node->{blob} = [$pos, $len]; $pos += $len;
      } elsif (substr($s, $pos, 16) =~ /^( ?)([0-9A-F]+) "/) {                # String mit Laenge
        my $len = hex $2; $pos += length($1) + length($2) + 2;
        $node->{str} = substr($s, $pos, $len); $pos += $len;
      }
      die "Laengenangabe reicht ueber das Dateiende (Byte $node->{start})\n" if $pos > $L;
      $cur = $node; next;
    }
    if ($c eq ')') {
      die "')' ohne passende '(' (Byte $pos)\n" if $cur == $root;
      $cur->{end} = $pos + 1; $cur = $cur->{parent}; $pos++;
      # Ende des ersten Datensatzes: Restbytes dahinter (in echten Bibliotheken alte Reste) nicht deuten, wie die Java-Bibliothek
      if ($cur == $root) { $root->{atoms} .= substr($s, $pos); last }
      next }
    $cur->{atoms} .= $c; $pos++;
  }
  die "Record '$cur->{tag}' nicht geschlossen (Byte $L)\n" unless $cur == $root;
  return $root;
}

# ---------------------------------------------------------------- Hilfen
sub kid  { my ($n, $t) = @_; return undef unless $n; for (@{ $n->{kids} }) { return $_ if $_->{tag} eq $t } undef }
sub kids { my ($n, $t) = @_; return () unless $n; grep { $_->{tag} eq $t } @{ $n->{kids} } }
sub at   { my $n = shift; return undef unless $n; my $a = $n->{atoms}; $a =~ s/^\s+|\s+$//g; $a }
sub hx   { my $v = shift; return 0 unless defined $v && length $v; $v =~ /^-/ ? -hex(substr($v, 1)) : hex($v) }
sub hxs  { my $v = shift; $v < 0 ? sprintf("-%X", -$v) : sprintf("%X", $v) }
sub walk { my ($n, $cb) = @_; $cb->($n); walk($_, $cb) for @{ $n->{kids} } }
sub raw  { my ($m, $n) = @_; substr($m->{raw}, $n->{start}, $n->{end} - $n->{start}) }
sub normkey { join ' ', split ' ', ($_[0] // '') }
# Werkzeuge schreiben immer eine neue Datei; gleich ist auch ./NAME, Ordner/../NAME oder andere Gross-/Kleinschreibung
sub nicht_ueberschreiben {
  my $out = shift; require Cwd; require File::Basename;
  my $abs = sub { my $d = Cwd::abs_path(File::Basename::dirname($_[0])) // return lc $_[0]; lc "$d/" . File::Basename::basename($_[0]) };
  die "Ausgabe darf nicht die Eingabe sein\n" if grep { defined && $abs->($_) eq $abs->($out) } @_ }

# ---------------------------------------------------------------- Modell
sub build_model {
  my $m = shift; my $root = $m->{root};
  $m->{types} = {};
  walk($root, sub {
    my $n = shift; return unless $n->{tag} eq '8';
    my $j = kid($n, 'j'); my $u = kid($n, 'U'); return unless $j && $u;
    my $key = normkey(at($u)); (my $name = $j->{str}) =~ s/\s+$//;
    my $t = { key => $key, name => $name, node => $n, pins => [] };
    my ($pl) = grep { $_->{tag} eq '9' } @{ $n->{kids} };
    if ($pl) {
      for my $p (kids($pl, '7')) {
        my $h = kid($p, 'h'); my $w = kid($p, 'W'); my ($x, $y) = map { hx($_) } split ' ', (at($w) // '0 0');
        my $io = kid($p, "\x88"); my $I = kid($p, 'I'); my $len = kid($p, "\x95");
        # Richtungscode: 0 Eingang, 1 Ausgang, 2 Tristate, 3 Quelle (Schalter/Keyboard), 7 Bus-Pin (Breakout), 8 Ground, 9 +5V
        my $code = defined $io ? at($io) : '0';
        push @{ $t->{pins} }, { name => ($h ? $h->{str} : '?'), x => $x, y => $y, io => $code,
          out => ($code =~ /^[12389]$/) ? 1 : 0,
          dir => (defined $I ? at($I) : 'R'), len => ($len ? hex(at($len)) : 0x8C), inv => ((kid($p, "G") && at(kid($p, "G")) eq "1") ? 1 : 0) };   # G1 = Inversionskreis (LOW-aktiv)
      }
    }
    my $c = kid($n, 'c'); my $r = $c ? kid($c, 'r') : undef;   # Symbolbild: Rahmen oben links unten rechts ab Byte 2
    if ($r && $r->{blob} && $r->{blob}[1] >= 10) { my ($l, $rt) = unpack 'x4 n x2 n', substr($m->{raw}, $r->{blob}[0], 10); $t->{mirw} = int((($rt - $l) * 14 + 69) / 70) * 70 }
    $m->{types}{$key} = $t;
  });
  my @circ;
  walk($root, sub {
    my $n = shift;
    my @d = grep { $_->{tag} eq '<' && kid($_, 'W') } @{ $n->{kids} }; return unless @d;
    my @nets = grep { $_->{tag} eq 'B' && kid($_, '@') } @{ $n->{kids} };
    my @buses = grep { $_->{tag} eq "C" && kid($_, "@") } @{ $n->{kids} };
    my $owner = 'top'; my $p = $n;
    while ($p = $p->{parent}) {
      if ($p->{tag} eq '8' && kid($p, 'j')) { $owner = 'type:' . normkey(at(kid($p, 'U'))); last }
      if ($p->{tag} eq '<' && kid($p, 'W')) { $owner = 'inst:' . at($p); $n->{instnode} = $p; last }
    }
    push @circ, make_circuit($m, $n, \@d, \@nets, $owner, \@buses);
  });
  $m->{circuits} = \@circ;
  ($m->{top}) = grep { $_->{owner} eq 'top' } @circ;
  unless ($m->{top}) {                         # oberste Ebene ohne Bauteile (z. B. leere Huelle mit Baustein-Typen)
    my $F = $root->{kids}[0]; my ($E) = $F ? grep { $_->{tag} eq 'E' } @{ $F->{kids} } : ();
    if ($E) { my $c = make_circuit($m, $E, [], [], 'top', []); push @circ, $c; $m->{top} = $c } }
  # Zaehler fuer Objekt-IDs "(}xxx)" der obersten Ebene
  walk($root, sub { my $n = shift; return if $m->{uidnode}; return unless $n->{tag} eq '}';
    my $p = $n; while ($p = $p->{parent}) { return if $p->{tag} eq '<' || $p->{tag} eq '8' } $m->{uidnode} = $n });
}

sub make_circuit {
  my ($m, $n, $d, $nets, $owner, $buses) = @_;
  my $c = { node => $n, owner => $owner, dev => {}, devorder => [], nets => [], pin2net => {}, buses => [], pin2bus => {}, m => $m };
  for my $dn (@$d) {
    my $id = at($dn); my $x = kid($dn, 'X'); my $w = kid($dn, 'W'); my $I = kid($dn, 'I');
    my ($px, $py) = map { hx($_) } split ' ', at($w);
    my $dev = { id => $id, node => $dn, type => normkey(at($x)), x => $px, y => $py,
                flags => (defined $I ? at($I) : ''), attrs => {} };
    for my $a (kids($dn, "\x83")) {
      my $g = kid($a, 'g'); my $aid = kid($a, "\x84"); my $G = kid($a, 'G');
      if ($aid) { $dev->{attrs}{ at($aid) } = $g ? $g->{str} : '' }
      elsif ($g && $G && at($G) eq '151106') { $dev->{name} = $g->{str} }
    }
    $dev->{tname} = $m->{types}{ $dev->{type} } ? $m->{types}{ $dev->{type} }{name} : "?$dev->{type}";
    $c->{dev}{$id} = $dev; push @{ $c->{devorder} }, $id;
  }
  for my $bn (@$nets) {
    my $at = kid($bn, '@'); my $bt = kid($bn, '`');
    my $net = { id => at($bn), node => $bn, atnode => $at, groups => [], pins => [], level => undef };
    if ($bt) { my @f = split ' ', at($bt); $net->{level} = $f[1] eq '0' ? 0 : $f[1] eq '1' ? 1 : undef if @f > 1 }
    for my $g (kids($at, '?')) {
      my $gr = { node => $g, pins => [] };
      for my $a (kids($g, "\x83")) { my $s = kid($a, 'g'); $gr->{name} = $s->{str} if $s }
      $net->{name} //= $gr->{name};
      for my $p (kids($g, '>')) {
        my ($dv, $pn) = split ' ', at(kid($p, 'Y')); my $T = kid($p, 'T'); my $e = kid($p, '=');
        my $pin = { dev => $dv, pin => hex($pn), node => $p, T => (defined $T ? at($T) : undef),
                    stub => ($e && kid($e, 'G') ? at(kid($e, 'G')) : ''), coords => [ map { hx($_) } split ' ', ($e ? at($e) : '') ] };
        for my $a (kids($p, "\x83")) { my $s = kid($a, 'g'); $pin->{label} = $s->{str} if $s }   # Pin-Beschriftung (bei Breakouts = Signalname)
        push @{ $gr->{pins} }, $pin; push @{ $net->{pins} }, $pin;
        $c->{pin2net}{"$dv." . hex($pn)} = $net;
      }
      push @{ $net->{groups} }, $gr;
    }
    push @{ $c->{nets} }, $net;
  }
  # Busse: (C(@id(?..(>(Ydev 1)..)..))(D netz-ids...)) - Linien zu den Bus-Pins der Breakouts, D = gebuendelte Netze
  my %netbyid = map { $_->{id} => $_ } @{ $c->{nets} };
  for my $bn (@{ $buses || [] }) {
    my $at = kid($bn, "@"); my $dl = kid($bn, "D");
    my $bus = { id => at($at), node => $bn, atnode => $at, pins => [], members => [ map { $netbyid{$_} // { id => $_, name => "?N$_" } } split " ", (at($dl) // "") ] };
    for my $g (kids($at, "?")) { for my $a (kids($g, "\x83")) { my $s = kid($a, "g"); $bus->{name} //= $s->{str} if $s }
      for my $p (kids($g, ">")) { my ($dv, $pn) = split " ", at(kid($p, "Y")); my $pin = { dev => $dv, pin => hex($pn), node => $p }; push @{ $bus->{pins} }, $pin; $c->{pin2bus}{"$dv." . hex($pn)} = $bus } }
    push @{ $c->{buses} }, $bus;
  }
  return $c;
}

# Typinfo und Pinnamen
sub type_of  { my ($m, $dev) = @_; $m->{types}{ $dev->{type} } }
# Gespiegelt (IA): x' = mirror_w(t) - x, mirror_w = Bildbreite x 14 aufs 70er-Raster aufgerundet (Breakout 0x8C).
# Geprueft an allen Pin-Stummeln des Korpus (LogicWorks-cct-toolkit, Cct.placement). Die alte Regel
# min+max+70 stimmt nur bei Pins auf beiden Seiten (Port Out: 490 statt 280) und bleibt nur Rueckfall ohne Bild.
sub mirror_w { my $t = shift; return $t->{mirw} if $t->{mirw}; my @xs = sort { $a <=> $b } map { $_->{x} } @{ $t->{pins} }; @xs ? $xs[0] + $xs[-1] + 70 : 0 }
sub pin_info { my ($m, $dev, $no) = @_; my $t = type_of($m, $dev); $t ? $t->{pins}[$no - 1] : undef }
sub pin_name { my ($m, $dev, $no) = @_; my $p = pin_info($m, $dev, $no); $p ? $p->{name} : "p$no" }
sub pin_no {                                   # Pin per Name oder Nummer
  my ($m, $dev, $ref) = @_; return $ref if $ref =~ /^\d+$/;
  my $t = type_of($m, $dev) or return undef;
  for my $i (0 .. $#{ $t->{pins} }) { return $i + 1 if $t->{pins}[$i]{name} eq $ref }
  for my $i (0 .. $#{ $t->{pins} }) { return $i + 1 if lc $t->{pins}[$i]{name} eq lc $ref }
  return undef;
}
sub dev_label { my ($dev) = @_; "#$dev->{id}" . ($dev->{name} ? "[$dev->{name}]" : '') }
sub find_dev {                                 # per Name oder #hexid
  my ($c, $ref) = @_;
  if ($ref =~ /^#([0-9A-Fa-f]+)$/) { return $c->{dev}{ uc $1 } }
  my @h = grep { ($_->{name} // '') eq $ref } values %{ $c->{dev} };
  return $h[0] if @h == 1;
  die "Bauteil '$ref' ist nicht eindeutig (" . scalar(@h) . " Treffer). Verwende #<id>.\n" if @h > 1;
  return $c->{dev}{ uc $ref } if $ref =~ /^[0-9A-Fa-f]+$/ && $c->{dev}{ uc $ref };
  return undef;
}
sub circuit_for_instance {                     # Unterschaltung zu einem Bauteil (Instanzkopie bevorzugt)
  my ($m, $dev) = @_;
  for my $c (@{ $m->{circuits} }) { return $c if $c->{owner} eq "inst:$dev->{id}" && $c->{node}{instnode} && $c->{node}{instnode} == $dev->{node} }
  for my $c (@{ $m->{circuits} }) { return $c if $c->{owner} eq "type:$dev->{type}" }
  return undef;
}

# Byte-Schablonen
sub str_tag  { my ($tag, $s) = @_; "($tag" . sprintf("%X", length $s) . " \"$s)" }
sub name_attr { my ($x, $y, $n) = @_; "(\x83(G151106)(\x821(^(\x917)(W" . hxs($x) . " " . hxs($y) . ")))" . str_tag('g', $n) . ")" }
sub stamp_attr { "(\x83(\x844F)(G5002)(gA \"3874889801))" }

1;

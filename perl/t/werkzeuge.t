# Tests der Perl-Werkzeuge, nur mit den Beispieldateien dieses Repos.  Aufruf: perl perl/t/werkzeuge.t (auch in mvn test)
use strict; use warnings; use Test::More; use FindBin; use File::Temp qw(tempdir); use lib "$FindBin::Bin/.."; use LWlib; use LWcct; use Cwd ();
my $P = "$FindBin::Bin/..";                       # perl/
my $R = "$P/../src/test/resources";
my $tmp = tempdir(CLEANUP => 1);
sub lw { my $cmd = join ' ', map { qq("$_") } $^X, @_; my $out = `$cmd 2>&1`; ($? >> 8, $out) }

my ($rc, $out) = lw("$P/lw-info.pl", "$R/Halbaddierer.cct");
is $rc, 0, 'lw-info laeuft';
like $out, qr/XOR-2\)\.OUT\s+#5\[sum\]/, 'lw-info: XOR-Ausgang haengt an Port sum';

($rc, $out) = lw("$P/lw-check.pl", "$R/Volladdierer.cct", '--all');
is $rc, 0, 'lw-check: Volladdierer ohne Befund' or diag $out;

for my $t (qw(halbaddierer volladdierer)) {
  ($rc, $out) = lw("$P/lw-test.pl", "$FindBin::Bin/$t.lwt", '--quiet');
  is $rc, 0, "lw-test $t.lwt" or diag $out;
}
# Teilbereich: nur Schritte 1..2 vergleichen; Fortschritt (LW_FORTSCHRITT_S = Abstand in Sekunden, nur fuer den Test)
{ local $ENV{LW_FORTSCHRITT_S} = 0;
  ($rc, $out) = lw("$P/lw-test.pl", "$FindBin::Bin/halbaddierer.lwt", '--schritte', '1-2');
  is $rc, 0, 'lw-test --schritte 1-2' or diag $out;
  like $out, qr{ERGEBNIS: 2/2 }, '... vergleicht nur 2 Schritte';
  unlike $out, qr/^\s+[03]\s/m, '... und zeigt nur diese';
  like $out, qr/lw-sim: t=\d+ von \d+ \(\d+ %\)/, 'lw-sim meldet Fortschritt' }
($rc, $out) = lw("$P/lw-test.pl", "$FindBin::Bin/halbaddierer.lwt", '--schritte', '2-9');
is $rc, 2, 'lw-test --schritte ueber das Ende: Fehler in der Testdatei' or diag $out;
($rc, $out) = lw("$P/lw-test.pl", "$FindBin::Bin/halbaddierer.lwt", '--schritte', '2-1');
like $out, qr/erlaubt ist VON <= BIS <= 3 /, 'lw-test --schritte VON > BIS: Meldung nennt den letzten Schritt';
($rc, $out) = lw("$P/lw-test.pl", "$FindBin::Bin/halbaddierer.lwt", '--schritte', '3-3');
like $out, qr{ERGEBNIS: 1/1 }, 'lw-test --schritte: nur der letzte Schritt';

# lw-build: XOR des Halbaddierers loeschen, neu setzen, verbinden und als Leitungen zeichnen
open my $h, '>', "$tmp/plan.txt" or die; print $h <<'PLAN'; close $h;
delete #2
gate X2 XOR-2 @70,-560
connect na #3.PIN1 X2.INA
connect nb #4.PIN1 X2.INB
connect ns X2.OUT #5.PIN1
wire alle
wire anbinden alle
PLAN
($rc, $out) = lw("$P/lw-build.pl", "$R/Halbaddierer.cct", "$tmp/plan.txt", "$tmp/neu.cct");
is $rc, 0, 'lw-build' or diag $out;
($rc, $out) = lw("$P/lw-test.pl", "$FindBin::Bin/halbaddierer.lwt", '--circuit', "$tmp/neu.cct", '--quiet');
is $rc, 0, 'umgebauter Halbaddierer rechnet richtig' or diag $out;

# lw-prom --new: PROM-Typ aus einer raw-hex-Datei (16 Worte = 4 Adressleitungen)
($rc, $out) = lw("$P/lw-prom.pl", "$R/Halbaddierer.cct", "$R/MULT_PROM.hex", 'MULT', "$tmp/prom.cct", '--new', '--outputs', 'P0 P1 P2 P3');
is $rc, 0, 'lw-prom --new' or diag $out;
($rc, $out) = lw("$P/lw-info.pl", "$tmp/prom.cct", '--types');
like $out, qr/MULT\b.*In3.*P3|MULT\b.*P3.*In3/s, 'PROM-Typ MULT mit In0..In3 und P0..P3';

# ohne --new braucht lw-prom eine Vorlage; es gibt keine eingebaute
($rc, $out) = lw("$P/lw-prom.pl", "$R/Halbaddierer.cct", "$R/MULT_PROM.hex", 'MULT', "$tmp/x.cct");
isnt $rc, 0, 'lw-prom ohne --new und ohne --template bricht ab';
like $out, qr/--template/, '... und nennt --template';

# Bibliotheken: LogicWorks-LIBS und der aktuelle Ordner, nichts Festes darueber hinaus
{ local $ENV{LW_LIBDIRS}; delete $ENV{LW_LIBDIRS};
  ($rc, $out) = lw('-I', $P, '-MLWlib', '-e', 'print join q(|), @LWlib::LIBDIRS');
  like $out, qr/LIBS\|\.$/, 'LW_LIBDIRS fehlt: LogicWorks-LIBS, dann aktueller Ordner'; }
{ local $ENV{LW_LIBDIRS} = 'D:/a;D:/b';
  ($rc, $out) = lw('-I', $P, '-MLWlib', '-e', 'print join q(|), @LWlib::LIBDIRS');
  like $out, qr/LIBS\|D:\/a\|D:\/b$/, 'LW_LIBDIRS mit ; getrennt'; }

# lw-clf schreibt nicht, solange LogicWorks laeuft (Test: als laufendes Programm gilt perl.exe), und legt keine Datei NUL an
{ my $alt = Cwd::getcwd(); chdir $tmp;
  local $ENV{LW_PROGRAMM} = 'perl.exe';
  my ($r, $o) = lw("$P/lw-clf.pl", q(set), "$tmp/gesperrt.clf", q(HalbAddierer), q(--from), "$R/Volladdierer.cct");
  isnt $r, 0, 'lw-clf: schreibt nicht, solange das Programm laeuft'; like $o, qr/laeuft/, '... mit Meldung';
  ok !-e "$tmp/NUL", '... und legt keine Datei NUL an'; chdir $alt }
# lw-clf: Bibliothek anlegen, dann an Ort und Stelle aendern - alte Fassung bleibt als .bak, keine Reste
{ local $ENV{LW_CLF_TROTZDEM} = 1; my $lib = "$tmp/test.clf";
  ($rc, $out) = lw("$P/lw-clf.pl", q(set), $lib, q(HalbAddierer), q(--from), "$R/Volladdierer.cct");
  is $rc, 0, q(lw-clf: neue Bibliothek) or diag $out;
  ok !-e "$lib.bak", q(... ohne .bak, weil es vorher keine gab);
  my $vorher = do { local $/; open my $h, q(<:raw), $lib or die; <$h> };
  ($rc, $out) = lw("$P/lw-clf.pl", q(set), $lib, q(HalbAddierer), q(--circuit), "$R/Halbaddierer.cct");
  is $rc, 0, q(lw-clf: Innenschaltung ersetzt) or diag $out;
  is do { local $/; open my $h, q(<:raw), "$lib.bak" or die "kein .bak\n"; <$h> }, $vorher, q(... alte Fassung als .bak);
  ($rc, $out) = lw("$P/lw-clf.pl", q(list), $lib);
  like $out, qr/HalbAddierer/, q(... Bibliothek lesbar);
  ok !glob("$tmp/*.tmp"), q(... keine Zwischendatei uebrig);
  ($rc, $out) = lw("$P/lw-clf.pl", q(extract), $lib, q(HalbAddierer), "$tmp/ex.cct");
  is $rc, 0, q(lw-clf extract) or diag $out;
  like +(lw("$P/lw-info.pl", "$tmp/ex.cct"))[1], qr/XOR-2/, q(... ausgepackte Unterschaltung lesbar);
  ($rc, $out) = lw("$P/lw-clf.pl", q(copy), $lib, q(--target), "$tmp/copy.clf");
  is $rc, 0, q(lw-clf copy) or diag $out;
  is slurp("$tmp/copy.clf"), slurp($lib), q(... byte-gleich); }

sub slurp { local $/; open my $h, '<:raw', shift or return ''; <$h> }
sub put { my ($f, $s) = @_; open my $h, '>', $f or die "$f: $!"; print $h $s; close $h; $f }
my $VA = "$FindBin::Bin/volladdierer.lwt"; my $HA = "$FindBin::Bin/halbaddierer.lwt";
sub passes { my ($lwt, $cct, $name) = @_; my ($rc, $out) = lw("$P/lw-test.pl", $lwt, '--circuit', $cct, '--quiet'); is $rc, 0, $name or diag $out }

# Fehler werden gefunden: Halbaddierer ohne XOR
put("$tmp/ohne_xor.txt", "delete #2\n");
lw("$P/lw-build.pl", "$R/Halbaddierer.cct", "$tmp/ohne_xor.txt", "$tmp/ohne_xor.cct");
is +(lw("$P/lw-check.pl", "$tmp/ohne_xor.cct"))[0], 1, 'lw-check meldet den offenen Port sum';
($rc, $out) = lw("$P/lw-offen.pl", "$tmp/ohne_xor.cct");
is $rc, 1, 'lw-offen meldet ihn auch'; like $out, qr/sum/, '... mit Namen';
is +(lw("$P/lw-offen.pl", "$R/Volladdierer.cct"))[0], 0, 'lw-offen: Volladdierer vollstaendig';
put("$tmp/falsch.txt", "disconnect #5.PIN1\nconnect s2 #1.OUT #5.PIN1\n");   # sum haengt am AND statt am XOR
lw("$P/lw-build.pl", "$R/Halbaddierer.cct", "$tmp/falsch.txt", "$tmp/falsch.cct");
is +(lw("$P/lw-test.pl", $HA, '--circuit', "$tmp/falsch.cct", '--quiet'))[0], 1, 'lw-test findet die falsche Verdrahtung';

# lw-funk: ohne "wire alle" sind die neuen Netze nur per Namen verbunden, mit wire nicht
(my $plan = slurp("$tmp/plan.txt")) =~ s/wire .*\n//g; put("$tmp/plan_ohne_wire.txt", $plan);
lw("$P/lw-build.pl", "$R/Halbaddierer.cct", "$tmp/plan_ohne_wire.txt", "$tmp/funk.cct");
like +(lw("$P/lw-funk.pl", "$tmp/funk.cct"))[1], qr/Summe: [1-9]\d* Netze per Namen/, 'lw-funk: Namensverbindungen ohne wire';
like +(lw("$P/lw-funk.pl", "$tmp/neu.cct"))[1], qr/Summe: 0 Netze per Namen/, 'lw-funk: keine mit wire alle';

# lw-sim direkt: Halbaddierer, a steigt bei 20, b faellt bei 40, eine Zeiteinheit je Gatter
($rc, $out) = lw("$P/lw-sim.pl", "$R/Halbaddierer.cct", q(--time), 60, q(--set), q(a=0@0,1@20), q(--set), q(b=1@0,0@40), q(--watch), '#3.PIN1,#4.PIN1,#5.PIN1,#6.PIN1', '--changes');
like $out, qr/^\s+21\s+1\s+1\s+0\s+1\s*$/m, 'lw-sim: bei t=21 sum=0, carry=1' or diag $out;
like $out, qr/^\s+41\s+1\s+0\s+1\s+0\s*$/m, 'lw-sim: bei t=41 sum=1, carry=0';

# lw-pfad und lw-ge am Volladdierer (XOR 10,5 + AND 5 + XOR ... bzw. 3 Stufen)
like +(lw("$P/lw-pfad.pl", "$R/Volladdierer.cct"))[1], qr/Laengster Pfad \(21 ns\) bis Ausgang sum/, 'lw-pfad: 21 ns bis sum';
like +(lw("$P/lw-pfad.pl", "$R/Volladdierer.cct", '--stages'))[1], qr/\(3 Stufen\)/, 'lw-pfad --stages: 3 Stufen';
like +(lw("$P/lw-ge.pl", "$R/Volladdierer.cct"))[1], qr/Summe\s+10\.5/, 'lw-ge: 2 XOR2 + 2 AND2 + OR2 = 10,5 GE';

# lw-baustein: Halbaddierer als Baustein HA, mit lw-build gesetzt; der Test rechnet durch das Innere
($rc, $out) = lw("$P/lw-baustein.pl", "$R/Halbaddierer.cct", "$R/Halbaddierer.cct", 'HA', "$tmp/ha_typ.cct", '--left', 'a b', '--right', 'sum carry');
is $rc, 0, 'lw-baustein' or diag $out;
put("$tmp/ha_setzen.txt", "delete #1 #2\ngate U1 HA a=x b=y sum=s carry=c\nconnect x #3.PIN1\nconnect y #4.PIN1\nconnect s #5.PIN1\nconnect c #6.PIN1\n");
($rc, $out) = lw("$P/lw-build.pl", "$tmp/ha_typ.cct", "$tmp/ha_setzen.txt", "$tmp/ha_baustein.cct");
is $rc, 0, '... mit lw-build gesetzt' or diag $out;
passes($HA, "$tmp/ha_baustein.cct", '... und rechnet richtig');

# lw-teil, lw-einsetzen, lw-busbau: Innenleben bzw. Zeichnung aendern, Funktion bleibt
lw("$P/lw-teil.pl", "$R/Volladdierer.cct", 'HalbAddierer', "$tmp/plan.txt", "$tmp/teil.cct");
passes($VA, "$tmp/teil.cct", 'lw-teil: Bauplan im Baustein, Volladdierer rechnet');
like +(lw("$P/lw-info.pl", "$tmp/teil.cct", '--all'))[1], qr/^\s+N\d+\s+ns\s/m, '... Netz ns aus dem Plan ist innen';
lw("$P/lw-einsetzen.pl", "$R/Volladdierer.cct", 'HalbAddierer', "$tmp/neu.cct", "$tmp/ein.cct");
passes($VA, "$tmp/ein.cct", 'lw-einsetzen: neue Innenschaltung, Volladdierer rechnet');
like +(lw("$P/lw-info.pl", "$tmp/ein.cct", '--all'))[1], qr/^\s+N\d+\s+ns\s/m, '... Innenschaltung ist die eingesetzte';
($rc, $out) = lw("$P/lw-busbau.pl", "$R/Volladdierer.cct", "$tmp/bus.cct", '--columns', 2);
is $rc, 0, 'lw-busbau' or diag $out;
passes($VA, "$tmp/bus.cct", '... Volladdierer rechnet');
like +(lw("$P/lw-info.pl", "$tmp/bus.cct"))[1], qr/Breakout/, '... mit Breakouts';

# lw-pegel: gespeicherte Pegel nach der Simulation
lw("$P/lw-pegel.pl", "$tmp/neu.cct", "$tmp/pegel.cct", qw(--time 30 --set a=1@0 --set b=0@0));
like +(lw("$P/lw-info.pl", "$tmp/pegel.cct"))[1], qr/\bns\b.*\[Pegel 1\]/, 'lw-pegel: sum-Netz mit Pegel 1 gespeichert';

# lw-delay: 3 Zeiteinheiten je Gatter, lw-sim beachtet das
($rc, $out) = lw("$P/lw-delay.pl", "$R/Halbaddierer.cct", "$tmp/delay.cct", qw(--type top --rule 3));
is $rc, 0, 'lw-delay' or diag $out;
like +(lw("$P/lw-sim.pl", "$tmp/delay.cct", qw(--time 20 --set a=1@0 --set b=0@0 --watch), q(#5.PIN1), q(--changes)))[1], qr/^\s+3\s+1\s*$/m, '... sum kommt bei t=3';

# lw-blatt und lw-svg
($rc, $out) = lw("$P/lw-blatt.pl", "$R/Volladdierer.cct", "$tmp/blatt.cct");
is $rc, 0, 'lw-blatt' or diag $out;
isnt slurp("$tmp/blatt.cct"), slurp("$R/Volladdierer.cct"), '... Blatt geaendert';
is +(lw("$P/lw-check.pl", "$tmp/blatt.cct", '--all'))[0], 0, '... Schaltung unveraendert gueltig';
($rc, $out) = lw("$P/lw-svg.pl", "$R/Volladdierer.cct", "$tmp/v.svg");
like $out, qr/8 Bauteile/, 'lw-svg'; like slurp("$tmp/v.svg"), qr/<svg/, '... schreibt SVG';

# PROM: lw-prom --new, gesetzt mit lw-build, von lw-sim gelesen; --replace brennt neuen Inhalt
# Adresse = a + 14 b (In1..In3 an b): 0 -> 0, 1 -> 0, 14 -> 6, 15 -> 9; ausgewertet P0 (S) und P1 (C)
put("$tmp/prom_setzen.txt", "delete #1 #2\ngate M1 MULT In0=x0 In1=x1 In2=x1 In3=x1 P0=y0 P1=y1\nconnect x0 #3.PIN1\nconnect x1 #4.PIN1\nconnect y0 #5.PIN1\nconnect y1 #6.PIN1\n");
($rc, $out) = lw("$P/lw-build.pl", "$tmp/prom.cct", "$tmp/prom_setzen.txt", "$tmp/prom_gesetzt.cct");
is $rc, 0, 'PROM mit lw-build gesetzt' or diag $out;
my $kopf = "schritt 20\nabtasten 15\neingang a a\neingang b b\nausgang S #5.PIN1\nausgang C #6.PIN1\n";
passes(put("$tmp/prom.lwt", "schaltung prom_gesetzt.cct\n$kopf" . "a=0 b=0 -> S=0 C=0\na=1 b=0 -> S=0 C=0\na=0 b=1 -> S=0 C=1\na=1 b=1 -> S=1 C=0\n"),
       "$tmp/prom_gesetzt.cct", 'lw-sim liest den PROM-Inhalt');
put("$tmp/invers.hex", join "\n", map { sprintf '%X', 15 - $_ } 0 .. 15);
($rc, $out) = lw("$P/lw-prom.pl", "$tmp/prom_gesetzt.cct", "$tmp/invers.hex", 'MULT', "$tmp/prom_neu.cct", '--replace');
is $rc, 0, 'lw-prom --replace' or diag $out;
passes(put("$tmp/prom2.lwt", "schaltung prom_neu.cct\n$kopf" . "a=0 b=0 -> S=1 C=1\na=1 b=0 -> S=0 C=1\na=0 b=1 -> S=1 C=0\na=1 b=1 -> S=0 C=0\n"),
       "$tmp/prom_neu.cct", '... neuer Inhalt wird gelesen');

# lw-build: Hex-Tastatur und Hex-Anzeige mit offenem Pin bringen LogicWorks beim Laden zum Absturz -> automatisch anschliessen
SKIP: { skip 'LogicWorks-Bibliotheken fehlen', 44 unless -d $LWlib::LIBDIRS[0];
put("$tmp/hex.txt", "delete alle\ngate KA Hex Keyboard Q0=k0 Q1=k1 Q2=k2 Q3=k3\ngate DS Hex Display D0=k0 D1=k1 D2=k2\n");
($rc, $out) = lw("$P/lw-build.pl", "$tmp/ha_typ.cct", "$tmp/hex.txt", "$tmp/hex.cct");
like $out, qr{Hex Keyboard wo/STB}, 'lw-build nimmt ohne STB-Anschluss das Hex Keyboard wo/STB' or diag $out;
unlike $out, qr/KA_STB/, '... und braucht keinen Stummel fuer STB';
like $out, qr/DS_D3 angeschlossen/, '... den offenen Anzeige-Eingang schliesst es an';
like +(lw("$P/lw-check.pl", "$tmp/hex.cct"))[1], qr/DS_D3/, '... der offene Eingang bleibt fuer lw-check sichtbar';
put("$tmp/hex_stb.txt", "delete alle\ngate KA Hex Keyboard Q0=k0 Q1=k1 Q2=k2 Q3=k3 STB=s\ngate DS Hex Display D0=k0 D1=k1 D2=k2 D3=s\n");
($rc, $out) = lw("$P/lw-build.pl", "$tmp/ha_typ.cct", "$tmp/hex_stb.txt", "$tmp/hex_stb.cct");
like +(lw("$P/lw-info.pl", "$tmp/hex_stb.cct"))[1], qr/KA\].*STB/, 'mit STB-Anschluss bleibt es das Hex Keyboard' or diag $out;
# Busse: ein Signal auf zwei Bussen ist eine zweite, gleichwertige Verbindung -> lw-check meldet es
put("$tmp/zwei_busse.txt", "delete alle\nbus A 3500\nbus B 7000\ngate S Binary Switch Q0=x \@0,0\ngate P Binary Probe D0=x \@10500,0\n"
  . "breakout A x \@0\nbreakout B x \@0 links\nwire alle\n");
($rc, $out) = lw("$P/lw-build.pl", "$P/Leer.cct", "$tmp/zwei_busse.txt", "$tmp/zwei_busse.cct");
is $rc, 0, 'Signal auf zwei Bussen gebaut' or diag $out;
($rc, $out) = lw("$P/lw-check.pl", "$tmp/zwei_busse.cct");
like $out, qr/BUS-DOPPELT Signal x .*Bus/, 'lw-check meldet ein Signal auf zwei Bussen' or diag $out;
# lw-clf list: auch die Bibliotheken von LogicWorks (Grundbausteine ohne Block), mit Pinnamen
($rc, $out) = lw("$P/lw-clf.pl", q(list), "$LWlib::LIBDIRS[0]/Simulation Logic.clf");
is $rc, 0, 'lw-clf list liest eine LogicWorks-Bibliothek' or diag $out;
like $out, qr{^D Flip Flop wo/SQ/\s.*Grundbaustein.*\bD CLK R/ Q$}m, '... mit Pinnamen';
($rc, $out) = lw("$P/lw-clf.pl", q(list));
is $rc, 0, 'lw-clf list ohne Bibliothek: alle Bibliotheken' or diag $out;
like $out, qr{^NOT\s.*\bINA OUT$}m, '... mit den Gattern';
like $out, qr{^Hex Keyboard wo/STB\s.*\bQ0 Q1 Q2 Q3$}m, '... und den Ein-/Ausgabe-Bausteinen';
like +(lw("$P/lw-clf.pl", q(extract), "$LWlib::LIBDIRS[0]/Simulation Gates.clf", q(NOT), "$tmp/not.bin"))[1], qr/Grundbaustein/, 'extract eines Grundbausteins: klare Meldung';
# Baustein (Unterschaltung) aus einer eigenen Bibliothek: library + gate, mit dem Symbol aus der Bibliothek
lw("$P/lw-clf.pl", q(set), "$tmp/eigene.clf", q(HalbAddierer), q(--from), "$R/Volladdierer.cct");
put("$tmp/eigen.txt", "library $tmp/eigene.clf\ngate SA Binary Switch Q0=a\ngate SB Binary Switch Q0=b\ngate H HalbAddierer a=a b=b sum=s carry=c\n"
  . "gate PS Binary Probe D0=s\ngate PC Binary Probe D0=c\nanordnen \@0,0\nwire alle\n");
($rc, $out) = lw("$P/lw-build.pl", "$P/Leer.cct", "$tmp/eigen.txt", "$tmp/eigen.cct");
is $rc, 0, 'lw-build setzt einen Baustein aus einer eigenen Bibliothek' or diag $out;
put("$tmp/eigen.lwt", "schaltung eigen.cct\nschritt 20\neingang A SA\neingang B SB\nausgang S PS.D0\nausgang C PC.D0\n"
  . "A=0 B=0 -> S=0 C=0\nA=0 B=1 -> S=1 C=0\nA=1 B=0 -> S=1 C=0\nA=1 B=1 -> S=0 C=1\n");
passes("$tmp/eigen.lwt", "$tmp/eigen.cct", '... und er rechnet');
{ my $m = eval { LWcct::load("$tmp/eigen.cct") }; my ($t) = grep { $_->{name} eq 'HalbAddierer' } values %{ $m ? $m->{types} : {} };
  my $l = LWlib::load_lib("$tmp/eigene.clf"); my $ln = $l->{types}{HalbAddierer};
  my $pict = sub { my ($raw, $n) = @_; my $c = LWcct::kid($n, 'c') or return ''; substr($raw, $c->{start}, $c->{end} - $c->{start}) };
  ok $t && $pict->($m->{raw}, $t->{node}) eq $pict->($l->{raw}, $ln), '... mit dem Symbol aus der Bibliothek' }
# eigene Positionen @x,y abseits des Rasters: lw-build setzt das Bauteil so, dass seine Pins im 70er-Raster liegen
put("$tmp/raster.txt", "gate SA Binary Switch Q0=a \@0,0\ngate SB Binary Switch Q0=b \@0,1400\ngate G OR-2 INA=a INB=b OUT=y \@12000,30\n"
  . "gate V +5V +5V=v \@3705,2210\ngate G2 AND-2 INA=y INB=v OUT=z \@15000,0\ngate P Binary Probe D0=z \@20000,0\nwire alle\n");
($rc, $out) = lw("$P/lw-build.pl", "$P/Leer.cct", "$tmp/raster.txt", "$tmp/raster.cct");
unlike $out, qr/nicht im 70er-Raster/, 'lw-build: Pins von Bauteilen an eigenen Positionen liegen im Raster' or diag $out;
like +(lw("$P/lw-funk.pl", "$tmp/raster.cct"))[1], qr/Summe: 0 Netze per Namen/, '... und alle Netze sind gezeichnet';
# anordnen bei langen Ketten: alles bleibt in -32768..32767 (LogicWorks speichert 16 Bit) und wird gezeichnet
put("$tmp/kette.txt", "gate S Binary Switch Q0=k0\n" . join('', map { "gate N$_ NOT INA=k$_ OUT=k" . ($_ + 1) . "\n" } 0 .. 39)
  . "gate P Binary Probe D0=k40\nanordnen \@0,0\nwire alle\n");
($rc, $out) = lw("$P/lw-build.pl", "$P/Leer.cct", "$tmp/kette.txt", "$tmp/kette.cct");
is $rc, 0, 'lange Kette angeordnet' or diag $out;
unlike $out, qr/KOORDINATE/, '... innerhalb der 16-Bit-Koordinaten' or diag $out;
like +(lw("$P/lw-funk.pl", "$tmp/kette.cct"))[1], qr/Summe: 0 Netze per Namen/, '... und alles gezeichnet';
($rc, $out) = lw("$P/lw-busbau.pl", "$tmp/kette.cct", "$tmp/kette_bus.cct", q(--columns), 1);
isnt $rc, 0, q(lw-busbau: zu hoch fuer LogicWorks -> Fehler statt Datei); like $out, qr/mehr Spalten/, q(... mit Rat);
# lw-busbau: +5V und Ground kommen nicht auf den Bus, sondern als eigenes Symbol mit kurzer Leitung an den Pin
put("$tmp/pwr.txt", "gate SA Binary Switch Q0=a\ngate V +5V +5V=v\ngate G1 AND-2 INA=a INB=v OUT=y\ngate GN Ground Ground=g\n"
  . "gate G2 OR-2 INA=y INB=g OUT=z\ngate P Binary Probe D0=z\nanordnen \@0,0\nwire alle\n");
lw("$P/lw-build.pl", "$P/Leer.cct", "$tmp/pwr.txt", "$tmp/pwr.cct");
($rc, $out) = lw("$P/lw-busbau.pl", "$tmp/pwr.cct", "$tmp/pwr_bus.cct", '--columns', 2);
is $rc, 0, 'lw-busbau mit +5V und Ground' or diag $out;
unlike slurp("$tmp/pwr_bus.cct.plan.txt"), qr/^breakout \S+ .*\b[vg]\b/m, '... ihre Netze kommen nicht auf den Bus';
like +(lw("$P/lw-funk.pl", "$tmp/pwr_bus.cct"))[1], qr/Summe: 0 Netze per Namen/, '... alles gezeichnet';
put("$tmp/pwr.lwt", "schaltung pwr_bus.cct\nschritt 20\neingang A SA\nausgang Z P.D0\nA=0 -> Z=0\nA=1 -> Z=1\n");
passes("$tmp/pwr.lwt", "$tmp/pwr_bus.cct", '... und rechnet wie vorher');
# lw-busbau: erste Spalte nur mit Quellen (keine Pins nach links) -> erste Buslinie ohne Breakout; der Bus muss trotzdem entstehen
($rc, $out) = lw("$P/lw-busbau.pl", "$tmp/pwr.cct", "$tmp/pwr_ord.cct", '--columns', 3, '--order', 'SA/G1/G2');
is $rc, 0, 'lw-busbau --order mit Quellen-Spalte' or diag $out;
unlike +(lw("$P/lw-check.pl", "$tmp/pwr_ord.cct"))[1], qr/Breakout\)\.Bus/, '... alle Breakouts haengen am Bus';
# lw-build: eine Buslinie ohne Breakout ist ein Fehler im Bauplan, nie still weglassen
put("$tmp/leerbus.txt", "bus A 0\nbus B 3500\ngate S Binary Switch Q0=x \@700,0\ngate P Binary Probe D0=x \@7000,0\nbreakout B x \@0\nbreakout B x \@700 links\nbusjoin A B 1400\nwire alle\n");
($rc, $out) = lw("$P/lw-build.pl", "$P/Leer.cct", "$tmp/leerbus.txt", "$tmp/leerbus.cct");
isnt $rc, 0, 'lw-build: Bus ohne Breakout -> Fehler'; like $out, qr/Bus A hat keine Breakouts/, '... mit Meldung';
# anordnen: Port Out steht rechts, sein Pin muss zum Signal (nach links) zeigen - sonst findet wire keinen Weg
put("$tmp/po.txt", "gate D Port In PIN1=d\ngate CLK Port In PIN1=clk\ngate V +5V +5V=v\ngate F D Flip Flop wo/SQ/ D=d CLK=clk R/=v Q=q\ngate Q Port Out PIN1=q\nanordnen \@0,0\nwire alle\n");
($rc, $out) = lw("$P/lw-build.pl", "$P/Leer.cct", "$tmp/po.txt", "$tmp/po.cct");
is $rc, 0, 'anordnen mit Port Out: alles gezeichnet' or diag $out;
# falscher Pin-Name: die Meldung zaehlt die gueltigen Pins auf
put("$tmp/gnd.txt", "gate G Ground GND=x\n");
($rc, $out) = lw("$P/lw-build.pl", "$P/Leer.cct", "$tmp/gnd.txt", "$tmp/gnd.cct");
like $out, qr/Pin GND an Ground unbekannt, Pins: Ground\b/, 'lw-build: unbekannter Pin nennt die gueltigen';
# Beispiel Baustein (AGENTS.md): Innenschaltung -> Bus -> Baustein -> Testschaltung -> Bus -> Blatt -> Pegel -> Test
{ my $B = "$FindBin::Bin"; my @run = (
    [ "$P/lw-build.pl", "$P/Leer.cct", "$B/reg8_innen.txt", "$tmp/r8_roh.cct" ],
    [ "$P/lw-busbau.pl", "$tmp/r8_roh.cct", "$tmp/r8_innen.cct", '--columns', 2 ],
    [ "$P/lw-baustein.pl", "$P/Leer.cct", "$tmp/r8_innen.cct", 'REG8', "$tmp/r8_typ.cct", '--left', 'LADEN LESEN CLK CLR', '--bidir', 'D7 D6 D5 D4 D3 D2 D1 D0' ],
    [ "$P/lw-build.pl", "$tmp/r8_typ.cct", "$B/reg8_test.txt", "$tmp/r8_troh.cct" ],
    [ "$P/lw-busbau.pl", "$tmp/r8_troh.cct", "$tmp/r8_tbus.cct", '--columns', 2 ],
    [ "$P/lw-blatt.pl", "$tmp/r8_tbus.cct", "$tmp/r8_tblatt.cct" ],
    [ "$P/lw-pegel.pl", "$tmp/r8_tblatt.cct", "$tmp/Reg8_Test.cct", '--time', 20, '--set', 'CLR=1@0,0@10' ],
    [ "$P/lw-test.pl", "$B/reg8.lwt", '--circuit', "$tmp/Reg8_Test.cct", '--quiet' ],
    [ "$P/lw-funk.pl", "$tmp/Reg8_Test.cct", '--inst' ] );
  my $bad = ''; for my $r (@run) { ($rc, $out) = lw(@$r); if ($rc) { $bad = "$r->[0]: $out"; last } }
  is $bad, '', 'Beispiel REG8: alle Schritte ohne Fehler';
  like $out, qr/0 Netze per Namen verbunden, 0 nicht zusammenhaengend/, '... alles als Leitung gezeichnet' }
# lw-pegel mit Baustein: Pegel der obersten Ebene landen dort, nicht in den gleich nummerierten Netzen des Bausteins
put("$tmp/sp_innen.txt", "gate D Port In PIN1=d \@0,0\ngate CLK Port In PIN1=clk \@0,700\ngate V +5V +5V=v \@700,1400\n"
  . "gate F D Flip Flop wo/SQ/ D=d CLK=clk R/=v Q=q \@1400,0\ngate Q Port Out PIN1=q \@3500,0\nwire alle\n");
lw("$P/lw-build.pl", "$P/Leer.cct", "$tmp/sp_innen.txt", "$tmp/sp_innen.cct");
lw("$P/lw-baustein.pl", "$P/Leer.cct", "$tmp/sp_innen.cct", 'SPEICHER', "$tmp/sp_typ.cct");
put("$tmp/sp_top.txt", "gate SD Binary Switch Q0=sd\ngate SC Binary Switch Q0=sc\ngate U SPEICHER D=sd CLK=sc Q=sq\ngate P Binary Probe D0=sq\nanordnen \@0,0\nwire alle\n");
lw("$P/lw-build.pl", "$tmp/sp_typ.cct", "$tmp/sp_top.txt", "$tmp/sp_top.cct");
($rc, $out) = lw("$P/lw-pegel.pl", "$tmp/sp_top.cct", "$tmp/sp_pegel.cct", qw(--time 30 --set SD=0@0 --set SC=0@0,1@10,0@20));
is $rc, 0, 'lw-pegel mit Baustein' or diag $out;
{ my $lv = sub { my $m = LWcct::load(shift); my %lv;
    for my $c (@{ $m->{circuits} }) { $lv{"$c->{owner}:" . ($_->{name} // "N$_->{id}")} = $_->{level} // 'X' for @{ $c->{nets} } } \%lv };
  my ($vor, $nach) = ($lv->("$tmp/sp_top.cct"), $lv->("$tmp/sp_pegel.cct"));
  is $nach->{'top:sq'}, 0, '... Ausgang der obersten Ebene hat Pegel 0';
  is_deeply { map { ($_ => $nach->{$_}) } grep { !/^top:/ } keys %$nach }, { map { ($_ => $vor->{$_}) } grep { !/^top:/ } keys %$vor }, '... Netze im Baustein unveraendert' }
# lw-funk: ein Pin, der nur per Namen an einem Bus-Signal haengt (keine Leitung zu einem Breakout), ist "Funk"
put("$tmp/busfunk.txt", "bus A 3500\ngate S Binary Switch Q0=x \@0,0\ngate P Binary Probe D0=x \@7000,0\nbreakout A x \@0\n");
lw("$P/lw-build.pl", "$P/Leer.cct", "$tmp/busfunk.txt", "$tmp/busfunk.cct");
like +(lw("$P/lw-funk.pl", "$tmp/busfunk.cct"))[1], qr/PER NAMEN.*\bx\b/, 'lw-funk: Pin ohne Leitung zum Bus ist per Namen verbunden';
# lw-build: findet wire keinen Weg (hier zwei Gatter uebereinander), ist das ein Fehler - nie still per Namen verbinden
put("$tmp/block.txt", "gate S Binary Switch Q0=a \@0,0\ngate N1 NOT INA=a OUT=b \@2100,0\ngate N2 NOT INA=c OUT=d \@2100,0\n"
  . "gate S2 Binary Switch Q0=c \@0,1400\ngate P Binary Probe D0=b \@4200,0\ngate P2 Binary Probe D0=d \@4200,1400\nwire alle\n");
($rc, $out) = lw("$P/lw-build.pl", "$P/Leer.cct", "$tmp/block.txt", "$tmp/block.cct");
isnt $rc, 0, 'lw-build: nicht zeichenbare Verbindung -> Exit-Code ungleich 0';
like $out, qr/FEHLER.*nur per Namen/, '... mit klarer Meldung';
# von Grund auf: 4-Bit-Addierer aus perl/Leer.cct, verdrahtet, alle 512 Faelle
($rc, $out) = lw("$P/lw-build.pl", "$P/Leer.cct", "$FindBin::Bin/addierer4.txt", "$tmp/Addierer4.cct");
is $rc, 0, 'Addierer4 aus Leer.cct gebaut' or diag $out;
like +(lw("$P/lw-funk.pl", "$tmp/Addierer4.cct"))[1], qr/Summe: 0 Netze per Namen/, '... alles als Leitungen';
passes("$FindBin::Bin/addierer4.lwt", "$tmp/Addierer4.cct", '... rechnet alle 512 Faelle richtig');
}

# PowerShell-Skripte: Syntax; lw-open-check meldet eine fehlende Datei als FEHLER, ohne LogicWorks zu starten
SKIP: { my $ps = `powershell -NoProfile -Command "1" 2>&1`; skip 'keine PowerShell', 4 unless ($ps // '') =~ /^1/;
  for my $f (qw(lw-shot.ps1 lw-click.ps1 lw-open-check.ps1)) {
    (my $w = "$P/$f") =~ s{^/([a-z])/}{$1:/}i;
    my (undef, $e) = lw_ps($w); is $e =~ s/\s+//gr, q(0), "$f: Syntax ok"; }
  (my $oc = "$P/lw-open-check.ps1") =~ s{^/([a-z])/}{$1:/}i;
  like `powershell -NoProfile -ExecutionPolicy Bypass -File "$oc" -File "C:/gibt/es/nicht.cct" 2>&1`, qr/^FEHLER .*nicht gefunden/m,
    'lw-open-check: fehlende Datei ist FEHLER'; }
# Syntaxpruefung ueber eine eigene .ps1, damit keine Shell die $-Zeichen anfasst
sub lw_ps { my $chk = put("$tmp/syntax.ps1", q{param($f) $e = $null; [void][System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$null, [ref]$e); $e.Count});
  my $o = `powershell -NoProfile -ExecutionPolicy Bypass -File "$chk" "$_[0]" 2>&1`; ($?, $o) }

# Leitungsenden neben dem Pin: lw-check laesst sie von lwcct.jar pruefen (lw-sim merkt so etwas nicht, LogicWorks schon)
{ local $ENV{LWCCT_JAR} = "$tmp/fehlt.jar";
  ($rc, $out) = lw("$P/lw-check.pl", "$R/Volladdierer.cct");
  is $rc, 0, 'lw-check ohne lwcct.jar: kein Fehler';
  like $out, qr/Leitungsenden NICHT geprueft.*mvn -q package/, '... aber deutlicher Hinweis, was fehlt' or diag $out }
SKIP: { skip 'target/lwcct.jar fehlt', 3 unless -e "$P/../target/lwcct.jar";
  ($rc, $out) = lw("$P/lw-check.pl", "$R/Volladdierer_Port_versetzt.cct");
  is $rc, 1, 'lw-check: Leitung neben dem Pin ist ein Befund';
  like $out, qr/\[b\] Port In Pin PIN1: -1190,-490 statt -1400,-490/, '... auch in der Innenschaltung, mit Stelle' or diag $out;
  like +(lw("$P/lw-check.pl", "$R/Volladdierer.cct"))[1], qr/Leitungsenden am Pin: ok/, '... und sauber ohne Befund' }

# Kaputte Dateien: Fehler mit Meldung statt eines leeren Modells, das lw-check als "ohne Befund" durchwinkt
{ my $ha = slurp("$R/Halbaddierer.cct");
  for ([leer => ''], [muell => "Muell\0kein cct"], [abgeschnitten => substr($ha, 0, 300)], [ueberlang => qq{(F(gFFFF "x))}]) {
    my ($n, $s) = @$_; open my $h, '>:raw', "$tmp/$n.cct" or die; print $h $s; close $h;
    ($rc, $out) = lw("$P/lw-check.pl", "$tmp/$n.cct");
    isnt $rc, 0, "lw-check $n.cct: Fehler";
    like $out, qr/keine LogicWorks-Datei|nicht geschlossen|Dateiende/, "... mit Meldung" or diag $out }
  # Restbytes hinter dem Datensatz (so in echten Bibliotheken) gehoeren nicht zum Modell, wie in der Java-Bibliothek
  my @typen = map { join ',', sort keys %{ LWcct::load_raw($_, 'x')->{types} } } $ha, $ha . qq{000)(g9 "961438326))(8(jA "Altlast   )(U99 99)))};
  is $typen[1], $typen[0], 'Restbytes nach dem Datensatz (mit Typ darin) kommen nicht ins Modell' }

# Ausgabe = Eingabe (auch als ./NAME geschrieben): kein Werkzeug ueberschreibt seine Eingabe
{ my $in = put("$tmp/ein.cct", slurp("$R/Halbaddierer.cct")); (my $same = $in) =~ s{/([^/]+)$}{/./$1};
  for my $c (["lw-build.pl", $in, "$FindBin::Bin/reg8_innen.txt", $same], ["lw-blatt.pl", $in, $same], ["lw-delay.pl", $in, $same, '--type', 'XOR-2'],
             ["lw-pegel.pl", $in, $same, '--time', 10], ["lw-prom.pl", $in, "$R/MULT_PROM.hex", 'P', $same],
             ["lw-baustein.pl", $in, "$R/Volladdierer.cct", 'VA', $same], ["lw-einsetzen.pl", $in, 'VA', "$R/Volladdierer.cct", $same]) {
    ($rc, $out) = lw("$P/$c->[0]", @$c[1 .. $#$c]);
    like $out, qr/Ausgabe darf nicht die Eingabe sein/, "$c->[0]: Ausgabe = Eingabe abgelehnt" or diag $out }
  is slurp($in), slurp("$R/Halbaddierer.cct"), '... und die Eingabe ist unveraendert' }

done_testing;

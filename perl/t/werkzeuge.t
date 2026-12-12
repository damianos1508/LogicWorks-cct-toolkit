# Tests der Perl-Werkzeuge, nur mit den Beispieldateien dieses Repos.  Aufruf: perl perl/t/werkzeuge.t (auch in mvn test)
use strict; use warnings; use Test::More; use FindBin; use File::Temp qw(tempdir); use lib "$FindBin::Bin/.."; use LWlib;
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
SKIP: { skip 'LogicWorks-Bibliotheken fehlen', 16 unless -d $LWlib::LIBDIRS[0];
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

done_testing;

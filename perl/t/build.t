# lw-build: Bauplan anwenden, Fehler im Bauplan melden, Leitungen und Busse zeichnen.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use Hilfe;
use LWcct;
use LWdrawing;
use Test::More;

subtest 'XOR des Halbaddierers ersetzen' => sub {
  my ($rc, $out) = build('neu', $HA, '#Achtung: Kommentar', 'delete #2', 'gate X2 XOR-2 @70,-560   # Kommentar',
    'connect na #3.PIN1 X2.INA', 'connect nb #4.PIN1 X2.INB', 'connect ns X2.OUT #5.PIN1', 'wire alle', 'wire anbinden alle');
  is $rc, 0, 'lw-build' or diag $out;
  passes("$TESTS/halbaddierer.lwt", "$TMP/neu.cct", 'rechnet richtig');
  all_drawn("$TMP/neu.cct", 'alles gezeichnet');
};

subtest 'Fehler im Bauplan nennen die Zeile' => sub {
  my @faelle = (
    [ 'gibtsnicht',                       qr/unbekannter Befehl 'gibtsnicht'/ ],
    [ 'rename a',                         qr/rename ALT NEU/ ],
    [ 'gate G NAND-2 INA=a INB',          qr/PIN=NETZ statt 'INB'/ ],
    [ 'place G XOR-2 @10,x',              qr/'x' ist keine ganze Zahl/ ],
    [ 'place G XOR-2 @10',                qr/erwarte \@x,y/ ],
    [ 'connect a #2.INC',                 qr/Pin INC an #2 \(XOR-2\) unbekannt, Pins: INA INB OUT/ ],
    [ 'delete Z9',                        qr/Bauteil 'Z9' nicht gefunden/ ],
    [ 'breakout B a,b @0',                qr/Bus 'B' unbekannt/ ],
    [ 'bus B 0; bus C 700; busjoin B B 9', qr/Bus B ist schon verbunden/ ],
    [ 'library fehlt.clf',                qr/Bibliothek fehlt\.clf nicht gefunden/ ],
  );
  for my $fall (@faelle) {
    my ($zeilen, $meldung) = @$fall;
    my @zeilen = split /; /, $zeilen;
    fails(qr/Bauplan Zeile ${\ scalar @zeilen}: .*$meldung/, $zeilen, build('fehler', $HA, @zeilen));
    ok !-e "$TMP/fehler.cct", '... keine Ausgabedatei';
  }
};

subtest 'mit den Bibliotheken von LogicWorks' => sub {
  plan skip_all => 'LogicWorks-Bibliotheken fehlen' unless has_libraries();

  # Hex-Tastatur und Hex-Anzeige mit offenem Pin bringen LogicWorks beim Laden zum Absturz
  subtest 'offene Pins werden angeschlossen' => sub {
    my ($rc, $out) = build('hex', undef, 'gate KA Hex Keyboard Q0=k0 Q1=k1 Q2=k2 Q3=k3', 'gate DS Hex Display D0=k0 D1=k1 D2=k2');
    like $out, qr{Hex Keyboard wo/STB}, 'ohne STB-Anschluss: Hex Keyboard wo/STB';
    unlike $out, qr/KA_STB/, '... braucht keinen Stummel fuer STB';
    like $out, qr/DS_D3 angeschlossen/, 'offener Eingang der Anzeige';
    like output('lw-check.pl', "$TMP/hex.cct"), qr/DS_D3/, '... bleibt fuer lw-check sichtbar';
    build('hex_stb', undef, 'gate KA Hex Keyboard Q0=k0 Q1=k1 Q2=k2 Q3=k3 STB=s', 'gate DS Hex Display D0=k0 D1=k1 D2=k2 D3=s');
    like output('lw-info.pl', "$TMP/hex_stb.cct"), qr/KA\].*STB/, 'mit STB-Anschluss bleibt es das Hex Keyboard';
  };

  subtest 'Koordinaten abseits des Rasters' => sub {
    build('raster', undef, 'gate SA Binary Switch Q0=a @0,0', 'gate SB Binary Switch Q0=b @0,1400',
      'gate G OR-2 INA=a INB=b OUT=y @12000,30', 'gate V +5V +5V=v @3705,2210',
      'gate G2 AND-2 INA=y INB=v OUT=z @15000,0', 'gate P Binary Probe D0=z @20000,0', 'wire alle');
    all_drawn("$TMP/raster.cct", 'Pins liegen im Raster, alle Netze gezeichnet');
  };

  # LogicWorks speichert Koordinaten mit 16 Bit
  subtest 'anordnen: lange Kette' => sub {
    my ($rc, $out) = build('kette', undef, 'gate S Binary Switch Q0=k0',
      (map { "gate N$_ NOT INA=k$_ OUT=k" . ($_ + 1) } 0 .. 39), 'gate P Binary Probe D0=k40', 'anordnen @0,0', 'wire alle');
    is $rc, 0, 'gebaut' or diag $out;
    unlike $out, qr/KOORDINATE/, 'innerhalb der 16-Bit-Koordinaten';
    all_drawn("$TMP/kette.cct", 'alles gezeichnet');
  };

  # Port Out steht rechts, sein Pin muss zum Signal (nach links) zeigen
  subtest 'anordnen: Port Out' => sub {
    my ($rc, $out) = build('port_out', undef, 'gate D Port In PIN1=d', 'gate CLK Port In PIN1=clk', 'gate V +5V +5V=v',
      'gate F D Flip Flop wo/SQ/ D=d CLK=clk R/=v Q=q', 'gate Q Port Out PIN1=q', 'anordnen @0,0', 'wire alle');
    is $rc, 0, 'alles gezeichnet' or diag $out;
  };

  # Der Koerper einer Binary Probe liegt ueber ihrem Pin; die gerade Verbindung a wuerde durch ihn laufen
  subtest 'Leitungen laufen um Bauteile mit Pin unten herum' => sub {
    build('probe', undef, 'gate S Binary Switch Q0=a @0,0', 'gate S2 Binary Switch Q0=b @0,1400',
      'gate P Binary Probe D0=b @1400,-70', 'gate N NOT INA=a OUT=c @2800,0', 'wire alle');
    my $m       = LWcct::load("$TMP/probe.cct");
    my ($probe) = grep { $_->{name} eq 'P' } LWcct::devices($m->{top});
    my ($net)   = grep { $_->{name} eq 'a' } @{ $m->{top}{nets} };
    my @middle  = ($probe->{x} + 140, $probe->{y} + 140);
    ok $net, 'Netz a ist da';
    for my $wire (LWcct::segments(LWcct::raw($m, $net->{node}))) {
      my ($x1, $y1, $x2, $y2) = @$wire;
      my $hits = $y1 == $y2 && abs($y1 - $middle[1]) < 140 && $x1 < $middle[0] && $x2 > $middle[0];
      ok !$hits, "Leitung $x1,$y1 - $x2,$y2 geht nicht durch die Anzeige";
    }
    all_drawn("$TMP/probe.cct", 'alles gezeichnet');
  };

  # Zwei Gatter uebereinander: wire findet keinen Weg. Nie still per Namen verbinden.
  subtest 'nicht zeichenbare Verbindung ist ein Fehler' => sub {
    fails(qr/FEHLER.*nur per Namen/, 'Gatter uebereinander', build('block', undef, 'gate S Binary Switch Q0=a @0,0',
      'gate N1 NOT INA=a OUT=b @2100,0', 'gate N2 NOT INA=c OUT=d @2100,0', 'gate S2 Binary Switch Q0=c @0,1400',
      'gate P Binary Probe D0=b @4200,0', 'gate P2 Binary Probe D0=d @4200,1400', 'wire alle'));
  };

  subtest 'Busse' => sub {
    my ($rc) = build('zwei_busse', undef, 'bus A 3500', 'bus B 7000', 'gate S Binary Switch Q0=x @0,0',
      'gate P Binary Probe D0=x @10500,0', 'breakout A x @0', 'breakout B x @0 links', 'wire alle');
    is $rc, 0, 'Signal auf zwei Bussen gebaut';
    like output('lw-check.pl', "$TMP/zwei_busse.cct"), qr/BUS-DOPPELT Signal x .*Bus/, '... lw-check meldet es';

    fails(qr/Bus A hat keine Breakouts/, 'Linie ohne Breakout', build('leerbus', undef, 'bus A 0', 'bus B 3500',
      'gate S Binary Switch Q0=x @700,0', 'gate P Binary Probe D0=x @7000,0', 'breakout B x @0', 'breakout B x @700 links',
      'busjoin A B 1400', 'wire alle'));

    build('busfunk', undef, 'bus A 3500', 'gate S Binary Switch Q0=x @0,0', 'gate P Binary Probe D0=x @7000,0',
      'breakout A x @0');
    like output('lw-funk.pl', "$TMP/busfunk.cct"), qr/PER NAMEN.*\bx\b/, 'Pin ohne Leitung zum Bus ist per Namen verbunden';
  };
};

done_testing;

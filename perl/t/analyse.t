# Werkzeuge, die eine Schaltung nur lesen oder zeichnen: info, check, offen, funk, pfad, ge, svg, blatt.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use Hilfe;
use Test::More;

subtest 'unveraenderte Beispiele' => sub {
  like output('lw-info.pl', $HA), qr/XOR-2\)\.OUT\s+#5\[sum\]/, 'lw-info: XOR-Ausgang haengt an Port sum';
  my ($rc, $out) = lw('lw-check.pl', $VA, '--all');
  is $rc, 0, 'lw-check: Volladdierer ohne Befund' or diag $out;
  is +(lw('lw-offen.pl', $VA))[0], 0, 'lw-offen: Volladdierer vollstaendig';
};

subtest 'fehlende Verbindung' => sub {
  build('ohne_xor', $HA, 'delete #2');
  is +(lw('lw-check.pl', "$TMP/ohne_xor.cct"))[0], 1, 'lw-check meldet den offenen Port sum';
  my ($rc, $out) = lw('lw-offen.pl', "$TMP/ohne_xor.cct");
  is $rc, 1, 'lw-offen meldet ihn auch';
  like $out, qr/sum/, '... mit Namen';
};

subtest 'lw-funk: Verbindungen per Namen' => sub {
  my @umbau = ('delete #2', 'gate X2 XOR-2 @70,-560', 'connect na #3.PIN1 X2.INA', 'connect nb #4.PIN1 X2.INB',
    'connect ns X2.OUT #5.PIN1');
  build('funk', $HA, @umbau);
  like output('lw-funk.pl', "$TMP/funk.cct"), qr/Summe: [1-9]\d* Netze per Namen/, 'ohne wire';
  build('leitung', $HA, @umbau, 'wire alle', 'wire anbinden alle');
  all_drawn("$TMP/leitung.cct", 'mit wire');
};

subtest 'lw-pfad und lw-ge am Volladdierer' => sub {
  like output('lw-pfad.pl', $VA), qr/Laengster Pfad \(21 ns\) bis Ausgang sum/, '21 ns bis sum';
  like output('lw-pfad.pl', $VA, '--stages'), qr/\(3 Stufen\)/, '--stages: 3 Stufen';
  like output('lw-ge.pl', $VA), qr/Summe\s+10\.5/, 'lw-ge: 2 XOR2 + 2 AND2 + OR2 = 10,5 GE';
};

subtest 'lw-blatt und lw-svg' => sub {
  my ($rc, $out) = lw('lw-blatt.pl', $VA, "$TMP/blatt.cct");
  is $rc, 0, 'lw-blatt' or diag $out;
  isnt slurp("$TMP/blatt.cct"), slurp($VA), '... Blatt geaendert';
  is +(lw('lw-check.pl', "$TMP/blatt.cct", '--all'))[0], 0, '... Schaltung weiterhin gueltig';
  like output('lw-svg.pl', $VA, "$TMP/v.svg"), qr/8 Bauteile/, 'lw-svg';
  like slurp("$TMP/v.svg"), qr/<svg/, '... schreibt SVG';
};

# lw-check laesst Leitungsenden neben dem Pin von lwcct.jar pruefen (lw-sim merkt so etwas nicht, LogicWorks schon)
subtest 'Leitungsenden' => sub {
  {
    local $ENV{LWCCT_JAR} = "$TMP/fehlt.jar";
    my ($rc, $out) = lw('lw-check.pl', $VA);
    is $rc, 0, 'ohne lwcct.jar kein Fehler';
    like $out, qr/Leitungsenden NICHT geprueft.*mvn -q package/, '... aber deutlicher Hinweis, was fehlt';
  }
  SKIP: {
    skip 'target/lwcct.jar fehlt', 3 unless -e "$PERL/../target/lwcct.jar";
    my ($rc, $out) = lw('lw-check.pl', "$BEISPIELE/Volladdierer_Port_versetzt.cct");
    is $rc, 1, 'Leitung neben dem Pin ist ein Befund';
    like $out, qr/\[b\] Port In Pin PIN1: -1190,-490 statt -1400,-490/, '... auch in der Innenschaltung, mit Stelle';
    like output('lw-check.pl', $VA), qr/Leitungsenden am Pin: ok/, '... und sauber ohne Befund';
  }
};

done_testing;

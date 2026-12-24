# lw-busbau: Schaltung mit Bussen neu zeichnen, Funktion bleibt.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use Hilfe;
use Test::More;

subtest 'Volladdierer' => sub {
  my ($rc, $out) = lw('lw-busbau.pl', $VA, "$TMP/bus.cct", '--columns', 2);
  is $rc, 0, 'lw-busbau' or diag $out;
  passes("$TESTS/volladdierer.lwt", "$TMP/bus.cct", 'rechnet');
  like output('lw-info.pl', "$TMP/bus.cct"), qr/Breakout/, 'mit Breakouts';
};

subtest 'Spalten' => sub {
  my ($rc, $out) = lw('lw-busbau.pl', $VA, "$TMP/spalten.cct", '--columns', 9);
  is $rc, 0, 'mehr Spalten als Bauteile' or diag $out;
  passes("$TESTS/volladdierer.lwt", "$TMP/spalten.cct", '... rechnet');
  fails(qr/columns/, '--columns 0', lw('lw-busbau.pl', $HA, "$TMP/null.cct", '--columns', 0));
};

subtest 'mit den Bibliotheken von LogicWorks' => sub {
  plan skip_all => 'LogicWorks-Bibliotheken fehlen' unless has_libraries();

  # LogicWorks speichert Koordinaten mit 16 Bit
  build('kette', undef, 'gate S Binary Switch Q0=k0', (map { "gate N$_ NOT INA=k$_ OUT=k" . ($_ + 1) } 0 .. 39),
    'gate P Binary Probe D0=k40', 'anordnen @0,0');
  fails(qr/mehr Spalten/, 'zu hoch fuer LogicWorks', lw('lw-busbau.pl', "$TMP/kette.cct", "$TMP/kette_bus.cct", '--columns', 1));

  # +5V und Ground kommen als eigenes Symbol mit kurzer Leitung an den Pin
  build('pwr', undef, 'gate SA Binary Switch Q0=a', 'gate V +5V +5V=v', 'gate G1 AND-2 INA=a INB=v OUT=y',
    'gate GN Ground Ground=g', 'gate G2 OR-2 INA=y INB=g OUT=z', 'gate P Binary Probe D0=z', 'anordnen @0,0', 'wire alle');
  my ($rc, $out) = lw('lw-busbau.pl', "$TMP/pwr.cct", "$TMP/pwr_bus.cct", '--columns', 2);
  is $rc, 0, '+5V und Ground' or diag $out;
  unlike slurp("$TMP/pwr_bus.cct.plan.txt"), qr/^breakout \S+ .*\b[vg]\b/m, '... ihre Netze kommen nicht auf den Bus';
  all_drawn("$TMP/pwr_bus.cct", '... alles gezeichnet');
  my $lwt = put("$TMP/pwr.lwt", "schaltung pwr_bus.cct\nschritt 20\neingang A SA\nausgang Z P.D0\nA=0 -> Z=0\nA=1 -> Z=1\n");
  passes($lwt, "$TMP/pwr_bus.cct", '... rechnet wie vorher');

  # erste Spalte nur mit Quellen: Die erste Buslinie bekaeme keinen Breakout, der Bus muss trotzdem entstehen
  ($rc, $out) = lw('lw-busbau.pl', "$TMP/pwr.cct", "$TMP/pwr_order.cct", '--columns', 3, '--order', 'SA/G1/G2');
  is $rc, 0, '--order mit Quellen-Spalte' or diag $out;
  unlike output('lw-check.pl', "$TMP/pwr_order.cct"), qr/Breakout\)\.Bus/, '... alle Breakouts haengen am Bus';
  fails(qr/G1/, 'Name doppelt in --order', lw('lw-busbau.pl', "$TMP/pwr.cct", "$TMP/doppelt.cct", '--order', 'G1 G1/G2'));
};

done_testing;

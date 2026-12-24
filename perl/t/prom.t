# lw-prom: PROM-Typ aus einer raw-hex-Datei anlegen und neu brennen; lw-sim liest den Inhalt.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use Hilfe;
use Test::More;

my $HEX = "$BEISPIELE/MULT_PROM.hex";    # 16 Worte = 4 Adressleitungen

subtest 'neuer PROM' => sub {
  my ($rc, $out) = lw('lw-prom.pl', $HA, $HEX, 'MULT', "$TMP/typ.cct", '--new', '--outputs', 'P0 P1 P2 P3');
  is $rc, 0, 'lw-prom --new' or diag $out;
  like output('lw-info.pl', "$TMP/typ.cct", '--types'), qr/MULT\b.*In3.*P3|MULT\b.*P3.*In3/s, 'Typ mit In0..In3 und P0..P3';
  fails(qr/--template/, 'ohne --new und --template', lw('lw-prom.pl', $HA, $HEX, 'MULT', "$TMP/x.cct"));
};

# Adresse = a + 14 b (In1..In3 an b): 0 -> 0, 1 -> 0, 14 -> 6, 15 -> 9; ausgewertet P0 (S) und P1 (C)
subtest 'Inhalt in der Simulation' => sub {
  my ($rc, $out) = build('gesetzt', "$TMP/typ.cct", 'delete #1 #2', 'gate M1 MULT In0=x0 In1=x1 In2=x1 In3=x1 P0=y0 P1=y1',
    'connect x0 #3.PIN1', 'connect x1 #4.PIN1', 'connect y0 #5.PIN1', 'connect y1 #6.PIN1');
  is $rc, 0, 'mit lw-build gesetzt' or diag $out;
  passes(truth_table('gesetzt', '00', '00', '01', '10'), "$TMP/gesetzt.cct", 'Inhalt wird gelesen');

  my $inverted = put("$TMP/invers.hex", join "\n", map { sprintf '%X', 15 - $_ } 0 .. 15);
  ($rc, $out) = lw('lw-prom.pl', "$TMP/gesetzt.cct", $inverted, 'MULT', "$TMP/neu.cct", '--replace');
  is $rc, 0, 'lw-prom --replace' or diag $out;
  passes(truth_table('neu', '11', '01', '10', '00'), "$TMP/neu.cct", '... neuer Inhalt wird gelesen');
};

# Ein zu breites Wort darf nie still gekuerzt werden
subtest 'Wort zu breit' => sub {
  my $wide = put("$TMP/breit.hex", join "\n", ('0') x 15, '1F');
  fails(qr/1F|breit|Bit/, '--new', lw('lw-prom.pl', $HA, $wide, 'P', "$TMP/b1.cct", '--new', '--outputs', 'A B C D'));
  fails(qr/1F|breit|Bit/, '--replace', lw('lw-prom.pl', "$TMP/gesetzt.cct", $wide, 'MULT', "$TMP/b2.cct", '--replace'));
};

# Testdatei fuer die Ausgaenge "SC" bei ab = 00, 10, 01, 11
sub truth_table {
  my ($name, @outputs) = @_;
  my @inputs = ('a=0 b=0', 'a=1 b=0', 'a=0 b=1', 'a=1 b=1');
  my @steps  = map { "$inputs[$_] -> S=" . join ' C=', split //, $outputs[$_] } 0 .. 3;
  return put("$TMP/$name.lwt", join "\n", "schaltung $name.cct", 'schritt 20', 'abtasten 15', 'eingang a a', 'eingang b b',
    'ausgang S #5.PIN1', 'ausgang C #6.PIN1', @steps, '');
}

done_testing;

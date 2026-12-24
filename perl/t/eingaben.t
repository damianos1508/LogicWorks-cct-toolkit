# Kein Werkzeug ueberschreibt eine seiner Eingaben.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use Hilfe;
use Test::More;

my $HA  = "$BEISPIELE/Halbaddierer.cct";
my $VA  = "$BEISPIELE/Volladdierer.cct";
my $HEX = "$BEISPIELE/MULT_PROM.hex";

subtest 'Ausgabe = Eingabe wird abgelehnt' => sub {
  my $cct  = put("$TMP/ein.cct", slurp($HA));
  my $plan = put("$TMP/plan.txt", "rename a a2\n");
  my $lwt  = put("$TMP/ein.lwt", slurp("$FindBin::Bin/halbaddierer.lwt"));
  my $clf  = "$TMP/ein.clf";
  local $ENV{LW_CLF_TROTZDEM} = 1;
  lw('lw-clf.pl', 'set', $clf, 'HalbAddierer', '--from', $VA);
  my %vorher = map { $_ => slurp($_) } $cct, $plan, $lwt, $clf;

  for my $aufruf (
    ['lw-build.pl', $cct, $plan, "$TMP/./ein.cct"],
    ['lw-build.pl', $cct, $plan, $plan],
    ['lw-blatt.pl', $cct, $cct],
    ['lw-delay.pl', $cct, $cct, '--type', 'top'],
    ['lw-pegel.pl', $cct, $cct, '--time', 10],
    ['lw-prom.pl', $cct, $HEX, 'P', $cct, '--new', '--outputs', 'A B C D'],
    ['lw-baustein.pl', $cct, $VA, 'VA', $cct],
    ['lw-einsetzen.pl', $cct, 'VA', $VA, $cct],
    ['lw-teil.pl', $cct, 'VA', $plan, $cct],
    ['lw-teil.pl', $VA, 'HalbAddierer', $plan, $plan],
    ['lw-busbau.pl', $cct, $cct],
    ['lw-busbau.pl', $cct, "$TMP/neu.cct", '--plan', $cct],
    ['lw-svg.pl', $cct, $cct],
    ['lw-svg.pl', $cct, "$TMP/bild.svg", '--png', $cct],
    ['lw-clf.pl', 'extract', $clf, 'HalbAddierer', $clf],
    ['lw-clf.pl', 'set', $clf, 'HalbAddierer', '--circuit', $cct, '--target', $cct],
    ['lw-test.pl', $lwt, '--circuit', $cct, '--html', $lwt],
    ['lw-test.pl', $lwt, '--circuit', $cct, '--html', $cct],
  ) {
    my ($rc, $out) = lw(@$aufruf);
    my $name = join ' ', map { s{.*/}{}r } @$aufruf;
    isnt $rc, 0, "$name: Exit-Code";
    like $out, qr/Ausgabe darf nicht die Eingabe sein/, "$name: Meldung";
    is slurp($_), $vorher{$_}, "$name: " . s{.*/}{}r . ' unveraendert' for sort keys %vorher;
    put($_, $vorher{$_}) for keys %vorher;
  }
};

done_testing;

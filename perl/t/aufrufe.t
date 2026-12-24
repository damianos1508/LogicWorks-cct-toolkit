# Falsche Aufrufe: unbekannte Optionen und fehlende Argumente werden gemeldet, nie still uebergangen.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use Hilfe;
use Test::More;

my $HA  = "$BEISPIELE/Halbaddierer.cct";
my $VA  = "$BEISPIELE/Volladdierer.cct";
my $HEX = "$BEISPIELE/MULT_PROM.hex";

subtest 'unbekannte Option wird abgelehnt' => sub {
  for my $aufruf (
    ['lw-info.pl', $HA], ['lw-check.pl', $HA], ['lw-offen.pl', $HA], ['lw-funk.pl', $HA], ['lw-ge.pl', $HA],
    ['lw-pfad.pl', $HA], ['lw-sim.pl', $HA], ['lw-svg.pl', $HA, "$TMP/o.svg"], ['lw-blatt.pl', $HA, "$TMP/o.cct"],
    ['lw-delay.pl', $HA, "$TMP/o.cct", '--type', 'top'], ['lw-busbau.pl', $HA, "$TMP/o.cct"],
    ['lw-baustein.pl', $HA, $VA, 'VA', "$TMP/o.cct"], ['lw-einsetzen.pl', $VA, 'HalbAddierer', $HA, "$TMP/o.cct"],
    ['lw-teil.pl', $VA, 'HalbAddierer', put("$TMP/leer.txt", ''), "$TMP/o.cct"],
    ['lw-build.pl', $HA, "$TMP/leer.txt", "$TMP/o.cct"], ['lw-pegel.pl', $HA, "$TMP/o.cct", '--time', 10],
    ['lw-prom.pl', $HA, $HEX, 'P', "$TMP/o.cct", '--new', '--outputs', 'A B C D'],
    ['lw-clf.pl', 'list', "$TMP/ein.clf"], ['lw-test.pl', "$FindBin::Bin/halbaddierer.lwt"],
  ) {
    my ($rc, $out) = lw(@$aufruf, '--gibtsnicht');
    isnt $rc, 0, "$aufruf->[0] --gibtsnicht: Exit-Code";
    like $out, qr/gibtsnicht/, "$aufruf->[0] --gibtsnicht: Meldung nennt die Option";
    ok !-e "$TMP/$_", "$aufruf->[0] --gibtsnicht: schreibt nichts" for 'o.cct', 'o.svg';
    unlink "$TMP/o.cct", "$TMP/o.svg";
  }
};

subtest 'ohne Argumente zeigt jedes Werkzeug seinen Aufruf' => sub {
  for my $werkzeug (map { s{.*/}{}r } glob "$PERL/lw-*.pl") {
    my ($rc, $out) = lw($werkzeug);
    isnt $rc, 0, "$werkzeug: Exit-Code";
    like $out, qr/^Aufruf: perl \Q$werkzeug\E/m, "$werkzeug: Aufruf";
  }
};

done_testing;

# Simulation: lw-test, lw-sim, lw-delay, lw-pegel.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use Hilfe;
use LWcct;
use Test::More;

my $LWT = "$TESTS/halbaddierer.lwt";

subtest 'lw-test' => sub {
  passes($LWT,                       $HA, 'Halbaddierer');
  passes("$TESTS/volladdierer.lwt", $VA, 'Volladdierer');
  build('falsch', $HA, 'disconnect #5.PIN1', 'connect s2 #1.OUT #5.PIN1');    # sum haengt am AND statt am XOR
  is +(lw('lw-test.pl', $LWT, '--circuit', "$TMP/falsch.cct", '--quiet'))[0], 1, 'findet die falsche Verdrahtung';
};

subtest 'lw-test --schritte' => sub {
  {
    local $ENV{LW_FORTSCHRITT_S} = 0;    # Abstand der Fortschrittsmeldungen in Sekunden
    my ($rc, $out) = lw('lw-test.pl', $LWT, '--schritte', '1-2');
    is $rc, 0, '1-2' or diag $out;
    like $out, qr{ERGEBNIS: 2/2 }, '... vergleicht nur 2 Schritte';
    unlike $out, qr/^\s+[03]\s/m, '... und zeigt nur diese';
    like $out, qr/lw-sim: t=\d+ von \d+ \(\d+ %\)/, 'lw-sim meldet Fortschritt';
  }
  is +(lw('lw-test.pl', $LWT, '--schritte', '2-9'))[0], 2, 'ueber das Ende: Fehler in der Testdatei';
  like output('lw-test.pl', $LWT, '--schritte', '2-1'), qr/erlaubt ist VON <= BIS <= 3 /, 'VON > BIS nennt den letzten Schritt';
  like output('lw-test.pl', $LWT, '--schritte', '3-3'), qr{ERGEBNIS: 1/1 }, 'nur der letzte Schritt';
};

# a steigt bei 20, b faellt bei 40, eine Zeiteinheit je Gatter
subtest 'lw-sim' => sub {
  my $out = output('lw-sim.pl', $HA, '--time', 60, '--set', 'a=0@0,1@20', '--set', 'b=1@0,0@40',
    '--watch', '#3.PIN1,#4.PIN1,#5.PIN1,#6.PIN1', '--changes');
  like $out, qr/^\s+21\s+1\s+1\s+0\s+1\s*$/m, 'bei t=21 sum=0, carry=1';
  like $out, qr/^\s+41\s+1\s+0\s+1\s+0\s*$/m, 'bei t=41 sum=1, carry=0';
};

subtest 'lw-delay: 3 Zeiteinheiten je Gatter' => sub {
  my ($rc, $out) = lw('lw-delay.pl', $HA, "$TMP/delay.cct", '--type', 'top', '--rule', 3);
  is $rc, 0, 'lw-delay' or diag $out;
  $out = output('lw-sim.pl', "$TMP/delay.cct", '--time', 20, '--set', 'a=1@0', '--set', 'b=0@0',
    '--watch', '#5.PIN1', '--changes');
  like $out, qr/^\s+3\s+1\s*$/m, 'sum kommt bei t=3';
};

subtest 'lw-pegel speichert die Pegel' => sub {
  build('benannt', $HA, 'connect ns #5.PIN1', 'connect ns #2.OUT');
  lw('lw-pegel.pl', "$TMP/benannt.cct", "$TMP/pegel.cct", '--time', 30, '--set', 'a=1@0', '--set', 'b=0@0');
  like output('lw-info.pl', "$TMP/pegel.cct"), qr/\bns\b.*\[Pegel 1\]/, 'sum-Netz mit Pegel 1';
  put("$TMP/leerzeichen.cct", slurp("$TMP/benannt.cct") =~ s/\(g2 "ns\)/(g3 "n s)/gr);
  my ($rc, $out) = lw('lw-pegel.pl', "$TMP/leerzeichen.cct", "$TMP/pegel2.cct", '--time', 30);
  is $rc, 0, 'Netzname mit Leerzeichen ist kein Fehler' or diag $out;
  like $out, qr/Leerzeichen oder Komma, nicht gespeichert: n s$/m, '... wird aber genannt';
};

# Die Netze der obersten Ebene und des Bausteins sind gleich nummeriert; Pegel gehoeren nur nach oben
subtest 'lw-pegel mit Baustein' => sub {
  plan skip_all => 'LogicWorks-Bibliotheken fehlen' unless has_libraries();
  build('innen', undef, 'gate D Port In PIN1=d @0,0', 'gate CLK Port In PIN1=clk @0,700', 'gate V +5V +5V=v @700,1400',
    'gate F D Flip Flop wo/SQ/ D=d CLK=clk R/=v Q=q @1400,0', 'gate Q Port Out PIN1=q @3500,0', 'wire alle');
  lw('lw-baustein.pl', "$PERL/Leer.cct", "$TMP/innen.cct", 'SPEICHER', "$TMP/typ.cct");
  build('oben', "$TMP/typ.cct", 'gate SD Binary Switch Q0=sd', 'gate SC Binary Switch Q0=sc',
    'gate U SPEICHER D=sd CLK=sc Q=sq', 'gate P Binary Probe D0=sq', 'anordnen @0,0', 'wire alle');
  my ($rc, $out) = lw('lw-pegel.pl', "$TMP/oben.cct", "$TMP/oben_pegel.cct", '--time', 30,
    '--set', 'SD=0@0', '--set', 'SC=0@0,1@10,0@20');
  is $rc, 0, 'lw-pegel' or diag $out;
  my ($oben, $innen)           = levels("$TMP/oben_pegel.cct");
  my (undef, $innen_vorher) = levels("$TMP/oben.cct");
  is $oben->{sq}, 0, 'Ausgang der obersten Ebene hat Pegel 0';
  is_deeply $innen, $innen_vorher, 'Netze im Baustein unveraendert';
};

# -> (Pegel der obersten Ebene, Pegel aller anderen Schaltungen)
sub levels {
  my ($file) = @_;
  my (%top, %inner);
  for my $circuit (@{ LWcct::load($file)->{circuits} }) {
    my $levels = $circuit->{owner} eq 'top' ? \%top : \%{ $inner{ $circuit->{owner} } };
    $levels->{ LWcct::net_name($_) } = $_->{level} // 'X' for @{ $circuit->{nets} };
  }
  return (\%top, \%inner);
}

done_testing;

# Bausteine: lw-baustein, lw-teil, lw-einsetzen und das Beispiel REG8 aus AGENTS.md.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use Hilfe;
use LWcct;
use Test::More;

my @UMBAU = ('delete #2', 'gate X2 XOR-2 @70,-560', 'connect na #3.PIN1 X2.INA', 'connect nb #4.PIN1 X2.INB',
  'connect ns X2.OUT #5.PIN1', 'wire alle', 'wire anbinden alle');

subtest 'Halbaddierer als Baustein' => sub {
  my ($rc, $out) = lw('lw-baustein.pl', $HA, $HA, 'HA', "$TMP/typ.cct", '--left', 'a b', '--right', 'sum carry');
  is $rc, 0, 'lw-baustein' or diag $out;
  ($rc, $out) = build('gesetzt', "$TMP/typ.cct", 'delete #1 #2', 'gate U1 HA a=x b=y sum=s carry=c',
    'connect x #3.PIN1', 'connect y #4.PIN1', 'connect s #5.PIN1', 'connect c #6.PIN1');
  is $rc, 0, '... mit lw-build gesetzt' or diag $out;
  passes("$TESTS/halbaddierer.lwt", "$TMP/gesetzt.cct", '... und rechnet richtig');
};

subtest 'Innenleben eines Bausteins aendern' => sub {
  build('umbau', $HA, @UMBAU);
  lw('lw-teil.pl', $VA, 'HalbAddierer', "$TMP/umbau.txt", "$TMP/teil.cct");
  lw('lw-einsetzen.pl', $VA, 'HalbAddierer', "$TMP/umbau.cct", "$TMP/ein.cct");
  for my $fall (['lw-teil', "$TMP/teil.cct"], ['lw-einsetzen', "$TMP/ein.cct"]) {
    my ($name, $cct) = @$fall;
    passes("$TESTS/volladdierer.lwt", $cct, "$name: Volladdierer rechnet");
    like output('lw-info.pl', $cct, '--all'), qr/^\s+N\d+\s+ns\s/m, '... Netz ns aus dem Bauplan ist innen';
  }
};

# Innenschaltung -> Bus -> Baustein -> Testschaltung -> Bus -> Blatt -> Pegel -> Test
subtest 'Beispiel REG8' => sub {
  plan skip_all => 'LogicWorks-Bibliotheken fehlen' unless has_libraries();
  my $out;
  for my $aufruf (
    ['lw-build.pl', "$PERL/Leer.cct", "$TESTS/reg8_innen.txt", "$TMP/r8_roh.cct"],
    ['lw-busbau.pl', "$TMP/r8_roh.cct", "$TMP/r8_innen.cct", '--columns', 2],
    ['lw-baustein.pl', "$PERL/Leer.cct", "$TMP/r8_innen.cct", 'REG8', "$TMP/r8_typ.cct",
      '--left', 'LADEN LESEN CLK CLR', '--bidir', 'D7 D6 D5 D4 D3 D2 D1 D0'],
    ['lw-build.pl', "$TMP/r8_typ.cct", "$TESTS/reg8_test.txt", "$TMP/r8_test_roh.cct"],
    ['lw-busbau.pl', "$TMP/r8_test_roh.cct", "$TMP/r8_test_bus.cct", '--columns', 2],
    ['lw-blatt.pl', "$TMP/r8_test_bus.cct", "$TMP/r8_blatt.cct"],
    ['lw-pegel.pl', "$TMP/r8_blatt.cct", "$TMP/Reg8_Test.cct", '--time', 20, '--set', 'CLR=1@0,0@10'],
    ['lw-test.pl', "$TESTS/reg8.lwt", '--circuit', "$TMP/Reg8_Test.cct", '--quiet'],
    ['lw-funk.pl', "$TMP/Reg8_Test.cct", '--inst'],
  ) {
    (my $rc, $out) = lw(@$aufruf);
    is $rc, 0, $aufruf->[0] or diag $out;
  }
  like $out, qr/0 Netze per Namen verbunden, 0 nicht zusammenhaengend/, 'alles als Leitung gezeichnet';
};

# library + gate: Unterschaltung aus einer eigenen .clf mit dem Symbol aus der Bibliothek
subtest 'Baustein aus einer Bibliothek' => sub {
  plan skip_all => 'LogicWorks-Bibliotheken fehlen' unless has_libraries();
  my $clf = "$TMP/eigene.clf";
  local $ENV{LW_CLF_TROTZDEM} = 1;
  lw('lw-clf.pl', 'set', $clf, 'HalbAddierer', '--from', $VA);
  my ($rc, $out) = build('eigen', undef, "library $clf", 'gate SA Binary Switch Q0=a', 'gate SB Binary Switch Q0=b',
    'gate H HalbAddierer a=a b=b sum=s carry=c', 'gate PS Binary Probe D0=s', 'gate PC Binary Probe D0=c',
    'anordnen @0,0', 'wire alle');
  is $rc, 0, 'gebaut' or diag $out;
  my $lwt = put("$TMP/eigen.lwt", join "\n", 'schaltung eigen.cct', 'schritt 20', 'eingang A SA', 'eingang B SB',
    'ausgang S PS.D0', 'ausgang C PC.D0', 'A=0 B=0 -> S=0 C=0', 'A=0 B=1 -> S=1 C=0', 'A=1 B=0 -> S=1 C=0',
    'A=1 B=1 -> S=0 C=1', '');
  passes($lwt, "$TMP/eigen.cct", 'rechnet richtig');
  my $m   = LWcct::load("$TMP/eigen.cct");
  my $lib = LWlib::load_lib($clf);
  is symbol($m, LWcct::type_named($m, 'HalbAddierer')->{node}), symbol($lib, $lib->{types}{HalbAddierer}),
    'Symbol aus der Bibliothek';
};

sub symbol {
  my ($source, $type_node) = @_;
  return LWcct::raw($source, LWcct::kid($type_node, 'c'));
}

done_testing;

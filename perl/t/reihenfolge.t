# Ergebnisse haengen nicht vom Zufall ab, und lw-svg zeichnet Pins in ihre Richtung.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin, "$FindBin::Bin/..";
use Hilfe;
use LWcct;
use Test::More;

my $HA  = "$BEISPIELE/Halbaddierer.cct";
my $VA  = "$BEISPIELE/Volladdierer.cct";

# Perl vertauscht die Reihenfolge von Hash-Schluesseln bei jedem Start; davon darf kein Ergebnis abhaengen
subtest 'gleiche Eingabe, gleiches Ergebnis' => sub {
  my $plan = put("$TMP/fest.txt", join "\n", 'delete #2', 'gate X2 XOR-2 @70,-560', 'connect na #3.PIN1 X2.INA',
    'connect nb #4.PIN1 X2.INB', 'connect ns X2.OUT #5.PIN1', 'wire alle', 'wire anbinden alle', '');
  my %laeufe = (
    'lw-build'  => sub { ['lw-build.pl', $HA, $plan, $_[0]] },
    'lw-busbau' => sub { ['lw-busbau.pl', $VA, $_[0], '--columns', 2] },
    'lw-offen'  => sub { ['lw-offen.pl', "$TMP/luecken.cct"] },
    'lw-pfad'   => sub { ['lw-pfad.pl', $VA, '--all'] },
  );
  lw('lw-build.pl', $HA, put("$TMP/luecken.txt", "disconnect #1.INA #1.INB #2.INA #2.INB\n"), "$TMP/luecken.cct");
  for my $name (sort keys %laeufe) {
    my %ergebnis;
    for my $seed (1 .. 4) {
      local $ENV{PERL_HASH_SEED} = $seed;
      my $datei = "$TMP/fest.cct";
      my (undef, $out) = lw(@{ $laeufe{$name}->($datei) });
      my $cct = $name =~ /build|busbau/ ? slurp($datei) =~ s/\(l[0-9A-F]+\)//gr : '';    # (l..) = Uhrzeit neuer Typen
      $ergebnis{"$out$cct"}++;
    }
    is scalar(keys %ergebnis), 1, $name;
  }
};

subtest 'lw-svg zeichnet Pins in ihre Richtung' => sub {
  my $plan = put("$TMP/ff.txt", "gate F D Flip Flop D=d CLK=c S/=s R/=r Q=q Q/=n \@0,0\n");
  my ($rc, $out) = lw('lw-build.pl', "$PERL/Leer.cct", $plan, "$TMP/ff.cct");
  plan skip_all => 'LogicWorks-Bibliotheken fehlen' if $out =~ /in keiner Bibliothek/;
  lw('lw-svg.pl', "$TMP/ff.cct", "$TMP/ff.svg");
  my $svg    = slurp("$TMP/ff.svg");
  my $m      = LWcct::load("$TMP/ff.cct");
  my ($ff)   = values %{ $m->{top}{dev} };
  my %vector = (R => [1, 0], 2 => [-1, 0], 1 => [0, 1], 0 => [0, -1]);
  for my $pin (@{ LWcct::type_of($m, $ff)->{pins} }) {
    my ($x, $y)   = ($ff->{x} + $pin->{x}, $ff->{y} + $pin->{y});
    my ($vx, $vy) = @{ $vector{ $pin->{dir} } };
    my $line = sprintf 'x1="%d" y1="%d" x2="%d" y2="%d"', $x, $y, $x + $vx * $pin->{len}, $y + $vy * $pin->{len};
    like $svg, qr/\Q$line\E/, "Pin $pin->{name} (Richtung $pin->{dir})";
  }
};

done_testing;

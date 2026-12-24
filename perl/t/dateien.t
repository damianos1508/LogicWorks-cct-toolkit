# Beschaedigte Dateien: eine Meldung statt eines leeren Modells, das lw-check "ohne Befund" durchwinken wuerde.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use Hilfe;
use LWcct;
use Test::More;

my $GUT = slurp($HA);

subtest 'lw-check meldet beschaedigte Dateien' => sub {
  my %inhalt = (
    leer          => '',
    muell         => "Muell\0kein cct",
    abgeschnitten => substr($GUT, 0, 300),
    ueberlang     => '(F(gFFFF "x))',
  );
  for my $name (sort keys %inhalt) {
    my $datei = put("$TMP/$name.cct", $inhalt{$name});
    fails(qr/keine LogicWorks-Datei|nicht geschlossen|Dateiende/, $name, lw('lw-check.pl', $datei));
  }
};

# In echten Bibliotheken stehen hinter dem Datensatz alte Reste; sie gehoeren nicht zum Modell (wie in der Java-Bibliothek)
subtest 'Restbytes hinter dem Datensatz' => sub {
  my $rest = '000)(g9 "961438326))(8(jA "Altlast   )(U99 99)))';
  is_deeply [ type_names($GUT . $rest) ], [ type_names($GUT) ], 'kommen nicht ins Modell';
};

sub type_names { return map { $_->{name} } LWcct::types(LWcct::load_raw($_[0], 'Test')) }

# Zufaellig, aber wiederholbar veraendert: entweder ein Modell oder eine Meldung, nie eine Perl-Warnung oder ein Absturz
subtest 'veraenderte Bytes' => sub {
  srand 4711;
  my (%warnings, $internal);
  local $SIG{__WARN__} = sub { $warnings{ $_[0] }++ };
  for (1 .. 400) {
    my $bytes = $GUT;
    for (1 .. 1 + int rand 3) {
      my $at = int rand length $bytes;
      substr($bytes, $at, 1 + int rand 4) = rand() < 0.3 ? '' : join '', map { chr int rand 256 } 1 .. 2;
    }
    next if eval { LWcct::load_raw($bytes, 'Test') };
    $internal //= $@ if $@ =~ / at \S+\.pm line /;
  }
  is $internal, undef, 'jede Meldung ist eine eigene, keine von Perl';
  is_deeply [ sort keys %warnings ], [], 'keine Warnungen';
};

done_testing;

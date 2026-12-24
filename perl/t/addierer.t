# Von Grund auf: 4-Bit-Addierer aus Leer.cct bauen, verdrahten und alle 512 Faelle pruefen.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use Hilfe;
use Test::More;

plan skip_all => 'LogicWorks-Bibliotheken fehlen' unless has_libraries();
my ($rc, $out) = lw('lw-build.pl', "$PERL/Leer.cct", "$TESTS/addierer4.txt", "$TMP/Addierer4.cct");
is $rc, 0, 'gebaut' or diag $out;
all_drawn("$TMP/Addierer4.cct", 'alles als Leitungen');
passes("$TESTS/addierer4.lwt", "$TMP/Addierer4.cct", 'rechnet alle 512 Faelle richtig');

done_testing;

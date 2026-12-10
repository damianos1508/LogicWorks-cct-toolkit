# Tests der Perl-Werkzeuge, nur mit den Beispieldateien dieses Repos.  Aufruf: prove perl/t
use strict; use warnings; use Test::More; use FindBin; use File::Temp qw(tempdir);
my $P = "$FindBin::Bin/..";                       # perl/
my $R = "$P/../src/test/resources";
my $tmp = tempdir(CLEANUP => 1);
sub lw { my $cmd = join ' ', map { qq("$_") } $^X, @_; my $out = `$cmd 2>&1`; ($? >> 8, $out) }

my ($rc, $out) = lw("$P/lw-info.pl", "$R/Halbaddierer.cct");
is $rc, 0, 'lw-info laeuft';
like $out, qr/XOR-2\)\.OUT\s+#5\[sum\]/, 'lw-info: XOR-Ausgang haengt an Port sum';

($rc, $out) = lw("$P/lw-check.pl", "$R/Volladdierer.cct", '--all');
is $rc, 0, 'lw-check: Volladdierer ohne Befund' or diag $out;

for my $t (qw(halbaddierer volladdierer)) {
  ($rc, $out) = lw("$P/lw-test.pl", "$FindBin::Bin/$t.lwt", '--quiet');
  is $rc, 0, "lw-test $t.lwt" or diag $out;
}

# lw-build: XOR des Halbaddierers loeschen, neu setzen, verbinden und als Leitungen zeichnen
open my $h, '>', "$tmp/plan.txt" or die; print $h <<'PLAN'; close $h;
delete #2
gate X2 XOR-2 @70,-560
connect na #3.PIN1 X2.INA
connect nb #4.PIN1 X2.INB
connect ns X2.OUT #5.PIN1
wire alle
PLAN
($rc, $out) = lw("$P/lw-build.pl", "$R/Halbaddierer.cct", "$tmp/plan.txt", "$tmp/neu.cct");
is $rc, 0, 'lw-build' or diag $out;
($rc, $out) = lw("$P/lw-test.pl", "$FindBin::Bin/halbaddierer.lwt", '--schaltung', "$tmp/neu.cct", '--quiet');
is $rc, 0, 'umgebauter Halbaddierer rechnet richtig' or diag $out;

# lw-prom --neu: PROM-Typ aus einer raw-hex-Datei (16 Worte = 4 Adressleitungen)
($rc, $out) = lw("$P/lw-prom.pl", "$R/Halbaddierer.cct", "$R/MULT_PROM.hex", 'MULT', "$tmp/prom.cct", '--neu', '--aus', 'P0 P1 P2 P3');
is $rc, 0, 'lw-prom --neu' or diag $out;
($rc, $out) = lw("$P/lw-info.pl", "$tmp/prom.cct", '--types');
like $out, qr/MULT\b.*In3.*P3|MULT\b.*P3.*In3/s, 'PROM-Typ MULT mit In0..In3 und P0..P3';

# ohne --neu braucht lw-prom eine Vorlage; es gibt keine eingebaute
($rc, $out) = lw("$P/lw-prom.pl", "$R/Halbaddierer.cct", "$R/MULT_PROM.hex", 'MULT', "$tmp/x.cct");
isnt $rc, 0, 'lw-prom ohne --neu und ohne --vorlage bricht ab';
like $out, qr/--vorlage/, '... und nennt --vorlage';

# Bibliotheken: LogicWorks-LIBS und der aktuelle Ordner, nichts Festes darueber hinaus
{ local $ENV{LW_LIBDIRS}; delete $ENV{LW_LIBDIRS};
  ($rc, $out) = lw('-I', $P, '-MLWlib', '-e', 'print join q(|), @LWlib::LIBDIRS');
  like $out, qr/LIBS\|\.$/, 'LW_LIBDIRS fehlt: LogicWorks-LIBS, dann aktueller Ordner'; }
{ local $ENV{LW_LIBDIRS} = 'D:/a;D:/b';
  ($rc, $out) = lw('-I', $P, '-MLWlib', '-e', 'print join q(|), @LWlib::LIBDIRS');
  like $out, qr/LIBS\|D:\/a\|D:\/b$/, 'LW_LIBDIRS mit ; getrennt'; }

done_testing;

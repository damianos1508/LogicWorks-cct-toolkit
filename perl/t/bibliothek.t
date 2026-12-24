# Bibliotheken: Suchordner und lw-clf.
use strict;
use warnings;
use Cwd ();
use FindBin;
use lib $FindBin::Bin;
use Hilfe;
use Test::More;

# LogicWorks-LIBS, dann LW_LIBDIRS bzw. der aktuelle Ordner, nichts Festes darueber hinaus
subtest 'Suchordner' => sub {
  is_deeply libdirs(undef),       ['.'],            'ohne LW_LIBDIRS: aktueller Ordner';
  is_deeply libdirs('D:/a;D:/b'), ['D:/a', 'D:/b'], 'LW_LIBDIRS mit ; getrennt';
};

sub libdirs {
  my ($value) = @_;
  local $ENV{LW_LIBDIRS} = $value;
  delete $ENV{LW_LIBDIRS} unless defined $value;
  my $script = put("$TMP/libdirs.pl", 'use LWlib; print join "|", @LWlib::LIBDIRS;');
  my (undef, @dirs) = split /\|/, `"$^X" "-I$PERL" "$script"`;
  return \@dirs;
}

# Als laufendes LogicWorks gilt hier perl.exe
subtest 'lw-clf schreibt nicht, solange LogicWorks laeuft' => sub {
  plan skip_all => 'nur unter Windows' unless $^O =~ /MSWin32|msys|cygwin/;
  local $ENV{LW_PROGRAMM} = 'perl.exe';
  my $before = Cwd::getcwd();
  chdir $TMP or die $!;
  my @result = lw('lw-clf.pl', 'set', "$TMP/gesperrt.clf", 'HalbAddierer', '--from', $VA);
  chdir $before or die $!;
  fails(qr/laeuft/, 'gesperrt', @result);
  ok !-e "$TMP/NUL", 'legt keine Datei NUL an';
};

subtest 'Bibliothek anlegen und aendern' => sub {
  local $ENV{LW_CLF_TROTZDEM} = 1;
  my $clf = "$TMP/test.clf";
  my ($rc, $out) = lw('lw-clf.pl', 'set', $clf, 'HalbAddierer', '--from', $VA);
  is $rc, 0, 'neue Bibliothek' or diag $out;
  ok !-e "$clf.bak", '... ohne .bak, weil es vorher keine gab';
  my $before = slurp($clf);
  ($rc, $out) = lw('lw-clf.pl', 'set', $clf, 'HalbAddierer', '--circuit', $HA);
  is $rc, 0, 'Innenschaltung ersetzt' or diag $out;
  is slurp("$clf.bak"), $before, '... alte Fassung als .bak';
  ok !glob("$TMP/*.tmp"), '... keine Zwischendatei uebrig';
  like output('lw-clf.pl', 'list', $clf), qr/HalbAddierer/, '... Bibliothek lesbar';
  lw('lw-clf.pl', 'extract', $clf, 'HalbAddierer', "$TMP/innen.cct");
  like output('lw-info.pl', "$TMP/innen.cct"), qr/XOR-2/, 'extract: Unterschaltung lesbar';
  lw('lw-clf.pl', 'copy', $clf, '--target', "$TMP/kopie.clf");
  is slurp("$TMP/kopie.clf"), slurp($clf), 'copy: byte-gleich';
};

subtest 'Bibliotheken von LogicWorks' => sub {
  plan skip_all => 'LogicWorks-Bibliotheken fehlen' unless has_libraries();
  my $dir = $LWlib::LIBDIRS[0];
  my ($rc, $out) = lw('lw-clf.pl', 'list', "$dir/Simulation Logic.clf");
  is $rc, 0, 'list einer Bibliothek' or diag $out;
  like $out, qr{^D Flip Flop wo/SQ/\s.*Grundbaustein.*\bD CLK R/ Q$}m, '... mit Pinnamen';
  ($rc, $out) = lw('lw-clf.pl', 'list');
  is $rc, 0, 'list ohne Bibliothek: alle' or diag $out;
  like $out, qr{^NOT\s.*\bINA OUT$}m, '... mit den Gattern';
  like $out, qr{^Hex Keyboard wo/STB\s.*\bQ0 Q1 Q2 Q3$}m, '... und den Ein-/Ausgabe-Bausteinen';
  like output('lw-clf.pl', 'extract', "$dir/Simulation Gates.clf", 'NOT', "$TMP/not.cct"), qr/Grundbaustein/,
    'extract eines Grundbausteins: klare Meldung';
};

done_testing;

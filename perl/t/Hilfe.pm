package Hilfe;
# Gemeinsames fuer die Tests der Perl-Werkzeuge: Werkzeug starten, Dateien lesen und schreiben.
use strict;
use warnings;
use Exporter 'import';
use File::Basename qw(dirname);
use File::Temp qw(tempdir);
use Test::More;
use lib dirname(__FILE__) . '/..';
use LWlib;

our @EXPORT = qw($PERL $TESTS $BEISPIELE $HA $VA $TMP lw output build slurp put passes fails all_drawn has_libraries);

our $TESTS     = dirname(__FILE__);
our $PERL      = "$TESTS/..";
our $BEISPIELE = "$PERL/../src/test/resources";
our $HA        = "$BEISPIELE/Halbaddierer.cct";
our $VA        = "$BEISPIELE/Volladdierer.cct";
our $TMP       = tempdir(CLEANUP => 1);

# Werkzeug starten -> (Exit-Code, Ausgabe samt Fehlermeldungen)
sub lw {
  my ($werkzeug, @args) = @_;
  my $cmd = join ' ', map { qq("$_") } $^X, "$PERL/$werkzeug", @args;
  my $out = `$cmd 2>&1`;
  return ($? >> 8, $out);
}

sub output {
  my (undef, $out) = lw(@_);
  return $out;
}

# Bauplan (Zeilen) auf $basis anwenden -> (Exit-Code, Ausgabe); schreibt $TMP/$name.cct
sub build {
  my ($name, $basis, @zeilen) = @_;
  my $plan = put("$TMP/$name.txt", join "\n", @zeilen, '');
  return lw('lw-build.pl', $basis // "$PERL/Leer.cct", $plan, "$TMP/$name.cct");
}

sub slurp {
  my ($file) = @_;
  open my $fh, '<:raw', $file or return '';
  local $/;
  return scalar <$fh>;
}

sub put {
  my ($file, $text) = @_;
  open my $fh, '>:raw', $file or die "$file: $!";
  print $fh $text;
  close $fh or die "$file: $!";
  return $file;
}

# Testdatei auf eine Schaltung anwenden; alle Schritte muessen stimmen
sub passes {
  my ($lwt, $cct, $name) = @_;
  my ($rc, $out) = lw('lw-test.pl', $lwt, '--circuit', $cct, '--quiet');
  return is($rc, 0, $name) || diag $out;
}

# Aufruf muss mit dieser Meldung scheitern
sub fails {
  my ($meldung, $name, $rc, $out) = @_;
  isnt $rc, 0, "$name: Exit-Code";
  return like $out, $meldung, "$name: Meldung";
}

sub all_drawn {
  my ($cct, $name) = @_;
  return like output('lw-funk.pl', $cct), qr/Summe: 0 Netze per Namen/, $name;
}

sub has_libraries { return -d $LWlib::LIBDIRS[0] }

1;

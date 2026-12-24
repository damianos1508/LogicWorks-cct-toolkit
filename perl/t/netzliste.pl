# Kanonische Netzliste aus dem Perl-Parser (LWcct.pm), fuer den Abgleich mit dem Java-Parser (ParserAgreementTest).
#   perl perl/t/netzliste.pl DATEI.cct
# Je Schaltung (oberste Ebene und jede Typ-Schaltung):  C owner / D id typ x y name / N name pegel dev.pin ...
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/..";
use LWcct;

LWcct::options('perl netzliste.pl DATEI.cct', 1);
my $m = LWcct::load($ARGV[0]);
for my $circuit (grep { $_->{owner} !~ /^inst:/ } @{ $m->{circuits} }) {
  print "C $circuit->{owner}\n";
  for my $device (LWcct::devices($circuit)) {
    my ($x, $y) = map { signed16($_) } @$device{qw(x y)};
    print join(' ', 'D', @$device{qw(id type)}, $x, $y, $device->{name} // '-'), "\n";
  }
  for my $net (@{ $circuit->{nets} }) {
    my @pins = sort map { "$_->{dev}.$_->{pin}" } @{ $net->{pins} };
    print join(' ', 'N', $net->{name} // '-', $net->{level} // '-', @pins), "\n";
  }
}

sub signed16 {
  my ($value) = @_;
  return ($value + 0x8000) % 0x10000 - 0x8000;
}

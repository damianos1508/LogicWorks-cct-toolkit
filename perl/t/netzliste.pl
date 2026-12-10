# Kanonische Netzliste aus dem Perl-Parser (LWcct.pm), fuer den Abgleich mit dem Java-Parser (ParserAgreementTest).
#   perl perl/t/netzliste.pl DATEI.cct
# Je Schaltung (oberste Ebene und jede Typ-Schaltung):  C owner / D id typ x y name / N name pegel dev.pin ...
use strict; use warnings; use FindBin; use lib "$FindBin::Bin/.."; use LWcct;
my $m = LWcct::load(shift // die "Aufruf: perl netzliste.pl DATEI.cct\n");
sub s16 { (($_[0] + 32768) % 65536) - 32768 }
for my $c (grep { $_->{owner} !~ /^inst:/ } @{ $m->{circuits} }) {
  print "C $c->{owner}\n";
  for my $id (@{ $c->{devorder} }) { my $d = $c->{dev}{$id}; print join(' ', 'D', $id, $d->{type}, s16($d->{x}), s16($d->{y}), $d->{name} // '-'), "\n" }
  for my $n (@{ $c->{nets} }) {
    print join(' ', 'N', $n->{name} // '-', $n->{level} // '-', sort map { "$_->{dev}.$_->{pin}" } @{ $n->{pins} }), "\n" }
}

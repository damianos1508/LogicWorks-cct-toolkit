#!/usr/bin/perl
# lw-offen: Pins ohne Verbindung und Netze mit nur einem Anschluss finden - in allen Ebenen (oberste + Bausteine)
#   perl lw-offen.pl datei.cct [weitere.cct ...]      Exit-Code 1, wenn etwas offen ist
use strict; use warnings; use FindBin; use lib $FindBin::Bin; use LWcct;
my $bad = 0;
for my $f (@ARGV) { my $m = LWcct::load($f); my @p;
  for my $c (@{ $m->{circuits} }) { next if $c->{owner} =~ /^inst:/; my $wo = $c->{owner} eq 'top' ? 'oben' : 'Baustein ' . ($m->{types}{ $c->{owner} =~ s/^type://r }{name} // $c->{owner});
    for my $d (values %{ $c->{dev} }) { my $t = LWcct::type_of($m, $d) or next; next if $t->{name} eq 'Breakout';
      for my $i (1 .. @{ $t->{pins} }) { my $pn = $t->{pins}[$i - 1]{name}; my $n = $c->{pin2net}{"$d->{id}.$i"};
        if (!$n) { push @p, "$wo: $t->{name} " . ($d->{name} // "#$d->{id}") . ".$pn ohne Verbindung"; next }
        my $cnt = 0; for my $g (@{ $n->{groups} || [] }) { $cnt += @{ $g->{pins} || [] } }
        push @p, "$wo: Netz " . ($n->{name} // "N$n->{id}") . " hat nur den Pin $t->{name} " . ($d->{name} // "#$d->{id}") . ".$pn" if $cnt == 1 } } }
  my %s; @p = grep { !$s{$_}++ } @p; $bad += @p;
  printf "%-28s %s\n", $f =~ s{.*/}{}r, @p ? scalar(@p) . " offen" : "alles angeschlossen"; print "    $_\n" for @p }
exit($bad ? 1 : 0);

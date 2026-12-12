#!/usr/bin/perl
# lw-funk: "Funkverbindungen" finden - Pins, die nur ueber den Netznamen (oder gar nicht sichtbar) verbunden sind.
#   perl lw-funk.pl <datei.cct> [--all]      (--all: auch Netze mit Bus/Breakout einzeln auflisten)
# Je Netz und Ebene: Gruppen (= gezeichnete Teilstuecke) zaehlen und in jeder Gruppe pruefen, ob alle Pin-Enden
# ueber Leitungsstuecke zusammenhaengen. Ein Netz mit mehr als einer Gruppe ist per Namen verbunden ("Funk").
# Netze an Breakouts gelten als Bus-Signale (LogicWorks verbindet sie ueber den gezeichneten Bus) und werden getrennt gezaehlt.
# Ein Teilstueck eines Bus-Signals ohne eigenen Breakout ist dagegen nur per Namen verbunden.
use strict; use warnings; use FindBin; use lib $FindBin::Bin; use LWcct;
my ($file) = grep { !/^--/ } @ARGV; die "Aufruf: perl lw-funk.pl <datei.cct> [--all]\n" unless $file; my $alle = grep { $_ eq '--all' } @ARGV;
my $m = LWcct::load($file); my $X = \&LWcct::hx; my ($nf, $nb, $nz) = (0, 0, 0);
sub items { my $raw = shift; my @it; my $i = 2; my $L = length $raw;
  while ($i < $L - 1) { if (substr($raw, $i, 1) ne '(') { $i++; next } my ($d, $j) = (0, $i);
    do { my $ch = substr($raw, $j, 1); $d++ if $ch eq '('; $d-- if $ch eq ')'; $j++ } while ($d > 0 && $j < $L); push @it, substr($raw, $i, $j - $i); $i = $j } @it }
for my $c (@{ $m->{circuits} }) {
  next if $c->{owner} =~ /^inst:/ && !grep { $_ eq '--inst' } @ARGV;
  my @out;
  for my $n (@{ $c->{nets} }) {
    my @g = @{ $n->{groups} }; my $name = $n->{name} // "N$n->{id}";
    my $isbo = sub { my $d = $c->{dev}{ $_[0]{dev} }; my $t = $d && LWcct::type_of($m, $d); $t && $t->{name} eq q{Breakout} };
    my $bus = grep { $isbo->($_) } map { @{ $_->{pins} } } @g;
    # am Bus braucht jedes gezeichnete Teilstueck einen Breakout; eines ohne haengt nur per Namen am Bus-Signal
    my $lose = $bus ? grep { my $g = $_; @{ $g->{pins} } && !grep { $isbo->($_) } @{ $g->{pins} } } @g : 0;
    my $pins = () = map { @{ $_->{pins} } } @g;
    # Zusammenhang je Gruppe
    my $bad = 0;
    for my $g (@g) { my $raw = LWcct::raw($m, $g->{node}); my (@seg, @end);
      for my $it (items($raw)) {
        if ($it =~ /^\(=(?:\(G[0-9A-F]+\))?(-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+)\)$/) { push @seg, [ map { $X->($_) } $1, $2, $3, $4 ] }
        elsif ($it =~ /^\(>/ && $it =~ /\(=\(G[0-9A-F]+\)(-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+) (-?[0-9A-F]+)\)/) { push @end, [ map { $X->($_) } $1, $2, $3, $4 ] } }
      next if @end < 2;
      my %par; my $f; $f = sub { my $x = shift; $par{$x} //= $x; $par{$x} eq $x ? $x : ($par{$x} = $f->($par{$x})) };
      my $u = sub { my ($a, $b) = map { $f->($_) } @_; $par{$a} = $b if $a ne $b };
      my $on = sub { my ($p, $s) = @_; my ($x1, $y1, $x2, $y2) = @$s; my ($x, $y) = @$p;
        ($x1 == $x2 && $x == $x1 && ($y - $y1) * ($y - $y2) <= 0) || ($y1 == $y2 && $y == $y1 && ($x - $x1) * ($x - $x2) <= 0) };
      for my $i (0 .. $#seg) { for my $j ($i + 1 .. $#seg) { my ($s, $t) = ($seg[$i], $seg[$j]);
          $u->("s$i", "s$j") if grep { $on->($_, $t) } [ @$s[0, 1] ], [ @$s[2, 3] ] or grep { $on->($_, $s) } [ @$t[0, 1] ], [ @$t[2, 3] ] } }
      for my $k (0 .. $#end) { my $e = $end[$k]; $f->("p$k");
        for my $pt ([ @$e[0, 1] ], [ @$e[2, 3] ]) { for my $i (0 .. $#seg) { $u->("p$k", "s$i") if $on->($pt, $seg[$i]) }
          for my $l (0 .. $#end) { next if $l == $k; $u->("p$k", "p$l") if grep { "@$_" eq "@$pt" } [ @{ $end[$l] }[0, 1] ], [ @{ $end[$l] }[2, 3] ] } } }
      my %r = map { ($f->("p$_") => 1) } 0 .. $#end; $bad++ if keys %r > 1 }
    next if $pins < 2;
    if ($bad) { push @out, "  NICHT ZUSAMMENHAENGEND  $name ($bad Gruppe(n) mit getrennten Teilen)"; $nz++ }
    if ($lose) { $nf++; push @out, "  PER NAMEN (Funk)      $name: $lose Teilstueck(e) ohne Leitung zum Bus" }
    elsif (@g > 1) { if ($bus) { $nb++; push @out, "  Bus-Signal            $name (" . scalar(@g) . " Gruppen)" if $alle } else { $nf++; push @out, "  PER NAMEN (Funk)      $name: " . scalar(@g) . " Gruppen, $pins Pins" } }
  }
  print "== $c->{owner}" . (@out ? '' : ': alles gezeichnet') . "\n", map { "$_\n" } @out;
}
printf "Summe: %d Netze per Namen verbunden, %d nicht zusammenhaengend, %d Bus-Signale (ueber Breakouts)\n", $nf, $nz, $nb;

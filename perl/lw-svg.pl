#!/usr/bin/perl
# lw-svg: Uebersichtsbild der obersten Ebene einer .cct als SVG (Bauteilkoerper, Pins, Leitungen, Busse, Namen)
#   perl lw-svg.pl <datei.cct> <bild.svg> [--png bild.png] [--width 2400] [--area x0,y0,x1,y1]
# Keine Kopie von LogicWorks: Koerper = Rechteck um die inneren Pin-Enden, Leitungen = alle (= x1 y1 x2 y2)-Stuecke.
# --png druckt das SVG mit Edge headless als Bildschirmfoto.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use File::Spec ();
use List::Util qw(first max min);
use LWcct;

use constant MARGIN => 400;

my $usage  = 'perl lw-svg.pl <datei.cct> <bild.svg> [--png bild.png] [--width 2400] [--area x0,y0,x1,y1]';
my %option = LWcct::options($usage, 2, 'png=s', 'width=i', 'area=s');
my ($in, $out) = @ARGV;
LWcct::refuse_overwrite($_, $in) for $out, $option{png} // ();
my @area = split /,/, $option{area} // '';
die "--area x0,y0,x1,y1 (vier ganze Zahlen)\n" if @area && (@area != 4 || grep { !/^-?\d+$/ } @area);
my $width = $option{width} // 2400;
die "--width: Zahl ab 1\n" if $width < 1;

my $m = LWcct::load($in);
my %drawing = (wires => [], buses => [], pins => [], bodies => [], labels => []);
add_device($_) for LWcct::devices($m->{top});
add_lines('wires', $_->{atnode}) for @{ $m->{top}{nets} };
add_lines('buses', $_->{node})   for @{ $m->{top}{buses} };

@area = surrounding_area() unless @area;
my ($x0, $y0, $x1, $y1) = @area;
die "--area: x0 < x1 und y0 < y1 noetig\n" unless $x0 < $x1 && $y0 < $y1;
my $height = int($width * ($y1 - $y0) / ($x1 - $x0) + 0.5);
write_svg();
printf "%s: %d Bauteile, %d Leitungsstuecke, %d Busstuecke, Bereich %d..%d x %d..%d\n", $out,
  (map { scalar @{ $drawing{$_} } } qw(bodies wires buses)), $x0, $x1, $y0, $y1;
write_png($option{png}) if defined $option{png};

# ---------------------------------------------------------------- Zeichnung sammeln
sub add_device {
  my ($device) = @_;
  my $type = LWcct::type_of($m, $device) or return;
  my @lines = map { [ LWcct::pin_line($type, $device, $_) ] } @{ $type->{pins} } or return;
  if ($type->{name} eq 'Breakout') {
    my ($bus, @signals) = @lines;
    push @{ $drawing{buses} }, $bus;
    push @{ $drawing{pins} },  @signals;
    return;
  }
  push @{ $drawing{pins} }, @lines;
  my @x    = map { $_->[0] } @lines;
  my @y    = map { $_->[1] } @lines;
  my @body = (min(@x), min(@y) - 70, max(@x), max(@y) + 70);
  if ($body[2] - $body[0] < 140) {
    $body[0] -= 70;
    $body[2] += 70;
  }
  push @{ $drawing{bodies} }, \@body;
  push @{ $drawing{labels} }, { x => $body[0], y => $body[1] - 30, text => $device->{name} // $type->{name} };
  if ($body[2] - $body[0] >= 700 && $device->{name}) {
    my ($x, $y) = (($body[0] + $body[2]) / 2, ($body[1] + $body[3]) / 2);
    push @{ $drawing{labels} }, { x => $x, y => $y, text => $type->{name}, is_type => 1 };
  }
  return;
}

sub add_lines {
  my ($layer, $node) = @_;
  push @{ $drawing{$layer} }, map { [ @$_[ 0 .. 3 ] ] } LWcct::segments(LWcct::raw($m, $node));
  return;
}

sub surrounding_area {
  my @lines = map { @{ $drawing{$_} } } qw(wires buses pins) or die "$in: oberste Ebene ist leer\n";
  my @x = map { @$_[ 0, 2 ] } @lines;
  my @y = map { @$_[ 1, 3 ] } @lines;
  return (min(@x) - MARGIN, min(@y) - MARGIN, max(@x) + MARGIN, max(@y) + MARGIN);
}

# ---------------------------------------------------------------- Dateien schreiben
sub write_svg {
  my $view = join ' ', $x0, $y0, $x1 - $x0, $y1 - $y0;
  my $size = qq(width="$width" height="$height" viewBox="$view");
  my $svg  = qq(<svg xmlns="http://www.w3.org/2000/svg" $size style="background:#fff">\n)
    . group('stroke="#d00" stroke-width="14" fill="none"', map { line(@$_) } @{ $drawing{wires} })
    . group('stroke="#06c" stroke-width="60" stroke-linecap="butt"', map { line(@$_) } @{ $drawing{buses} })
    . group('stroke="#000" stroke-width="12"', map { line(@$_) } @{ $drawing{pins} })
    . group('stroke="#000" stroke-width="16" fill="#f4f4f4"', map { rectangle(@$_) } @{ $drawing{bodies} })
    . join('', map { label($_) } @{ $drawing{labels} })
    . "</svg>\n";
  utf8::encode($svg);    # Namen stehen als Latin-1 in der .cct
  LWcct::write_file($out, $svg);
  return;
}

sub group {
  my ($style, @elements) = @_;
  return join '', "<g $style>\n", @elements, "</g>\n";
}

sub line { return sprintf qq(<line x1="%d" y1="%d" x2="%d" y2="%d"/>\n), @_ }

sub rectangle {
  my ($left, $top, $right, $bottom) = @_;
  return sprintf qq(<rect x="%d" y="%d" width="%d" height="%d"/>\n), $left, $top, $right - $left, $bottom - $top;
}

# Bauteilname ueber dem Koerper bzw. (is_type) Typname in seiner Mitte
sub label {
  my ($label) = @_;
  my ($size, $style) = $label->{is_type} ? (260, 'fill="#555" text-anchor="middle"') : (150, 'fill="#a0a"');
  return sprintf qq(<text x="%d" y="%d" font-family="Arial" font-size="%d" %s>%s</text>\n),
    $label->{x}, $label->{y}, $size, $style, escape($label->{text});
}

# XML 1.0 verbietet Steuerzeichen auch in maskierter Form
sub escape {
  my ($text) = @_;
  my %entity = ('&' => '&amp;', '<' => '&lt;');
  return $text =~ s/([&<])/$entity{$1}/gr =~ s/[\x00-\x1F]/ /gr;
}

sub write_png {
  my ($png) = @_;
  my $edge = first { -e } map { "$_/Microsoft/Edge/Application/msedge.exe" } 'C:/Program Files (x86)', 'C:/Program Files';
  die "Edge nicht gefunden\n" unless $edge;
  unlink $png;
  my $url = 'file:///' . windows_path($out) =~ s/%/%25/gr =~ s/ /%20/gr =~ s/#/%23/gr;
  system($edge, '--headless', '--disable-gpu', '--hide-scrollbars', "--window-size=$width,$height",
    '--screenshot=' . windows_path($png) =~ tr{/}{\\}r, $url) == 0 or warn "Edge-Aufruf fehlgeschlagen\n";
  for (1 .. 40) {    # Edge schreibt das Bild verzoegert
    last if -s $png;
    select undef, undef, undef, 0.25;
  }
  die "kein Bild entstanden: $png\n" unless -s $png;
  print "  $png\n";
  return;
}

# absoluter Pfad mit Laufwerk (Git Bash: /c/.. -> C:/..)
sub windows_path {
  my ($file) = @_;
  my $path = $file =~ tr{\\}{/}r;
  $path = File::Spec->rel2abs($path) unless $path =~ /^[A-Za-z]:/;
  return $path =~ s{^/([a-zA-Z])/}{\U$1\E:/}r;
}

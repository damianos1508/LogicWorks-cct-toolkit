#!/usr/bin/perl
# lw-prom: PROM-Typ (wie vom PLA/PROM-Wizard) mit Inhalt aus einer raw-hex-Datei in eine Schaltung einfuegen.
#   perl lw-prom.pl <ziel.cct> <daten.hex> <NAME> <aus.cct> --new --outputs "B0 B1 .." [--inputs "In0 In1 .."] [--order "Bk .."]
#   perl lw-prom.pl <ziel.cct> <daten.hex> <NAME> <aus.cct> --replace
#   perl lw-prom.pl <ziel.cct> <daten.hex> <NAME> <aus.cct> --template DATEI.cct --template-type TYP
# raw-hex: ein Wort je Adresse ab 0, Hexziffern, beliebige Trennzeichen (wie beim Wizard).
#
# --new: PROM-Typ ohne Vorlage. Wortbreite = Zahl der Ausgaenge, eigene Pin-Namen, Rechteck-Symbol wie lw-baustein.
#   --outputs  Ausgangsnamen in Bitreihenfolge (erster = Bit 0 des Worts = erste Datenspalte)
#   --inputs   Adresseingaenge (erster = Adressbit 0), Standard In0..In(n-1) mit 2^n = Zahl der Woerter
#   --order    Reihenfolge der Ausgaenge am Symbol von oben nach unten (Standard: hoechstes Bit oben)
# --replace: <ziel.cct> enthaelt den PROM-Typ NAME schon; nur sein Inhalt wird ersetzt (so wird spaeter ein neuer
#   Mikrocode "gebrannt", ohne an der Schaltung etwas zu aendern).
# --template: ein vom Wizard erzeugter PROM mit gleicher Adress- und Wortbreite und gleich langem Namen. Uebernommen
#   werden Symbol, Pins und Datenkopf; ersetzt werden Name (im Typ und im Symboltitel), Typnummer und Inhalt.
# Danach mit lw-build setzen:  gate MC NAME In0=.. Out0=..
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use LWcct;
use LWlib;
use LWlogic;

use constant SERIAL_BASE => 0x3B000000;

my $usage = 'perl lw-prom.pl <ziel.cct> <daten.hex> <NAME> <aus.cct>'
  . ' --new --outputs ".." | --replace | --template DATEI.cct --template-type TYP';
my %option = LWcct::options($usage, 4, 'new', 'replace', 'outputs=s', 'inputs=s', 'order=s', 'template=s', 'template-type=s');
my ($target_file, $hex_file, $name, $out) = @ARGV;
LWcct::refuse_overwrite($out, $target_file, $hex_file, $option{template});

my $target = LWcct::load($target_file);
my @words  = LWcct::hex_words($hex_file);
my ($raw, $message) = $option{new} ? new_prom() : $option{replace} ? replaced_prom() : prom_from_template();
LWcct::save($out, $raw);
print "geschrieben: $out  ($message\n";

# ---------------------------------------------------------------- --new
sub new_prom {
  my @outputs = split ' ', $option{outputs} // die "--new braucht --outputs \"Namen..\"\n";
  my $bits = 0;
  $bits++ while (1 << $bits) < @words;
  my @inputs = defined $option{inputs} ? split(' ', $option{inputs}) : map { "In$_" } 0 .. $bits - 1;
  my @order  = defined $option{order} ? split(' ', $option{order}) : reverse @outputs;
  die "--inputs: $bits Namen noetig\n" unless @inputs == $bits;
  die "--order: nicht dieselben Namen wie --outputs\n" unless "@{[sort @order]}" eq "@{[sort @outputs]}";
  my $masks = masks(scalar @outputs, $bits);
  my $key   = new_type_key(LWlib::PROM_GROUP);
  my $type  = LWlib::rectangle_type(
    name        => $name,
    key         => $key,
    serial_base => SERIAL_BASE,
    symbol      => LWlib::rectangle_symbol($name, \@inputs, \@order),
    inputs      => [ map { [ $_, '0' ] } @inputs ],
    outputs     => [ map { [ $_, '1' ] } @outputs ],
    attributes  => [
      LWcct::keyed_attr('AutoSym.Right', '8000', "@order"),
      LWcct::keyed_attr('AutoSym.Left',  '8000', "@inputs"),
    ],
    data => LWcct::entry('e', LWlib::blob_entry(LWlogic::prom_header(scalar @outputs, $bits) . $masks)),
  );
  my $message = sprintf "PROM %s [%s] neu: %d Adressleitungen, %d Bit je Wort, %d Worte aus %s)\n  Bit 0..%d: %s",
    $name, $key, $bits, scalar @outputs, scalar @words, $hex_file, $#outputs, "@outputs";
  return (LWlib::insert_types($target, $type), $message);
}

# ---------------------------------------------------------------- --replace
sub replaced_prom {
  my $type = LWcct::type_named($target, $name) or die "PROM-Typ $name nicht in $target_file\n";
  return (LWcct::apply_edits($target->{raw}, content_edit($target, $type)), "PROM $name neu gebrannt aus $hex_file)");
}

# neuer Datenblock eines vorhandenen PROM-Typs: Kopf bleibt, die Masken kommen aus @words
sub content_edit {
  my ($m, $type) = @_;
  my ($outputs, $bits) = prom_size($type);
  my $node = LWlogic::prom_data_node($type);
  my $data = substr(LWcct::blob($m, $node), 0, LWlogic::PROM_HEADER) . masks($outputs, $bits);
  my ($position, $length) = @{ $node->{blob} };
  die "Datenblock hat $length Byte, erwartet " . length($data) . "\n" unless length $data == $length;
  return [ $position, $length, $data ];
}

# Ausgaenge = Pins mit Ausgangsart, die uebrigen sind Adressleitungen (Namen beliebig)
sub prom_size {
  my ($type) = @_;
  my $outputs = grep { $_->{out} } @{ $type->{pins} };
  return ($outputs, @{ $type->{pins} } - $outputs);
}

# ---------------------------------------------------------------- --template
sub prom_from_template {
  my ($file, $template_name) = @option{ 'template', 'template-type' };
  die "Ohne --new oder --replace: --template DATEI.cct --template-type TYP angeben (ein Wizard-PROM mit gleicher Breite)\n"
    unless defined $file && defined $template_name;
  my $source = LWcct::load($file);
  my $type   = LWcct::type_named($source, $template_name) or die "Vorlagentyp $template_name fehlt\n";
  die "Name muss so lang sein wie '$template_name' (" . length($template_name) . " Zeichen), damit der Symboltitel passt\n"
    unless length $name == length $template_name;

  my $node    = $type->{node};
  my ($group) = split ' ', $type->{key};
  my $key     = new_type_key($group);
  my @edits   = (
    content_edit($source, $type),
    title_edit($source, $type),
    LWcct::replace_node(LWcct::required($node, 'j'), LWcct::str_tag('j', $name)),
    LWcct::replace_node(LWcct::required($node, 'U'), LWcct::entry('U', $key)),
    LWcct::replace_node(LWcct::required($node, 'l'), LWcct::entry('l', LWcct::hxs(SERIAL_BASE + time % 0xFFFFFF))),
    map { LWcct::replace_node($_, '') } grep { LWlib::is_library_attribute($_) } LWcct::kids($node, LWcct::ATTRIBUTE),
  );
  my $text = LWcct::apply_edits(LWcct::raw($source, $node), map { [ $_->[0] - $node->{start}, @$_[ 1, 2 ] ] } @edits);
  my ($outputs, $bits) = prom_size($type);
  my $message = sprintf 'PROM %s [%s], %d Adressleitungen, %d Bit je Wort, %d Worte aus %s)',
    $name, $key, $bits, $outputs, scalar @words, $hex_file;
  return (LWlib::insert_types($target, $text), $message);
}

# Name im Symbolbild; er steht dort als letzter Text
sub title_edit {
  my ($m, $type) = @_;
  my $picture = LWcct::required(LWcct::required($type->{node}, 'c'), 'r');
  my $title   = rindex LWcct::blob($m, $picture), $type->{name};
  die "Titel im Symbol nicht gefunden\n" if $title < 0;
  return [ $picture->{blob}[0] + $title, length $name, $name ];
}

# ---------------------------------------------------------------- gemeinsam
sub new_type_key {
  my ($group) = @_;
  die "Typ $name gibt es in $target_file schon\n" if LWcct::type_named($target, $name);
  return LWlib::new_key(LWlib::used_keys($target), $group);
}

sub masks {
  my ($outputs, $bits) = @_;
  die "$hex_file: " . @words . ' Worte, erwartet ' . (1 << $bits) . "\n" unless @words == 1 << $bits;
  die "$hex_file: Wort zu breit fuer $outputs Ausgaenge\n" if grep { $_ >> $outputs } @words;
  return LWlogic::prom_masks($outputs, $bits, @words);
}

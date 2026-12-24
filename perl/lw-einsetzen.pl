#!/usr/bin/perl
# lw-einsetzen: Innenschaltung eines Bausteins durch die oberste Ebene einer anderen Datei ersetzen
#
#   perl lw-einsetzen.pl <huelle.cct> <Typname> <innen.cct> <aus.cct>
#
# Beispiel: eine von Hand neu gezeichnete Innenschaltung in eine Huelle mit fertigem Pruefstand einsetzen, damit der
# Pruefstand genau diese Zeichnung testet.
# Das Symbol des Bausteins bleibt gleich (Pins werden ueber die Port-Namen zugeordnet). Die Typen, die die innen-Datei
# benutzt, werden den Typen der Huelle zugeordnet:
#   - gleicher Typ-Text (ohne Nummer und Datum) -> derselbe Typ (z. B. Port In, Breakouts mit gleichen Signalen),
#   - Unterschaltung (Baustein mit eigener Schaltung) -> gleichnamiger Typ der Huelle (deren Innenleben gilt!),
#   - sonst wird der Typ mit neuer Nummer in die Huelle kopiert (z. B. Breakouts mit anderen Signalen).
# Instanzkopien des Bausteins in der Huelle werden entfernt; danach legt lw-build mit leerem Plan sie neu an.
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use List::Util qw(uniq);
use LWcct;
use LWlib;

LWcct::options('perl lw-einsetzen.pl <huelle.cct> <Typname> <innen.cct> <aus.cct>', 4);
my ($shell_file, $name, $inner_file, $out) = @ARGV;
LWcct::refuse_overwrite($out, $shell_file, $inner_file);

my $shell     = LWcct::load($shell_file);
my $inner     = LWcct::load($inner_file);
my $type      = LWcct::type_named($shell, $name) or die "Typ '$name' nicht in $shell_file\n";
my $old_entry = LWcct::kid($type->{node}, 'E') or die "Typ '$name' hat keine Schaltung\n";
my $new_entry = LWcct::circuit_entry($inner) or die "$inner_file: keine Schaltung\n";

my ($key_in_shell, $copied_types, $count) = map_types();
my @outer = grep { $_->{owner} !~ /^inst:/ } @{ $shell->{circuits} };
my $raw   = LWcct::apply_edits($shell->{raw},
  LWcct::replace_node($old_entry, inner_circuit()),
  LWcct::drop_instance_copies($type->{key}, @outer));
$raw = LWlib::insert_types(LWcct::load_raw($raw, $shell_file), $copied_types) if $copied_types;
LWcct::run_tool('lw-build.pl', LWcct::temp_file('.cct', $raw), LWcct::temp_file('.txt'), $out);
printf "eingesetzt: %s -> %s in %s; Typen: %s\n", $inner_file, $name, $out,
  join(', ', map { "$_ $count->{$_}" } sort keys %$count);

# ---------------------------------------------------------------- Typen zuordnen
# -> (Schluessel innen -> Schluessel in der Huelle, Text der zu kopierenden Typen, Anzahl je Art der Zuordnung)
sub map_types {
  my %same_text;    # Typ-Text -> Schluessel in der Huelle
  $same_text{ comparable_text($shell, $_) } //= $_->{key} for grep { !LWcct::is_subcircuit($_) } LWcct::types($shell);
  my $used = LWlib::used_keys($shell);
  my (%key_of, %count);
  my $copied = '';
  for my $key (uniq map { $_->{type} } LWcct::devices($inner->{top})) {
    my $type = $inner->{types}{$key} or die "Typ $key fehlt in $inner_file\n";
    if (LWcct::is_subcircuit($type)) {
      $key_of{$key} = matching_subcircuit($type)->{key};
      $count{Unterschaltung}++;
      next;
    }
    my $text = comparable_text($inner, $type);
    if ($same_text{$text}) {
      $key_of{$key} = $same_text{$text};
      $count{gleich}++;
      next;
    }
    my ($group) = split ' ', $key;
    $key_of{$key} = $same_text{$text} = LWlib::new_key($used, $group);
    $copied .= LWcct::raw($inner, $type->{node}) =~ s/\(U[0-9A-F]+ [0-9A-F]+\)/(U$key_of{$key})/r;
    $count{kopiert}++;
  }
  return (\%key_of, $copied, \%count);
}

# Typ-Text ohne Nummer und Datum
sub comparable_text {
  my ($m, $type) = @_;
  return LWcct::raw($m, $type->{node}) =~ s/\(U[0-9A-F]+ [0-9A-F]+\)//r =~ s/\(l[0-9A-F]+\)//r;
}

sub matching_subcircuit {
  my ($type) = @_;
  my @same = grep { $_->{name} eq $type->{name} && LWcct::is_subcircuit($_) } LWcct::types($shell);
  die "Unterschaltung '$type->{name}' fehlt in der Huelle (oder mehrfach)\n" unless @same == 1;
  die "Unterschaltung '$type->{name}': Pins in Huelle und innen-Datei verschieden\n"
    unless LWlib::pin_layout($same[0]) eq LWlib::pin_layout($type);
  return $same[0];
}

# ---------------------------------------------------------------- Innenschaltung anpassen
# Text der Schaltung mit Typ-Schluesseln der Huelle, ohne Instanzkopien und mit dem Kopf einer Unterschaltung
sub inner_circuit {
  my @edits;
  for my $device (LWcct::devices($inner->{top})) {
    my $key = LWcct::kid($device->{node}, 'X');
    push @edits, LWcct::replace_node($key, "(X$key_in_shell->{ $device->{type} })", $new_entry->{start});
    push @edits, map { LWcct::replace_node($_, '', $new_entry->{start}) } LWcct::kids($device->{node}, 'E');
  }
  return LWcct::apply_edits(LWcct::raw($inner, $new_entry), @edits, head_edits(), attribute_edits());
}

# Kopf wie bei einer Unterschaltung: (G0), (2(GC0)), ohne Fenster-Eintrag (b ...). Sonst oeffnet LogicWorks die Datei
# in dieser Ebene (die innen-Datei war beim Speichern das offene Fenster: (G400)/(G4400), (2(GC8)), (b Fensterlage)).
sub head_edits {
  my %replacement = (G => '(G0)', 2 => '(2(GC0))', b => '');
  my @edits;
  for my $kid (@{ $new_entry->{kids} }) {
    my $text = $kid->{tag} eq '1' ? view_without_window(LWcct::raw($inner, $kid)) : $replacement{ $kid->{tag} };
    push @edits, LWcct::replace_node($kid, $text, $new_entry->{start}) if defined $text;
  }
  return @edits;
}

# Ansicht ohne Fensterdaten: ({ offen und die Rechtecke [ \ ] _ entfallen, Seite und Seitenzahl werden 0
sub view_without_window {
  my ($view) = @_;
  my $rectangle = qr/(?:-?[0-9A-F]+ ){3}-?[0-9A-F]+/;
  $view =~ s/\(\{[0-9A-F]+\)//;
  $view =~ s/\([\[\\\]_]$rectangle\)//g;
  $view =~ s/\(\^$rectangle\)(?=\(H64\))/(^0 0 0 0)/;
  $view =~ s/\(\xA0[0-9A-F]+ [0-9A-F]+\)(?=\)+$)/(\xA00 0)/;
  return $view;
}

# Ebenen-Attribute (Name .1B mit Kennung G41810, Pfad .1C, Zeitstempel ...) aus der bisherigen Typ-Schaltung uebernehmen
sub attribute_edits {
  my ($first, @others) = LWcct::kids($new_entry, LWcct::ATTRIBUTE) or return;
  my $old = join '', map { LWcct::raw($shell, $_) } LWcct::kids($old_entry, LWcct::ATTRIBUTE);
  return (
    LWcct::replace_node($first, $old, $new_entry->{start}),
    map { LWcct::replace_node($_, '', $new_entry->{start}) } @others,
  );
}

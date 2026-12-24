package LWunion;
# Verbundene Mengen (Union-Find): welche Netze, Leitungsstuecke oder Pins haengen zusammen?
use strict;
use warnings;

sub new { return bless {}, $_[0] }

# Vertreter der Menge, zu der $item gehoert; ein neues $item bildet eine eigene Menge
sub find {
  my ($self, $item) = @_;
  my $root = $item;
  $root = $self->{$root} while defined $self->{$root} && $self->{$root} ne $root;
  while ($item ne $root) {
    ($item, $self->{$item}) = ($self->{$item}, $root);
  }
  return $self->{$root} = $root;
}

sub join_sets {
  my ($self, $first, $second) = @_;
  $self->{ $self->find($first) } = $self->find($second);
  return;
}

1;

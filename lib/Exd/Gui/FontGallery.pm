package Exd::Gui::FontGallery;

use v5.40.0;

use strict;
use warnings;
use utf8;

use Moo;

has app => (is => 'ro', required => 1);
has _window => ( is => 'rw', );

sub start($self) {
    my $window = Gtk4::Window->new;
    $self->_window($window);
    $window->set_default_size( 650, 600 );
    $window->set_title('Font gallery');
    $window->set_transient_for( $self->app->window );
    $window->present;
}
1;

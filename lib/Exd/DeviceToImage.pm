package Exd::DeviceToImage;

use v5.40.0;

use strict;
use warnings;

use Moo;

use GD::Image;
use Path::Tiny;

has output_file => (
    is       => 'ro',
    required => 1,
);

has current_image => ( is => 'rw', );

sub image( $self, $image ) {
    $image->grayscale;
    my $current_image = $self->current_image;

    if ( !defined $current_image ) {
        $self->current_image($image);
        return;
    }

    my $new_current = GD::Image->new( $current_image->width,
        $current_image->height + $image->height );

    $new_current->copy( $current_image, 0, 0, 0, 0,
        $current_image->width, $current_image->height);
    $new_current->copy( $image, 0, $current_image->height, 0, 0,
        $image->width, $image->height );
    $self->current_image($new_current);
}

sub print($self) {
    path($self->output_file)->spew_raw($self->current_image->png);
}

sub lf {
}

sub serialize($self) {
    my $hash = {%$self};
    $hash->{type} = 'image';
    return $hash;
}
1;

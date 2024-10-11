package Exd::Utils;

use v5.40.0;

use strict;
use warnings;
use Path::Tiny;

sub get_gd_image($file) {
    $file = path($file);
    my ($extension) = $file =~ /\.(.*?)$/;
    my $tempdir     = Path::Tiny->tempdir;
    my $new_image   = $tempdir->child( 'image.' . $extension );
    die 'Could not use the convert command'
      if system 'convert', $file, '-background', 'white', '-alpha', 'remove',
      $new_image;
    $file = $new_image;
    my $image;
    if ( $file =~ /\.png$/ ) {
        $image = GD::Image->newFromPng( $file . '' );
    }
    elsif ( $file =~ /\.jpg$/ ) {
        $image = GD::Image->newFromJpeg( $file . '' );
    }
    else {
        die "$image format not recognized";
    }
    return $image;
}
1;

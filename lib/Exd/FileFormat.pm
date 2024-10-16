package Exd::FileFormat;

use v5.40.0;

use strict;
use warnings;
use utf8;

use Moo;
use Path::Tiny;
use Archive::Zip;

use Digest::SHA qw/sha256_hex/;

has dir => ( is => 'rw' );

sub new_tmp($class) {
    my $tempdir = Path::Tiny->tempdir();
    return $class->new( dir => $tempdir );
}

has _images_dir => ( is => 'lazy' );

sub _build__images_dir($self) {
    my $dir = $self->dir;
    my $images = $dir->child('images');
    $images->mkpath;
    return $images;
}

sub add_png_image( $self, $file_contents ) {
    my $sha_image = sha256_hex($file_contents);
    $self->_images_dir->child("$sha_image.png")->spew_raw($file_contents);
}

sub get_image( $self, $sha ) {
    return $self->_images_dir->child("$sha.png");
}

sub get_script($self) {
    return $self->dir->child('script.pl')->slurp_raw;
}

sub set_script( $self, $script_contents ) {
    return $self->dir->child('script.pl')->spew_raw($script_contents);
}

sub to_zip($self) {
    my $zip = Archive::Zip->new;
    $self->dir->visit(
        sub( $path, $state ) {
            return if $path->is_dir;
            my $path_relative = $path->relative( $self->dir );
            $zip->addFile( $path, $path_relative );
        },
        { recurse => 1 }
    );
    return $zip;
}

sub from_zip_file( $class, $zip_file ) {
    my $tempdir = Path::Tiny->tempdir();
    my $zip     = Archive::Zip->new($zip_file);
    $zip->extractTree( '.', $tempdir );
    return $class->new( dir => $tempdir );
}

sub execute( $self, $printer ) {
    my $script = $self->get_script;
    my $sub =
      eval
'use v5.40.0; use strict; use warnings; use utf8; no Carp::Always; use Cairo; use Pango;'
      . $script;
    if ($@) {
        die $@;
    }
    $sub->($self, $printer);
}

sub save( $self, $output_file ) {
    $self->to_zip->writeToFileNamed($output_file);
}
1;

package Exd::FileFormat;

use v5.40.0;

use strict;
use warnings;
use utf8;

use Moo;
use Path::Tiny;
use Archive::Zip;

use Exd::Utils;

use Digest::SHA qw/sha256_hex/;

use Exd::FileFormat::DB;
use Exd::FileFormat::Fontconfig;

has dir => ( is => 'rw' );
has fontconfig => (is => 'lazy');
has dbh => (is => 'lazy');

sub _build_fontconfig($self) {
    return Exd::FileFormat::Fontconfig->new(exd => $self);
}

sub new_tmp($class) {
    my $tempdir = Path::Tiny->tempdir();
    return $class->new( dir => $tempdir );
}

has _images_dir => ( is => 'lazy' );

sub _build__images_dir($self) {
    my $dir    = $self->dir;
    my $images = $dir->child('images');
    $images->mkpath;
    return $images;
}

sub add_png_image( $self, $file_contents, $label = '' ) {
    my $sha_image = sha256_hex($file_contents);
    my $file = $self->_images_dir->child("$sha_image.png");
    $file->spew_raw($file_contents);
    if ( defined $label && '' . $label ) {
        $self->_register_label( $label, $sha_image );
    }
}

sub _image_hashes($self) {
    my $glob = ( '' . $self->_images_dir ) . '/*.png';
    my @images = glob( $glob );
    @images = map {
        my $image = path($_);
        $image = $image->basename;
        $image =~ s/\.png$//r;
    } @images;
    return \@images;
}

sub image_hashes_to_label($self) {
    my %images;
    for my $image_hash ( $self->_image_hashes->@* ) {
        my $dbh    = $self->dbh;
        my $hashes = $dbh->selectall_arrayref(
            'SELECT label FROM label_to_image_hash WHERE hash = ?',
            {Slice => {}}, $image_hash );
        $images{$image_hash} = [ sort { $a cmp $b } map { $_->{label} } @$hashes ];
    }
    return \%images;
}

sub _build_dbh($self) {
    return Exd::FileFormat::DB->connect( $self );
}

sub _register_label( $self, $label, $sha_image ) {
    my $dbh = $self->dbh;
    eval {
        $dbh->do(
            'INSERT INTO label_to_image_hash (label, hash) VALUES (?, ?);',
            {}, $label, $sha_image );
    };
    if ($@) {
        warn $@;
    }
}

sub get_image_gd_from_label ( $self, $label ) {
    return $self->get_image_gd( $self->_get_hash_from_label($label) );
}

sub _get_hash_from_label($self, $label) {
    my $dbh = $self->dbh;
    my $row = $dbh->selectrow_hashref(
        'SELECT hash FROM label_to_image_hash WHERE label = ?',
        {}, $label );
    die 'No such image in file' if !defined $row || !defined $row->{hash};
    return $row->{hash};
}

sub get_image_from_label ( $self, $label ) {
    return $self->get_image( $self->_get_hash_from_label($label) );
}

sub get_image( $self, $sha ) {
    return $self->_images_dir->child("$sha.png");
}

sub get_image_gd ( $self, $sha ) {
    return Exd::Utils::get_gd_image( $self->get_image($sha) );
}

sub get_script($self) {
    return $self->dir->child('script.pl')->slurp_utf8;
}

sub set_script( $self, $script_contents ) {
    return $self->dir->child('script.pl')->spew_utf8($script_contents);
}

sub to_zip($self) {
    my $zip = Archive::Zip->new;
    $self->dir->visit(
        sub( $path, $state ) {
            return if $path->is_dir;
            my $path_relative = $path->relative( $self->dir );
            $zip->addFile( ''.$path, ''.$path_relative );
        },
        { recurse => 1 }
    );
    return $zip;
}

sub from_zip_file( $class, $zip_file ) {
    my $tempdir = Path::Tiny->tempdir();
    say 'hola';
    my $zip     = Archive::Zip->new($zip_file);
    $zip->extractTree( '', $tempdir );
    say 'adios';
    return $class->new( dir => $tempdir );
}

sub execute( $self, $printer ) {
    my $script = $self->get_script;
    $self->dbh;
    my $sub =
      eval
'use v5.40.0; use strict; use warnings; use utf8; no Carp::Always; use Cairo; use Pango;'
      . $script;
    if ($@) {
        die $@;
    }
    $self->fontconfig->set_current;
    $sub->( $self, $printer );
}

sub save( $self, $output_file ) {
    $self->to_zip->writeToFileNamed($output_file);
}
1;

package Exd::DeviceToBluetooth;

use v5.40.0;

use strict;
use warnings;

use Moo;

use GD::Image;
use Path::Tiny;
use Printer::ESCPOS;
use Exd::DeviceToRawFile;
use Net::Bluetooth;

has address => (
    is       => 'ro',
    required => 1,
);

has port => (
    is       => 'ro',
    required => 1,
);

has _guts_device => ( is => 'rw' );

has _tempdir => ( is => 'rw', );

sub _device($self) {
    if ( !defined $self->_guts_device ) {
        $self->_tempdir( Path::Tiny->tempdir );
        $self->_guts_device(
            Exd::DeviceToRawFile->new(
                output_file => $self->_tempfile,
            )
        );
    }
    return $self->_guts_device;
}

sub _tempfile($self) {
    my $tempdir = $self->_tempdir;
    return $tempdir->child('tmp.escpos');
}

sub _build__guts_device($self) {
    my $device = Printer::ESCPOS->new(
        driverType     => 'File',
        deviceFilePath => $self->output_file,
    );
}

sub image( $self, $image ) {
    $self->_device->image($image);
}

sub lf($self) {
    $self->_device->lf;
}

sub print($self) {
    $self->_device->print;
    $self->_guts_device(undef);
    my $obj = Net::Bluetooth->newsocket('RFCOMM');
    if ( 0 != $obj->connect( $self->address, $self->port ) ) {
        die 'Unable to connect to bluetooth';
    }
    my $fh = $obj->perlfh;
    print $fh path( $self->_tempfile )->slurp_raw;
}
1;

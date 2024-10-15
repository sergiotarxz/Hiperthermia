package Exd::DeviceToRawFile;

use v5.40.0;

use strict;
use warnings;

use Moo;

use GD::Image;
use Path::Tiny;
use Printer::ESCPOS;

has output_file => (
    is       => 'ro',
    required => 1,
);

has _guts_device => (
    is => 'lazy'
);

sub _build__guts_device($self) {
    my $device = Printer::ESCPOS->new(
        driverType     => 'File',
        deviceFilePath => $self->output_file,
    );
}

sub image( $self, $image ) {
    eval {
        $self->_guts_device->printer->image($image);
    };
    if ($@) {
        die 'Unable to write to file does ' . $self->output_file . " exist?, error: $@.";
    }
}

sub lf($self) {
    eval {
        $self->_guts_device->printer->lf;
    };
    if ($@) {
        die 'Unable to write to file does ' . $self->output_file . " exist?, error: $@.";
    }
}

sub print($self) {
    eval {
        $self->_guts_device->printer->print;
    };
    if ($@) {
        die 'Unable to write to file, does ' . $self->output_file . " exist?, error: $@.";
    }
}

sub serialize($self) {
    my $hash = {%$self};
    delete $hash->{_guts_device};
    $hash->{type} = 'file';
    return $hash;
}
1;

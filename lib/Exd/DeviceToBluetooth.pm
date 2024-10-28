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
use Exd::DB;

has address => (
    is       => 'ro',
    required => 1,
);

has port => (
    is       => 'ro',
    required => 1,
);

has name => ( is => 'ro', );

has _guts_device => ( is => 'rw' );

has _tempdir   => ( is => 'rw', );
has _bluetooth => ( is => 'lazy' );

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

sub _build__bluetooth($self) {
    my $obj = Net::Bluetooth->newsocket('RFCOMM');
    $self->_try_to_connect($obj);
    return $obj;
}

sub _obj($self) {
    return $self->_bluetooth;
}

sub print($self) {
    $self->_device->print;
    $self->_guts_device(undef);
    my $obj = $self->_obj;
    local $| = 1;
    my $fh = $obj->perlfh;
    print $fh path( $self->_tempfile )->slurp_raw;
    $fh->flush;
    close $fh;
}

sub _try_to_connect( $self, $obj, $retries = 3 ) {
    if ( 0 == $obj->connect( $self->address, $self->port ) ) {
        return;
    }
    if ( $retries == 0 ) {
        die 'Unable to connect to bluetooth';
    }
    sleep 1;
    return $self->_try_to_connect( $obj, $retries - 1 );
}

sub serialize($self) {
    my $hash = {};
    $hash->{address} = $self->address;
    $hash->{port}    = $self->port;
    if ( defined $self->name ) {
        $hash->{name} = $self->name;
    }
    $hash->{type} = 'bluetooth';
    return $hash;
}

sub devices_from_cache($class) {
    my $dbh     = Exd::DB->connect;
    my @devices = map {
        $class->new($_)
    } $dbh->selectall_arrayref(
        'SELECT address, name, port FROM cached_bluetooth_printers;',
        { Slice => {} } )->@*;
    return \@devices;
}

sub cache_printers( $class, $devices ) {
    if ( scalar @$devices == 0 ) {
        return;
    }
    my $insert_query =
      'INSERT INTO cached_bluetooth_printers (address, name, port) VALUES ';
    for ( my $i = 0 ; $i < scalar @$devices ; $i++ ) {
        $insert_query .= ' (?, ?, ?),';
    }
    $insert_query =~ s/,$/;/;
    my $dbh = Exd::DB->connect;
    $dbh->begin_work;
    my @params = map { $_->address, $_->name, $_->port } @$devices;
    eval {
        $dbh->do('DELETE FROM cached_bluetooth_printers;');
        $dbh->do( $insert_query, {}, @params );
        $dbh->commit;
    };
    if ($@) {
        $dbh->rollback;
        warn "ROLLING BACK: $@";
    }
}
1;

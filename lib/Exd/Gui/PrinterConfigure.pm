package Exd::Gui::PrinterConfigure;

use v5.40.0;

use strict;
use warnings;

use Moo;
use Glib;
use Glib::IO;
use Glib::Object::Introspection;
use JSON;

use Net::Bluetooth qw//;

use Exd::DeviceToBluetooth;
use Exd::DeviceToRawFile;
use Exd::DeviceToCatPrinter;

has app                 => ( is => 'ro', required => 1 );
has instance            => ( is => 'ro', required => 1 );
has on_close            => ( is => 'ro', required => 1 );
has _pid_daemon         => ( is => 'rw' );
has _read_from_daemon   => ( is => 'rw' );
has _write_to_app       => ( is => 'rw' );
has _select             => ( is => 'lazy', );
has _window             => ( is => 'rw' );
has _bluetooth_printers => ( is => 'rw', default => sub { [] } );
has _usb_printers       => ( is => 'rw', default => sub { [] } );
has _cat_printers       => ( is => 'rw', default => sub { [] } );
has _stop_timeout                        => ( is => 'rw' );
has _show_cat_printer_experimental_error => ( is => 'rw' );

sub _build__select($self) {
    return IO::Select->new;
}

sub _read_bluetooth_printers($self) {
    my @fhs = $self->_select->can_read(0);
    for my $fh (@fhs) {
        $fh->blocking(0);
        while ( defined( my $line = <$fh> ) ) {
            my @return = map { $self->app->device_hash_to_object($_) }
              @{ JSON::from_json($line) };
            $self->_bluetooth_printers( \@return );
            Exd::DeviceToBluetooth->cache_printers(
                $self->_bluetooth_printers );
        }
    }
}

sub _usb_printer_print_to_box( $self, $device, $box ) {
    my $window = $self->_window;
    my $button = Gtk4::Button->new_with_label( $device->output_file );
    $button->signal_connect(
        'clicked',
        sub {
            $self->instance->device($device);
            $window->close;
        }
    );
    $box->append($button);
}

sub _cat_printer_print_to_box( $self, $device, $box ) {
    my $window = $self->_window;
    my $button = Gtk4::Button->new_with_label( $device->tx );
    $button->signal_connect(
        'clicked',
        sub {
            $self->instance->device($device);
            $window->close;
        }
    );
    $box->append($button);
}

sub _bluetoth_printer_print_to_box( $self, $device, $box ) {
    my $window = $self->_window;
    my $button =
      Gtk4::Button->new_with_label( $device->name . ':' . $device->address );
    $button->signal_connect(
        'clicked',
        sub {
            $self->instance->device($device);
            $window->close;
        }
    );
    $box->append($button);
}

sub _read_usb_printers($self) {
    my @printers = map { Exd::DeviceToRawFile->new( output_file => $_ ) }
      glob '/dev/usb/lp*';
    $self->_usb_printers( \@printers );
}

sub _device_api( $self, $path ) {
    my $session = Net::DBus->system( private => 1 );
    my $service = $session->get_service('org.bluez');
    return $service->get_object( $path, 'org.bluez.Device1' );
}

has _pid_read_special_cat_printer => ( is => 'rw' );

sub _try_to_connect_difficult_cat_printer_devices( $self, $key, $device ) {
    if (   defined $device
        && defined $device->{name}
        && $device->{Name} eq 'SC05-6F4C' )
    {
        my $device_api = $self->_device_api($key);
        if ( $device_api->Connected ) {
            return;
        }
        $device_api->get_service->get_bus->get_connection->disconnect;
        if ( defined $self->_pid_read_special_cat_printer && kill 0,
            $self->_pid_read_special_cat_printer )
        {
            # Ignoring if there is a fork running.
            return;
        }
        $self->_pid_read_special_cat_printer(fork);
        if ( !$self->_pid_read_special_cat_printer ) {
            my $device_api = $self->_device_api($key);
            eval {
                $device_api->Pair;
                sleep 1;
            };
            if ($@) {
                warn $@;
            }
            $device_api->get_service->get_bus->get_connection->disconnect;
            exit;
        }
    }
}

sub _read_cat_printers($self) {
    my $session                  = Net::DBus->system( private => 1 );
    my $service                  = $session->get_service('org.bluez');
    my $path                     = '/';
    my $object_manager_interface = 'org.freedesktop.DBus.ObjectManager';
    my $object = $service->get_object( $path, $object_manager_interface );
    use Data::Dumper;
    my $device_path = '/org/bluez/hci0';
    $service->get_object( $device_path, 'org.bluez.Adapter1' )->StartDiscovery;
    $service->get_object( $device_path, 'org.bluez.Adapter1' )
      ->SetDiscoveryFilter( { Transport => Net::DBus::dbus_string('le') } );
    my $items = $object->GetManagedObjects;
    $object->get_service->get_bus->get_connection->disconnect;

    my %devices;
    for my $key ( keys %$items ) {
        my $device = $items->{$key}{'org.bluez.Device1'};
        my $item   = $items->{$key}{'org.bluez.GattCharacteristic1'};

        {
            next if defined $item;
            $self->_try_to_connect_difficult_cat_printer_devices( $key,
                $device );
        }
        if ( !defined $item ) {
            next;
        }
        if ( $item->{UUID} eq '0000ae01-0000-1000-8000-00805f9b34fb' ) {
            my ($device) = $key =~ /dev_(.*?)\//;
            $devices{$device}{tx} = $key;
        }
        if ( $item->{UUID} eq '0000ae02-0000-1000-8000-00805f9b34fb' ) {
            my ($device) = $key =~ /dev_(.*?)\//;
            $devices{$device}{rx} = $key;
        }
    }
    $self->_cat_printers(
        [
            map {
                Exd::DeviceToCatPrinter->new( tx => $_->{tx}, rx => $_->{rx} )
            }
            sort { $a->{tx} cmp $b->{tx} }
            grep { defined $_->{rx} && defined $_->{tx} }
            map  { $devices{$_} } keys %devices
        ]
    );
}

sub start($self) {
    $self->_start_daemon_bluetooth_search;
    my $parent_window = $self->instance->window;
    my $window        = Gtk4::Window->new;
    $self->_window($window);
    $window->set_default_size( 600, 600 );
    $window->signal_connect(
        'close-request',
        sub {
            $self->_on_close;
            return 0;
        }
    );
    $window->set_title('Printer Selection');
    $window->set_child( Gtk4::Label->new('Searching for printers...') );
    $self->_select->add( $self->_read_from_daemon );
    $self->_bluetooth_printers( Exd::DeviceToBluetooth->devices_from_cache );
    Glib::Timeout->add(
        1000,
        sub {
            return 0 if $self->_stop_timeout;
            eval {
                $self->_read_usb_printers;
                eval { $self->_read_cat_printers; };
                if ($@) {
                    if ( !$self->_show_cat_printer_experimental_error ) {
                        warn "Unable to read Cat-Printers"
                          . " (Maybe you need bluez experimental): $@";
                    }
                    $self->_show_cat_printer_experimental_error(1);
                }
                $self->_read_bluetooth_printers;
                $self->_update_box;
            };
            if ($@) {
                warn $@;
            }
            return 1;
        }
    );
    $window->present;
    $window->set_transient_for( $self->instance->window );
}

sub _update_box($self) {
    my $window             = $self->_window;
    my $box                = Gtk4::Box->new( 'vertical', 10 );
    my $bluetooth_printers = $self->_bluetooth_printers;
    for my $device ( $bluetooth_printers->@* ) {
        $self->_bluetoth_printer_print_to_box( $device, $box );
    }
    for my $device ( $self->_usb_printers->@* ) {
        $self->_usb_printer_print_to_box( $device, $box );
    }
    for my $device ( $self->_cat_printers->@* ) {
        $self->_cat_printer_print_to_box( $device, $box );
    }
    $window->set_child($box);
}

sub _start_daemon_bluetooth_search($self) {
    my ( $read, $write );
    pipe $read, $write;
    $self->_read_from_daemon($read);
    $self->_write_to_app($write);
    my $pid = fork;
    if ( !$pid ) {
        close $read;
        while (1) {
            $self->_daemon_bluetooth_search_iteration;
        }
        exit 0;
    }
    close $write;
    $self->_pid_daemon($pid);
}

sub _daemon_bluetooth_search_iteration($self) {

    #    say 'Listing bluetooth devices';
    if ( !kill 0, $self->app->parent_pid ) {
        say 'Parent died at bluetooth search iteration, exiting...';
        exit 1;
    }
    my $devices = Net::Bluetooth::get_remote_devices;
    my @return;
    for my $address ( keys %$devices ) {
        next if $devices->{$address} eq 'SC05-6F4C';
        say
"Detected $devices->{$address}:$address, looking if it supports Serial Port...";
        my $search = Net::Bluetooth::sdp_search( $address, "1101", "" );
        if ( defined $search && defined $search->{RFCOMM} ) {
            say
"$devices->{$address}:$address supports Serial Port and may be a printer, the port is:  $search->{RFCOMM}";
            say $devices->{$address};
            push @return,
              Exd::DeviceToBluetooth->new(
                name    => $devices->{$address},
                address => $address,
                port    => $search->{RFCOMM}
              );
        }
    }

    #    say 'Finishing listing bluetooth devices';
    @return = map { $_->serialize } sort { $a->name cmp $b->name } @return;
    $self->_write_to_app->say( JSON::to_json( \@return ) );
    $self->_write_to_app->flush;

}

sub _on_close($self) {
    $self->_stop_timeout(1);
    kill 'KILL', $self->_pid_daemon;
    waitpid $self->_pid_daemon, 0;
    $self->on_close->();
    say 'Finished printer select daemon';
}
1;

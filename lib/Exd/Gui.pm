package Exd::Gui;

use v5.40.0;

use strict;
use warnings;
use utf8;

use Data::Dumper;

use Moo;

use Glib;
use Glib::IO;
use Glib::Object::Introspection;
use Path::Tiny;
use GD::Image;
use Mojo::UserAgent;

use IO::Select;
use Capture::Tiny qw/capture/;
use Exd::Printer;
use Exd::DeviceToBluetooth;
use Exd::DeviceToImage;
use Exd::FileFormat;
use Exd::Gui::PrinterConfigure;
use Exd::Gui::FontGallery;
use Exd::Gui::Instance;
use Exd;

use JSON;
use Net::DBus;

Glib::Object::Introspection->setup(
    basename => 'Gtk',
    version  => '4.0',
    package  => 'Gtk4',
);

Glib::Object::Introspection->setup(
    basename => 'Gdk',
    version  => '4.0',
    package  => 'Gdk',
);

Glib::Object::Introspection->setup(
    basename => 'GdkWayland',
    version  => '4.0',
    package  => 'GdkWayland',
);

Glib::Object::Introspection->setup(
    basename => 'GtkSource',
    version  => '5',
    package  => 'Gtk4::Source',
);

Glib::Object::Introspection->setup(
    basename => 'Adw',
    version  => '1',
    package  => 'Adw',
);

has _app => ( is => 'rw', );

has _select => ( is => 'lazy', );

has _read_from_script => ( is => 'rw' );
has _read_from_parent => ( is => 'rw' );
has _write_to_parent  => ( is => 'rw' );
has _write_to_script  => ( is => 'rw' );

has _last_script_run_pid => ( is => 'rw', );

has _last_script_run_device => ( is => 'rw', );

has _last_script_run_verbose => ( is => 'rw', );

has _last_save_pid       => ( is => 'rw' );
has _last_save_dest_file => ( is => 'rw' );
has _first_time          => ( is => 'rw', default => sub { 1 } );
has _last_instance_id    => ( is => 'rw', default => sub { 0 } );
has parent_pid           => ( is => 'rw' );
has instances            => ( is => 'rw', default => sub { return {} } );
has _gresources_path     => ( is => 'lazy', );
has _exd                 => ( is => 'lazy' );

sub _build__gresources_path($self) {
    my $root       = Exd->root;
    my $gresources = $root->child('resources.gresource');
    0 == system( 'which',                  'glib-compile-resources' )
      && system( 'glib-compile-resources', $root->child('resources.xml') );
    if ( !-e $gresources ) {
        {
            die 'No gresources';
        }
    }
    return $gresources;
}

sub start($self) {
    Glib::IO::resources_register(
        Glib::IO::Resource::load( $self->_gresources_path ) );
    my $app = Adw::Application->new( 'me.sergiotarxz.Exd', [qw/handles-open/] );
    my $bus = Net::DBus->session;
    my $started = 0;
    eval {
        $bus->get_service('me.sergiotarxz.Exd');
        $started = 1;
    };
    $self->_daemon_runner if !$started;
    $self->_app($app);
    my $arguments = [];
    $app->signal_connect(
        startup => sub {
            $self->_startup;
        }
    );
    $app->signal_connect(
        open => sub( $app, $files, $n_files, $hint ) {
            if ( $n_files > 0 ) {
                $self->_get_first_file($files);
            }
        }
    );
    $app->signal_connect(
        activate => sub {
            $self->_activate(undef);
        }
    );
    $app->run( [ $0, @ARGV ] );
}

sub _startup($self) {
    my $app = $self->_app;
}

sub send_packet_to_daemon( $self, $instance, $packet ) {
    $packet->{instance_id} = $instance->instance_id;
    $self->_write_to_script->say( JSON::to_json($packet) );
    $self->_write_to_script->flush;
}

sub send_packet_check_if_activated( $self, $instance, $uuid ) {
    $self->send_packet_to_daemon(
        $instance,
        {
            type => 'check-activated',
            data => {
                uuid => $uuid,
            }
        }
    );
}

sub _daemon_runner($self) {
    my ( $read_from_script, $write_to_parent );
    my ( $read_from_parent, $write_to_script );
    pipe $read_from_script, $write_to_parent;
    pipe $read_from_parent, $write_to_script;
    binmode $write_to_parent, ':utf8';
    binmode $write_to_script, ':utf8';
    say 'Creating daemon';
    $self->_select->add($read_from_script);
    $self->_read_from_script($read_from_script);
    $self->_read_from_parent($read_from_parent);
    $self->_write_to_parent($write_to_parent);
    $self->_write_to_script($write_to_script);
    my $pid = fork;

    if ( !$pid ) {
        close $read_from_script;
        close $write_to_script;
        while (1) {
            my $fh   = $self->_read_from_parent;
            my $line = <$fh>;
            if ( defined $self->parent_pid && !kill 0, $self->parent_pid ) {
                say 'Parent died at main fork loop, exiting...';
                exit 1;
            }
            my $packet = JSON::from_json($line);
            ( my $instance_id = $packet->{instance_id} )
              // die "No instance id received: $line.";
            if ( $packet->{type} eq 'run_script' ) {
                $self->_on_run_script_packet( $instance_id, $packet->{data} );
                next;
            }
            if ( $packet->{type} eq 'save' ) {
                $self->_on_save_packet( $instance_id, $packet->{data} );
                next;
            }
            if ( $packet->{type} eq 'parent-pid' ) {
                $self->parent_pid( $packet->{data} );
                say 'Got parent pid ' . $self->parent_pid;
                next;
            }

            if ( $packet->{type} eq 'font-scan' ) {
                next;
            }
            if ( $packet->{type} eq 'check-activated' ) {
                $self->_on_check_activated( $instance_id, $packet->{data} );
                next;
            }
            if ( $packet->{type} eq 'get-price' ) {
                $self->_on_get_price($instance_id);
                next;
            }
            warn 'Packet not recognized: ' . Data::Dumper::Dumper $packet;
        }
        exit;
    }
    close $read_from_parent;
}

sub _build__exd($self) {
    require Exd;
    return Exd->new;
}

sub _on_get_price( $self, $instance_id ) {
    my $pid = fork;
    if ( !$pid ) {
        eval {
            my $ua = Mojo::UserAgent->new;
            my $url =
              $self->_exd->licenser_server . '/price/' . $self->_exd->uuid;
            my $price_json = $ua->get($url)->result->json;
            if ( !defined $price_json ) {
                warn 'Server error retrieving price';
                exit;
            }
            my ( $price, $discount, $starting_price ) =
              $price_json->@{ 'price', 'discount', 'starting_price' };
            $self->send_packet_to_window(
                $instance_id,
                {
                    type => 'price',
                    data => {
                        price          => $price,
                        discount       => $discount,
                        starting_price => $starting_price,
                    }
                }
            );
            exit;
        };
        if ($@) {
            warn $@;
            exit;
        }
    }
}

sub _on_check_activated( $self, $instance_id, $data ) {
    my $pid = fork;
    if ( !$pid ) {
        while (1) {
            eval {
                my $url =
                    $self->_exd->licenser_server
                  . '/get_paid/'
                  . $self->_exd->uuid;
                my $ua        = Mojo::UserAgent->new;
                my $activated = $ua->get($url)->result->json;
                if ($activated) {
                    say 'Program sucessfully activated, thank you!';
                    $self->_exd->activate_license;
                    $self->send_packet_to_window(
                        $instance_id,
                        {
                            type => 'activated!',
                        }
                    );
                    exit;
                }
            };
            if ($@) {
                warn $@;
            }
            sleep 5;
            if ( !kill 0, $self->parent_pid ) {
                exit;
            }
        }
        exit;
    }
}

sub send_packet_to_window( $self, $instance_id, $packet ) {
    $packet->{instance_id} = $instance_id;
    $self->_write_to_parent->say( JSON::to_json($packet) );
    $self->_write_to_parent->flush;

}

sub _on_save_packet( $self, $instance_id, $json ) {
    my ( $exd_dir, $dest_file ) = $json->@{qw/exd_dir dest_file/};
    if ( $self->_last_save_pid ) {
        if ( $self->_last_save_dest_file eq $dest_file ) {
            kill 'KILL', $self->_last_save_pid;
        }
        else {
            # Blocking is bad, use a hash of pids instead in the future.
            waitpid $self->_last_save_pid, 0;
        }
    }
    my $new_pid = fork;
    if ( !$new_pid ) {
        eval {
            my $exd = Exd::FileFormat->new( dir => path($exd_dir) );
            $self->_save( $instance_id, $exd, $dest_file );
        };
        if ($@) {
            $self->_log( $instance_id, $@ );
            $self->_send_safe_to_exit( $instance_id, 1 );
        }
        exit;
    }
    $self->_last_script_run_pid($new_pid);
    $self->_last_save_dest_file($dest_file);
}

sub _send_safe_to_exit( $self, $instance_id, $boolean ) {
    $self->send_packet_to_window(
        $instance_id,
        {
            type => 'save-return',
            data => {
                safe_to_exit => $boolean,
            }
        }
    );
}

sub _on_run_script_packet( $self, $instance_id, $json ) {
    my ( $exd_dir, $device, $verbose ) =
      $json->@{ 'exd_dir', 'device', 'verbose' };
    $device = $self->device_hash_to_object($device);

    my ( $read, $write );
    pipe $read, $write;

    my $new_pid = fork;
    if ( !$new_pid ) {
        open STDOUT, '>&', $write;
        open STDERR, '>&', $write;
        $self->_on_run_script( $instance_id, path($exd_dir), $device,
            $verbose );
        STDOUT->flush;
        $write->flush;
        close $read;
        exit;
    }
    close $write;
    if ($verbose) {
        my $log_getter_pid = fork;
        if ( !$log_getter_pid ) {
            $self->_log( $instance_id, '### STARTED EXECUTION ###' );
            while ( my $line = <$read> ) {
                $self->_log( $instance_id, $line );
            }
            $self->_log( $instance_id, '### TERMINATED EXECUTION ###' );
            exit;
        }
    }
    $self->_last_script_run_pid($new_pid);
}

sub device_hash_to_object( $self, $device_hash ) {
    my $type           = delete $device_hash->{type};
    my %dispatch_table = (
        image => sub {
            return Exd::DeviceToImage->new(%$device_hash);
        },
        file => sub {
            return Exd::DeviceToRawFile->new(%$device_hash);
        },
        bluetooth => sub {
            return Exd::DeviceToBluetooth->new(%$device_hash);
        },
        'cat-printer' => sub {
            return Exd::DeviceToCatPrinter->new(%$device_hash);
        }
    );
    my $sub = $dispatch_table{$type};
    if ( !defined $sub ) {
        die 'Unknown device type.';
    }
    return $sub->();
}

sub _on_run_script( $self, $instance_id, $exd_dir, $device, $verbose = 1 ) {
    my $printer = Exd::Printer->new( device => $device );

    my $exd = Exd::FileFormat->new( dir => $exd_dir );

    $exd->execute($printer);
}

sub _monitor_run($self) {
    my @fhs = $self->_select->can_read(0);
    for my $fh (@fhs) {
        $fh->blocking(0);
        my $i = 0;
        while ( my $line = <$fh> ) {
            my $packet = JSON::from_json($line);
            ( my $instance_id = $packet->{instance_id} )
              // die "No instance id: $line";
            $self->instances->{$instance_id}->receive_packet($packet);
        }
    }
}

sub _build__select($self) {
    return IO::Select->new;
}

sub _send_parent_pid($self) {
    $self->_write_to_script->say(
        JSON::to_json(
            {
                type => 'parent-pid',

                # Useless
                instance_id => 0,
                data        => $self->parent_pid,
            }
        )
    );
}

sub _run_on_first_time_activation($self) {
    say "My pid is $$.";
    $self->parent_pid($$);
    $self->_send_parent_pid();
    Glib::Timeout->add(
        1000,
        sub {
            $self->_monitor_run;
            return 1;
        }
    );
    $self->_first_time(0);
}

sub create_application_window($self) {
    return Gtk4::ApplicationWindow->new( $self->_app );
}

sub _activate( $self, $exd_file = undef ) {
    my $instance_id = $self->_last_instance_id;
    $self->_last_instance_id( $self->_last_instance_id + 1 );
    $self->_run_on_first_time_activation if $self->_first_time;
    $self->instances->{$instance_id} =
      Exd::Gui::Instance->new( instance_id => $instance_id, app => $self );
    $self->instances->{$instance_id}->start($exd_file);
}

sub _log( $self, $instance_id, $message ) {
    if ( $message =~ /Fontconfig error: No writable cache directories/ ) {
        return;
    }
    $self->send_packet_to_window(
        $instance_id,
        {
            type => 'log',
            data => "$message\n",
        }
    );
}

sub _save( $self, $instance_id, $exd, $dest_file ) {
    $self->_log( $instance_id, "Pending save to $dest_file." );
    $self->_send_safe_to_exit( $instance_id, 0 );
    my $zip = $exd->to_zip;
    $zip->writeToFileNamed( '' . $dest_file );
    $self->_send_safe_to_exit( $instance_id, 1 );
    $self->_log( $instance_id, "Save completed to $dest_file." );
}

1;


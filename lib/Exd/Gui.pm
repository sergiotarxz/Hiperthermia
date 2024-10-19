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

use IO::Select;
use Capture::Tiny qw/capture/;
use Exd::Printer;
use Exd::DeviceToBluetooth;
use Exd::DeviceToImage;
use Exd::FileFormat;
use Exd::Gui::PrinterConfigure;
use Exd::Gui::FontGallery;

use JSON;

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

has _app => ( is => 'rw', );

has window            => ( is => 'rw', );
has _scroll_log_upper => ( is => 'rw', );

has _execute_log => ( is => 'rw', );

has _editor => ( is => 'rw', );

has _select => ( is => 'lazy', );

has _tempdir_previews_guts => ( is => 'rw' );
has _preview_widget        => ( is => 'rw' );
has _read_from_script      => ( is => 'rw' );
has _read_from_parent      => ( is => 'rw' );
has _write_to_parent       => ( is => 'rw' );
has _write_to_script       => ( is => 'rw' );
has device                 => ( is => 'rw' );
has _file_format => (
    is      => 'rw',
    default => sub {
        my $tmp = Exd::FileFormat->new_tmp;
        $tmp->set_script(<<'EOF');
sub ($exd, $printer) {
    $printer->print_text(
        [
            'hola mundo'
        ],
        30
    );
    $printer->print_n_lf(2);

    $printer->print;
}
EOF
        return $tmp;
    }
);

has _last_script_run_pid => ( is => 'rw', );

has _last_script_run_device => ( is => 'rw', );

has _last_script_run_verbose => ( is => 'rw', );
has _safe_to_exit            => ( is => 'rw', default => sub { 1 } );

has _save_path                  => ( is => 'rw' );
has _want_to_close              => ( is => 'rw' );
has _last_save_pid              => ( is => 'rw' );
has _last_save_dest_file        => ( is => 'rw' );
has _can_open_printer_configure => ( is => 'rw', default => sub { 1 } );
has parent_pid                  => ( is => 'rw' );

sub _tempdir_previews($self) {
    if ( !defined $self->_tempdir_previews_guts ) {
        $self->_tempdir_previews_guts( Path::Tiny->tempdir );
    }
    return $self->_tempdir_previews_guts;
}

{
    my $i = 0;

    sub _preview_file( $self, $inc = 0 ) {
        if ($inc) {
            $i++;
        }
        $self->_tempdir_previews->child("preview-$i.png");
    }
}

sub start( $self, $exd_file = undef ) {
    $self->_daemon_script_runner;
    my $app = Gtk4::Application->new( 'me.sergiotarxz.Exd', 'default-flags' );
    $self->_app($app);
    $app->signal_connect(
        startup => sub {
            $self->_startup;
        }
    );
    $app->signal_connect(
        activate => sub {
            $self->_activate($exd_file);
        }
    );
    $app->run;
}

sub _save_action($self) {
    my $file_format = $self->_file_format;
    my $dialog      = Gtk4::FileDialog->new;
    if ( defined $self->_save_path ) {
        $self->_send_save_request( $file_format->dir . '', $self->_save_path );
        return;
    }
    $dialog->set_initial_name('project.exd');
    $dialog->save(
        $self->window,
        undef,
        sub ( $source, $res, $data ) {
            eval {
                my $file = $dialog->save_finish($res);
                $file = $file->get_path;
                $self->_save_path($file);
                $self->_send_save_request( '' . $file_format->dir, $file );
            };
        }
    );
}

sub _send_save_request( $self, $exd_dir, $dest_file ) {
    $self->_write_to_script->say(
        JSON::to_json(
            {
                type => 'save',
                data => {
                    exd_dir   => $exd_dir,
                    dest_file => $dest_file,
                }
            }
        )
    );
    $self->_write_to_script->flush;
}

sub _save( $self, $exd, $dest_file ) {
    $self->_log("Pending save to $dest_file.");
    $self->_send_safe_to_exit(0);
    my $zip = $exd->to_zip;
    $zip->writeToFileNamed( '' . $dest_file );
    $self->_send_safe_to_exit(1);
    $self->_log("Save completed to $dest_file.");
}

sub _save_as_action($self) {
    my $file_format = $self->_file_format;
    my $dialog      = Gtk4::FileDialog->new;
    $dialog->set_initial_name('project.exd');
    $dialog->save(
        $self->window,
        undef,
        sub ( $source, $res, $data ) {
            eval {
                my $file = $dialog->save_finish($res);
                $file = $file->get_path;
                $self->_send_safe_to_exit( '' . $file_format->dir, $file );
            };
        }
    );
}

sub _open_action($self) {
    my $file_format = $self->_file_format;
    my $dialog      = Gtk4::FileDialog->new;
    $dialog->set_initial_name('project.exd');
    my $window = $self->window;
    $dialog->open(
        $self->window,
        undef,
        sub ( $source, $res, $data ) {
            my $file;
            eval { $file = $dialog->open_finish($res); };
            if ($@) {
                $self->_log($@);
                return;
            }
            Glib::Timeout->add(
                100,
                sub {
                    if ( !$self->_safe_to_exit ) {
                        return 1;
                    }
                    eval {
                        $file = $file->get_path;
                        $self->_open_file($file);
                    };
                    if ($@) {
                        $self->_log($@);
                    }
                    return 0;
                }
            );
        }
    );
}

sub _open_file( $self, $file ) {
    $self->_save_path($file);
    my $window = $self->window;
    $window->set_title(
        "Exd (Thermal Printer) " . path( $self->_save_path )->basename );
    $self->_file_format( Exd::FileFormat->from_zip_file($file) );
    $self->_update_editor_buffer;
}

sub _startup($self) {
    my $app            = $self->_app;
    my $menu_model     = Glib::IO::Menu->new;
    my $file_menu      = Glib::IO::Menu->new;
    my $open_action    = Glib::IO::SimpleAction->new( 'open',    undef );
    my $save_action    = Glib::IO::SimpleAction->new( 'save',    undef );
    my $save_as_action = Glib::IO::SimpleAction->new( 'save-as', undef );
    $open_action->signal_connect(
        'activate',
        sub {
            $self->_open_action;
        }
    );
    $save_action->signal_connect(
        'activate',
        sub {
            $self->_save_action;
        }
    );
    $save_as_action->signal_connect(
        'activate',
        sub {
            $self->_save_as_action;
        }
    );
    $app->add_action($open_action);
    $app->add_action($save_action);
    $app->add_action($save_as_action);
    $file_menu->append( 'Open',    'app.open' );
    $file_menu->append( 'Save',    'app.save' );
    $file_menu->append( 'Save as', 'app.save-as' );
    $menu_model->append_submenu( 'File', $file_menu );
    $app->set_menubar($menu_model);
}

sub _generate_preview_file( $self, $verbose = 1 ) {
    $self->_preview_file(1) if -f $self->_preview_file;
    my $device =
      Exd::DeviceToImage->new( output_file => '' . $self->_preview_file );
    $self->_run_script( $device, $verbose );
}

sub _run_script( $self, $device = undef, $verbose = 1 ) {
    my ( $read_from_script, $write_to_parent ) =
      ( $self->_read_from_script, $self->_write_to_parent );

    my $buffer     = $self->_editor->get_buffer;
    my $begin_iter = $buffer->get_iter_at_offset(0);
    my $end_iter   = $buffer->get_end_iter;
    my $script     = $buffer->get_text( $begin_iter, $end_iter, 0 );
    if ( !defined $device ) {
        $self->_log('You have to select a printer.');
        return;
    }
    local $| = 1;
    my $fh = $self->_write_to_script;
    print $fh JSON::to_json(
        {
            type => 'run_script',
            data => {
                exd_dir => '' . $self->_file_format->dir,
                device  => $device->serialize,
                verbose => $verbose,
            }
        }
    ) . "\n";
    $fh->flush;
}

sub _daemon_script_runner($self) {
    my ( $read_from_script, $write_to_parent );
    my ( $read_from_parent, $write_to_script );
    pipe $read_from_script, $write_to_parent;
    pipe $read_from_parent, $write_to_script;
    binmode $write_to_parent, ':utf8';
    binmode $write_to_script, ':utf8';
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
            if ( $packet->{type} eq 'run_script' ) {
                $self->_on_run_script_packet( $packet->{data} );
                next;
            }
            if ( $packet->{type} eq 'save' ) {
                $self->_on_save_packet( $packet->{data} );
                next;
            }
            if ( $packet->{type} eq 'parent-pid' ) {
                $self->parent_pid($packet->{data});
                say 'Got parent pid ' . $self->parent_pid;
                next;
            }
        }
        exit;
    }
    close $read_from_parent;
}

sub _on_save_packet( $self, $json ) {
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
            $self->_save( $exd, $dest_file );
        };
        if ($@) {
            $self->_log($@);
            $self->_send_safe_to_exit(1);
        }
        exit;
    }
    $self->_last_script_run_pid($new_pid);
    $self->_last_save_dest_file($dest_file);
}

sub _send_safe_to_exit( $self, $boolean ) {
    $self->_write_to_parent->say(
        JSON::to_json(
            {
                type => 'save-return',
                data => {
                    safe_to_exit => $boolean,
                }
            }
        )
    );
    $self->_write_to_parent->flush;
}

sub _on_run_script_packet( $self, $json ) {
    my ( $exd_dir, $device, $verbose ) =
      $json->@{ 'exd_dir', 'device', 'verbose' };
    $device = $self->device_hash_to_object($device);
    if (   $self->_last_script_run_pid
        && $self->_last_script_run_device->isa('Exd::DeviceToImage')
        && !$verbose )
    {
        kill 'KILL', $self->_last_script_run_pid;
    }
    $self->_last_script_run_device($device);
    my $new_pid = fork;
    if ( !$new_pid ) {
        eval {
            $self->_on_run_script( path($exd_dir), $device,
                $self->_write_to_parent, $verbose );
        };
        if ($@) {
            warn $@;
        }
        exit;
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
        }
    );
    my $sub = $dispatch_table{$type};
    if ( !defined $sub ) {
        die 'Unknown device type.';
    }
    return $sub->();
}

sub _on_run_script( $self, $exd_dir, $device, $write_to_parent, $verbose = 1 ) {
    my $printer = Exd::Printer->new( device => $device );
    local $| = 1;

    my $exd = Exd::FileFormat->new( dir => $exd_dir );

    my ( $stdout, $stderr, $exit ) = capture {
        eval { $exd->execute($printer); };
        if ($@) {
            if ($verbose) {
                $self->_log( $@ . "\n" );
            }
        }
    };

    if ($verbose) {
        $self->_log( $stdout . "\n" );
        $self->_log( $stderr . "\n" );
    }
}

sub _monitor_run($self) {
    my @fhs = $self->_select->can_read(0);
    for my $fh (@fhs) {
        $fh->blocking(0);
        my $i = 0;
        while ( my $packet = <$fh> ) {
            $packet = JSON::from_json($packet);
            if ( $packet->{type} eq 'log' ) {
                my $data = $packet->{data};
                $data =~ s/\s+$//;
                $data =~ s/^\s+//;
                if ( $data =~ /^\s*$/ ) {
                    next;
                }
                $data .= "\n";
                $self->_add_to_log($data);
                next;
            }
            if ( $packet->{type} eq 'save-return' ) {
                my $data = $packet->{data};
                $self->_safe_to_exit( $data->{safe_to_exit} );
                if ( $self->_want_to_close && $self->_safe_to_exit ) {
                    $self->window->close;
                }
                next;
            }
        }
    }
}

sub _add_to_log( $self, $text ) {
    my $execute_log = $self->_execute_log;
    my $buffer      = $execute_log->get_buffer;
    my $end_iter    = $buffer->get_end_iter;

    $buffer->insert( $end_iter, $text, -1 );
}

sub _build__select($self) {
    return IO::Select->new;
}

sub _on_preview($self) {
    my $preview_picture = $self->_preview_widget;
    if ( -f $self->_preview_file ) {
        $preview_picture->set_filename( '' . $self->_preview_file );
        my $image = GD::Image->new( '' . $self->_preview_file );
        $preview_picture->set_property( 'width-request', $image->width );
        $preview_picture->set_halign('end');
        $preview_picture->set_valign('start');
        $preview_picture->set_property( 'height-request', $image->height );
    }
}

sub _update_editor_buffer($self) {
    my $editor = $self->_editor;
    my $buffer = $editor->get_buffer();
    $buffer->set_text( $self->_file_format->get_script, -1 );
}

sub _populate_editor( $self, $box_editor_preview ) {
    my $editor = Gtk4::Source::View->new;
    $self->_editor($editor);
    $editor->set_hexpand(1);
    $editor->set_vexpand(1);
    $editor->set_property( 'width-request', 800 );
    $editor->set_insert_spaces_instead_of_tabs(1);
    $editor->set_tab_width(4);
    $editor->set_auto_indent(1);
    $editor->set_smart_backspace(1);
    $editor->set_show_line_numbers(1);
    my $buffer = $editor->get_buffer();
    $self->_update_editor_buffer;
    $buffer->set_language(
        Gtk4::Source::LanguageManager::get_default()->get_language('perl') );
    $buffer->set_highlight_syntax(1);
    $buffer->signal_connect(
        'changed',
        sub {
            my $buffer     = $self->_editor->get_buffer;
            my $begin_iter = $buffer->get_iter_at_offset(0);
            my $end_iter   = $buffer->get_end_iter;
            my $script     = $buffer->get_text( $begin_iter, $end_iter, 0 );

            $self->_file_format->set_script($script);
            $self->_generate_preview_file(0);
        }
    );
    my $editor_scroll_window = Gtk4::ScrolledWindow->new;
    $editor_scroll_window->set_halign('fill');
    $editor_scroll_window->set_child($editor);
    $box_editor_preview->append($editor_scroll_window);
}

sub _populate_editor_and_preview( $self, $box_vertical ) {
    my $box_editor_preview = Gtk4::Box->new( 'horizontal', 10 );
    $self->_populate_editor($box_editor_preview);
    $self->_populate_preview($box_editor_preview);
    $box_vertical->append($box_editor_preview);
    Glib::Timeout->add(
        1000,
        sub {
            $self->_on_preview;
            return 1;
        }
    );
}

sub _populate_preview( $self, $box_editor_preview ) {
    my $preview_picture = Gtk4::Picture->new;
    $self->_preview_widget($preview_picture);
    my $preview_scroll_window = Gtk4::ScrolledWindow->new;
    $preview_scroll_window->set_child($preview_picture);
    $preview_scroll_window->set_property( 'width-request', 380 );
    $box_editor_preview->append($preview_scroll_window);
    $self->_generate_preview_file;
}

sub _open_gallery($self) {
    my $window = Gtk4::Window->new;
    $window->set_transient_for( $self->window );
    $window->set_default_size( 650, 650 );
    $window->set_title('Image gallery');
    my $box            = Gtk4::Box->new( 'vertical',   1 );
    my $box_upper_menu = Gtk4::Box->new( 'horizontal', 10 );
    my $add_image      = Gtk4::Button->new_with_label('Add PNG image');
    $add_image->set_halign('start');
    my $label_entry_label =
      Gtk4::Label->new('(Recommended) Put a label to the new image:');
    my $entry_label = Gtk4::Entry->new;
    $box_upper_menu->append($label_entry_label);
    $box_upper_menu->append($entry_label);
    my $images_scroll = Gtk4::ScrolledWindow->new;
    $add_image->signal_connect(
        'clicked',
        sub {
            my $dialog = Gtk4::FileDialog->new;
            $dialog->open(
                $window, undef,
                sub( $source, $res, $data ) {
                    eval {
                        my $file   = $dialog->open_finish($res);
                        my $buffer = $entry_label->get_buffer;
                        my $label  = $buffer->get_text;
                        $file = $file->get_path;
                        if ( $file !~ /\.png$/ ) {
                            $self->_log("$file is not png.");
                            return;
                        }
                        $self->_file_format->add_png_image(
                            path($file)->slurp_raw, $label );
                        $buffer->set_text( '', -1 );
                        $self->_update_gallery_images( $window,
                            $images_scroll );
                    };
                    if ($@) {
                        warn $@;
                        $self->_log($@);
                        return;
                    }
                }
            );
        }
    );
    $self->_update_gallery_images( $window, $images_scroll );
    $box->append($add_image);
    $box->append($box_upper_menu);
    $box->append($images_scroll);
    $images_scroll->set_vexpand(1);
    $window->set_child($box);
    $window->present;
}

sub _log( $self, $message ) {
    if ( $message =~ /Fontconfig error: No writable cache directories/ ) {
        return;
    }
    $self->_write_to_parent->say(
        JSON::to_json(
            {
                type => 'log',
                data => "$message\n",
            }
        )
    );
    $self->_write_to_parent->flush;
}

sub _update_gallery_images( $self, $window, $images_scroll ) {
    my %image_hashes_to_label = $self->_file_format->image_hashes_to_label->%*;
    my $gallery_box           = Gtk4::Box->new( 'vertical', 10 );
    my $i                     = 0;
    my $row_image;
    for my $hash ( sort { $a cmp $b } keys %image_hashes_to_label ) {
        my @labels = $image_hashes_to_label{$hash}->@*;
        if ( scalar @labels == 0 ) {
            $row_image = $self->_get_row_image( $i, $gallery_box, $row_image );
            my $picture   = $self->_create_gallery_image($hash);
            my $box_image = Gtk4::Box->new( 'vertical', 1 );
            $box_image->set_property( 'width-request', 180 );
            my $copy    = Gtk4::Button->new_with_label('Copy to clipboard');
            my $copy_gd = Gtk4::Button->new_with_label('Copy GD to clipboard');
            $copy->signal_connect(
                'clicked',
                sub {
                    $self->_set_clipboard("\$exd->get_image('$hash')");
                    $window->close;
                }
            );
            $copy_gd->signal_connect(
                'clicked',
                sub {
                    $self->_set_clipboard("\$exd->get_image_gd('$hash')");
                    $window->close;
                }
            );
            $box_image->append($picture);
            my $scroll = Gtk4::ScrolledWindow->new;
            $scroll->set_child( Gtk4::Label->new($hash) );
            $box_image->append($scroll);
            $box_image->append($copy);
            $box_image->append($copy_gd);
            $row_image->append($box_image);
            $i++;
            next;
        }
        for my $label (@labels) {
            $row_image = $self->_get_row_image( $i, $gallery_box, $row_image );
            my $picture = $self->_create_gallery_image($hash);
            my $copy    = Gtk4::Button->new_with_label('Copy to clipboard');
            my $copy_gd = Gtk4::Button->new_with_label('Copy GD to clipboard');
            my $box_image = Gtk4::Box->new( 'vertical', 1 );
            $box_image->set_property( 'width-request', 180 );
            $copy->signal_connect(
                'clicked',
                sub {
                    $self->_set_clipboard(
                        "\$exd->get_image_from_label('$label')");
                    $window->close;
                }
            );
            $copy_gd->signal_connect(
                'clicked',
                sub {
                    $self->_set_clipboard(
                        "\$exd->get_image_gd_from_label('$label')");
                    $window->close;
                }
            );
            $box_image->append($picture);
            my $scroll = Gtk4::ScrolledWindow->new;
            $scroll->set_child( Gtk4::Label->new($label) );
            $box_image->append($scroll);
            $box_image->append($copy);
            $box_image->append($copy_gd);
            $row_image->append($box_image);
            $i++;
        }
    }
    $images_scroll->set_child($gallery_box);
}

sub _set_clipboard( $self, $text ) {
    my $display   = Gdk::Display::get_default();
    my $clipboard = $display->get_clipboard;
    my $wrapper =
      Glib::Object::Introspection::GValueWrapper->new( 'Glib::String', $text );
    $clipboard->set($wrapper);
}

sub _get_row_image( $self, $i, $gallery_box, $row_image ) {
    if ( $i % 3 == 0 ) {
        $row_image = Gtk4::Box->new( 'horizontal', 10 );
        $gallery_box->append($row_image);
    }
    return $row_image;
}

sub _create_gallery_image( $self, $hash ) {
    my $picture    = Gtk4::Picture->new;
    my $image_file = $self->_file_format->get_image($hash);
    $picture->set_property( 'width-request',  180 );
    $picture->set_property( 'height-request', 180 );
    $picture->set_content_fit('fill');
    $picture->set_filename($image_file);
    return $picture;
}

sub _open_fonts_gallery($self) {
    my $font_gallery = Exd::Gui::FontGallery->new( app => $self );
    $font_gallery->start;
}

sub _send_parent_pid($self) {
    $self->_write_to_script->say(
        JSON::to_json(
            {
                type => 'parent-pid',
                data => $self->parent_pid,
            }
        )
    );
}

sub _activate( $self, $exd_file = undef ) {
    say "My pid is $$.";
    $self->parent_pid($$);
    $self->_send_parent_pid;
    Glib::Timeout->add(
        1000,
        sub {
            $self->_monitor_run;
            return 1;
        }
    );
    my $app = $self->_app;
    my $win = Gtk4::ApplicationWindow->new($app);
    $win->signal_connect(
        'close-request' => sub {
            if ( !$self->_safe_to_exit ) {
                $self->_want_to_close(1);
                return 1;
            }
            return 0;
        }
    );

    $win->set_show_menubar(1);
    $self->window($win);
    my $box_vertical   = Gtk4::Box->new( 'vertical', 10 );
    my $execute_log    = Gtk4::TextView->new;
    my $run_button     = Gtk4::Button->new_with_label('Run');
    my $preview_button = Gtk4::Button->new_with_label('Preview');
    my $select_printer = Gtk4::Button->new_with_label('Select Printer');
    my $open_gallery   = Gtk4::Button->new_with_label('Open image gallery');
    my $edit_fonts     = Gtk4::Button->new_with_label('Open font gallery');
    $open_gallery->signal_connect(
        'clicked',
        sub {
            $self->_open_gallery;
        }
    );
    $edit_fonts->signal_connect(
        clicked => sub {
            $self->_open_fonts_gallery;
        }
    );
    $select_printer->signal_connect(
        'clicked',
        sub {
            if ( $self->_can_open_printer_configure ) {
                $self->_can_open_printer_configure(0);
                Exd::Gui::PrinterConfigure->new(
                    app      => $self,
                    on_close => sub {
                        $self->_can_open_printer_configure(1);
                    }
                )->start;
            }
        }
    );
    $preview_button->signal_connect(
        'clicked',
        sub {
            $self->_generate_preview_file;
        }
    );
    $self->_execute_log($execute_log);

    $run_button->signal_connect(
        clicked => sub {
            $self->_run_script( $self->device, 1 );
        }
    );

    $execute_log->set_editable(0);
    $execute_log->set_cursor_visible(0);

    $win->set_title('Exd (Thermal Printer)');
    $win->set_default_size( 1200, 900 );

    $execute_log->set_hexpand(1);
    $execute_log->set_vexpand(1);

    $box_vertical->set_vexpand(1);

    my $box_buttons = Gtk4::Box->new( 'horizontal', 10 );
    $box_buttons->append($run_button);
    $box_buttons->append($preview_button);
    $box_buttons->append($select_printer);
    $box_buttons->append($open_gallery);
    $box_buttons->append($edit_fonts);
    $self->_populate_editor_and_preview($box_vertical);
    $box_vertical->append($box_buttons);
    my $execute_log_window = Gtk4::ScrolledWindow->new;
    $execute_log_window->set_vexpand(0);
    $execute_log_window->set_property( 'height-request', 300 );
    my $scroll = $execute_log_window->get_vadjustment;
    $self->_scroll_log_upper( $scroll->get_upper );
    $scroll->signal_connect(
        'changed',
        sub {
            my $old_upper = $self->_scroll_log_upper;
            $self->_scroll_log_upper( $scroll->get_upper );
            return
              if $scroll->get_value + $scroll->get_page_size * 2 < $old_upper;
            $scroll->set_value( $scroll->get_upper );
            return 1;
        }
    );
    $execute_log_window->set_child($execute_log);
    $box_vertical->append($execute_log_window);
    $win->set_child($box_vertical);
    if ( defined $exd_file ) {
        $self->_open_file($exd_file);
    }
    $win->present;
}
1

package Exd::Gui::Instance;

use v5.40.0;

use strict;
use warnings;
use utf8;

use Moo;

use Glib;
use Glib::IO;
use Glib::Object::Introspection;
use Path::Tiny;
use Mojo::UserAgent;

require Exd;

has app                      => ( is => 'rw', required => 1, weak_ref => 1 );
has instance_id              => ( is => 'rw', required => 1 );
has window                   => ( is => 'rw' );
has _editor                  => ( is => 'rw', );
has _window_price_discount   => ( is => 'rw', );
has _safe_to_exit            => ( is => 'rw', default => sub { 1 } );
has _transparent_avoid_input => ( is => 'rw' );
has _paywall                 => ( is => 'rw' );
has device                   => ( is => 'rw' );
has _pay_url                 => ( is => 'lazy' );
has _activated               => ( is => 'rw' );
has _last_valid_preview_file => ( is => 'rw' );
has _is_showing_paywall      => ( is => 'rw' );
has _price                   => ( is => 'rw' );
has _discount                => ( is => 'rw' );
has _starting_price          => ( is => 'rw' );
has file_format => (
    is      => 'rw',
    default => sub {
        my $tmp = Exd::FileFormat->new_tmp;
        $tmp->set_script(<<'EOF');
sub ($exd, $printer) {

## DOCS
### API
# === $printer->qr('https://example.com');
# Generates a QRcode for the especified url.
#
# === $printer->image($image);
# Takes a gd image or file name and prints it
# into the ticket or sticker.
#
# You should use the image gallery to copy
# to clipboard the code to put inside
# $printer->image(...);
#
# === $printer->print_text(['text', $gd_image], 30);
# The first argument is a arrayref of gd images and strings
# the text will be shown as expected, the images will
# be shown as if they were emojies.
#
# The last argument is the font size.
#
# === $printer->print();
# Sends the data to be printed to the configured device, this
# should be the last thing you do in the ticket generation.
#
# It is not warranted to work multiple times.
#
# === $printer->print_n_lf( 3 );
# Prints the specified number of line breaks.
#
# === $printer->font('Font name');
# Selects a font to be used in $self->print_text
# You should copy the contents of $printer->font(...)
# using the font gallery. 
#
### Other data
#
# Additionally you can use freely the following modules Pango, Cairo
# and the whole set of Perl core modules plus GD and GD::Barcode::QRcode
#
## End of DOCS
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
has _scroll_log_upper           => ( is => 'rw', );
has _execute_log                => ( is => 'rw', );
has _preview_widget             => ( is => 'rw' );
has _tempdir_previews_guts      => ( is => 'rw' );
has _can_open_printer_configure => ( is => 'rw', default => sub { 1 } );
has _preview_number             => ( is => 'rw', default => sub { 0 } );
has _save_path                  => ( is => 'rw' );
has _want_to_close              => ( is => 'rw' );
has _exd                        => ( is => 'lazy' );
has _overlay                    => ( is => 'rw' );

sub _build__exd($self) {
    return Exd->new;
}

sub start( $self, $exd_file ) {
    my $win = $self->app->create_application_window;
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
    if ( defined $exd_file ) {
        $self->_open_file($exd_file);
    }
    my $box_vertical = Gtk4::Box->new( 'vertical', 10 );
    $self->_create_popover_menu($box_vertical);
    my $execute_log    = Gtk4::TextView->new;
    my $run_button     = Gtk4::Button->new_with_label('Run');
    my $preview_button = Gtk4::Button->new_with_label('Preview');
    my $select_printer = Gtk4::Button->new_with_label('Select Printer');
    my $open_gallery   = Gtk4::Button->new_with_label('Open image gallery');
    my $edit_fonts     = Gtk4::Button->new_with_label('Open font gallery');
    my $printers_and_supplies =
      Gtk4::Button->new_with_label('Buy printers and supplies');
    $printers_and_supplies->signal_connect(
        clicked => sub {
            $self->_show_recommended_printers;
        }
    );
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
                    instance => $self,
                    app      => $self->app,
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
            $self->_generate_preview_file();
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

    $win->set_title( 'Hiperthermia (Thermal Printer) '
          . ( $self->_exd->debug ? 'DEBUG ' : '' ) );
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
    $box_buttons->append($printers_and_supplies);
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
    my $overlay = Gtk4::Overlay->new;
    $self->_overlay($overlay);
    $overlay->set_child($box_vertical);
    $self->_activated( $self->_exd->is_activated_license );
    if ( !$self->_activated ) {
        my $uuid        = $self->_exd->uuid;
        my $instance_id = $self->instance_id;
        $self->_add_timeout_paywall($overlay);
        $self->app->send_packet_check_if_activated( $self, $uuid );
    }
    $win->set_child($overlay);
    $win->present;
}

sub _show_about_dialog($self) {
    my $window = Gtk4::Window->new;
    $window->set_default_size( 650, 650 );
    $window->set_transient_for( $self->window );
    $window->set_title('About Hiperthermia');
    my $picture = Gtk4::Picture->new;
    $picture->set_property( 'width-request',  256 );
    $picture->set_property( 'height-request', 256 );
    $picture->set_filename( Exd->root->child('exd-logo.png') . '' );
    my $label = Gtk4::Label->new(undef);
    $label->set_markup(<<"EOF");
Welcome to Hiperthermia.

This is a paid program but fully open source for everyone,
have a copy of the source code at <a href="https://git.owlcode.tech/sergiotarxz/Exd">our source repo</a> under the AGPLv3 license.

NO WARRANTY TO THE EXTENT ALLOWED BY LAW, but fell free to drop
\@sergiotarxz a message if you find bugs, issues or need support
to use this program.

Our amazing contributors:

Sergiotarxz (Developer):
    <a href="https://git.owlcode.tech/sergiotarxz">Gitea</a>
    \@sergiotarxz in Telegram.
    \@sergiotarxz\@owlcode.tech in XMPP.
(Open to freelance work and full time employement,
accepts ETH, BTC and Bank transfers)

Lucidraws (Logo creator):
    <a href="https://linktr.ee/lucidraws">lintr.ee</a>
(Open to graphic design comissions,
accepts ETH, BTC and Mercado Pago payments)
EOF
    my $box = Gtk4::Box->new( 'vertical', 10 );
    $box->set_hexpand(1);
    $box->set_vexpand(1);
    $box->set_halign('center');
    $box->set_valign('center');
    $box->append($picture);
    $box->append($label);
    my $scroll = Gtk4::ScrolledWindow->new;
    $scroll->set_vexpand(1);
    $scroll->set_hexpand(1);
    $scroll->set_child($box);
    $window->set_child($scroll);
    $window->present;
}

sub _show_paywall( $self, $overlay ) {
    return if $self->_is_showing_paywall;
    $self->_is_showing_paywall(1);
    my $box = Gtk4::Box->new( 'vertical', 10 );
    $self->_transparent_avoid_input($box);
    $box->set_opacity(0.7);
    $box->add_css_class('avoid-main-input');
    $box->set_halign('fill');
    $box->set_valign('fill');
    my $paywall = Gtk4::Box->new( 'vertical', 10 );
    $self->_paywall($paywall);

    $paywall->set_property( 'width-request',  800 );
    $paywall->set_property( 'height-request', 800 );
    $paywall->add_css_class('paywall');
    my $inner_paywall_box = Gtk4::Box->new( 'vertical', 10 );
    my $title             = Gtk4::Label->new;
    $title->set_markup('<big>This program is not activated</big>');
    my $activate = Gtk4::Button->new_with_label('Activate');
    my $about    = Gtk4::Button->new_with_label('More about the program');
    my $remind_me_later = Gtk4::Button->new_with_label('Remind me later');
    $about->signal_connect(
        clicked => sub {
            $self->_show_about_dialog;
        }
    );
    $activate->signal_connect(
        clicked => sub {
            my $launcher = Gtk4::UriLauncher->new( $self->_pay_url );
            $launcher->launch( $self->window, undef, undef );
        }
    );
    $remind_me_later->signal_connect(
        'clicked' => sub {
            $self->_is_showing_paywall(0);
            $overlay->remove_overlay($paywall);
            $overlay->remove_overlay($box);
            $self->_paywall(undef);
            $self->_transparent_avoid_input(undef);
            $self->_add_timeout_paywall($overlay);
        }
    );
    my $picture =
      Gtk4::Image->new_from_file( Exd->root->child('exd-logo.png') . '' );
    $picture->set_pixel_size(256);
    $inner_paywall_box->append($picture);
    $inner_paywall_box->append($title);
    if ( $self->_exd->debug ) {
        my $debug_message = Gtk4::Label->new(
'This is debug compilation, do not use your real payment data but a Stripe test card'
        );

        #        $inner_paywall_box->append($debug_message);
    }
    my $window_price_discount = Gtk4::ScrolledWindow->new;
    $window_price_discount->set_hexpand(1);
    $window_price_discount->set_property( 'width-request', 600 );
    $self->_window_price_discount($window_price_discount);
    if ( defined $self->_price ) {
        $self->_on_receive_price;
    }
    else {
        $self->_send_get_price;
    }
    $inner_paywall_box->append($window_price_discount);
    $inner_paywall_box->append($activate);
    $inner_paywall_box->append($remind_me_later);
    $inner_paywall_box->append($about);
    $inner_paywall_box->set_valign('center');
    $inner_paywall_box->set_vexpand(1);
    $paywall->set_vexpand(1);
    $inner_paywall_box->set_halign('center');
    $paywall->set_halign('center');
    $paywall->set_valign('fill');
    $overlay->add_overlay($box);
    $overlay->add_overlay($paywall);
    $paywall->append($inner_paywall_box);
    Glib::Timeout->add(
        1_000,
        sub {
            return 0 if !defined $self->_transparent_avoid_input;
            if ( $self->_activated ) {
                if ( defined $self->_paywall ) {
                    $self->_overlay->remove_overlay( $self->_paywall );
                }
                if ( defined $self->_transparent_avoid_input ) {
                    $self->_overlay->remove_overlay(
                        $self->_transparent_avoid_input );
                }
                return 0;
            }
            return 1;
        }
    );
    return 0;
}

sub _add_timeout_paywall( $self, $overlay ) {
    if ( $self->_activated ) {
        return 0;
    }
    if ( defined $self->_pay_url ) {
        Glib::Timeout->add(
            $self->_exd->debug ? 1_000 : 20_000,
            sub {
                $self->_show_paywall($overlay);
            }
        );
    }
}

sub _build__pay_url($self) {
    my $url;
    eval {
        my $ua = Mojo::UserAgent->new;
        $url = $ua->get(
            $self->_exd->licenser_server . '/get_pay_url/' . $self->_exd->uuid )
          ->result->json->{url};
    };
    if ($@) {
        warn $@;
    }
    return $url;
}

sub _create_popover_menu( $self, $box ) {
    my $menu_model = Glib::IO::Menu->new;
    my $file_menu  = Glib::IO::Menu->new;
    my $help_menu  = Glib::IO::Menu->new;
    my $open_action =
      Glib::IO::SimpleAction->new( 'open.' . $self->instance_id, undef );
    my $save_action =
      Glib::IO::SimpleAction->new( 'save.' . $self->instance_id, undef );
    my $save_as_action =
      Glib::IO::SimpleAction->new( 'save-as.' . $self->instance_id, undef );
    my $about_action =
      Glib::IO::SimpleAction->new( 'about.' . $self->instance_id, undef );
    my $good_printers_action =
      Glib::IO::SimpleAction->new( 'good-printers.' . $self->instance_id,
        undef );
    my $app = $self->app->_app;
    $about_action->signal_connect(
        'activate',
        sub {
            $self->_show_about_dialog;
        }
    );
    $good_printers_action->signal_connect(
        activate => sub {
            $self->_show_recommended_printers;
        }
    );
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
    $app->add_action($about_action);
    $app->add_action($good_printers_action);
    $file_menu->append( 'Open',    'app.open.' . $self->instance_id );
    $file_menu->append( 'Save',    'app.save.' . $self->instance_id );
    $file_menu->append( 'Save as', 'app.save-as.' . $self->instance_id );
    $help_menu->append( 'Buy printers and supplies',
        'app.good-printers.' . $self->instance_id );
    $help_menu->append( 'About and contact',
        'app.about.' . $self->instance_id );
    $menu_model->append_submenu( 'File', $file_menu );
    $menu_model->append_submenu( 'Help', $help_menu );
    my $popover = Gtk4::PopoverMenuBar->new_from_model($menu_model);
    $box->append($popover);
}

sub _show_recommended_printers($self) {
    my $win = Gtk4::Window->new;
    $win->set_title('Recommended printers and supplies');
    $win->set_default_size( 1000, 700 );

    my $scroll = Gtk4::ScrolledWindow->new;
    my $box    = Gtk4::Box->new( 'vertical', 1 );
    $scroll->set_child($box);

    my $explain  = Gtk4::Label->new(undef);
    my @products = (
        {
            url         => 'https://amzn.to/3V7oV7p',
            country     => 'USA',
            description =>
'Tested printer, uses standard protocol, advertised as only working by bluetooth but the model I got works by usb too. Perfectly supported',
            image => 'images/printer-1.jpg',
        },
        {
            url         => 'https://amzn.to/3ULFuFz',
            country     => 'USA',
            description => 'Rolls of normal thermal papel',
            image       => 'images/roll-3.jpg',
        },
        {
            url         => 'https://amzn.to/3YHWT2Z',
            country     => 'USA',
            description => 'Rolls of thermal stickers',
            image       => 'images/roll-4.jpg',
        },
        {
            url         => 'https://amzn.to/48J48fR',
            country     => 'Europe',
            description =>
'Advertised as having bluetooth and usb support, works fine, Perfectly supported',
            image => 'images/printer-2.jpg',
        },
        {
            url         => 'https://amzn.to/3YXWjj1',
            country     => 'Europe',
            description =>
'Tested printer, uses standard protocol, advertised as only working by bluetooth but the model I got works by usb too. Perfectly supported',
            image => 'images/printer-1.jpg',
        },
        {
            url         => 'https://amzn.to/4elBYZC',
            country     => 'Europe',
            description => 'Rolls of normal thermal papel',
            image       => 'images/roll-1.jpg',
        },
        {
            url         => 'https://amzn.to/4eno7BK',
            country     => 'Europe',
            description => 'Rolls of thermal stickers',
            image       => 'images/roll-2.jpg',
        },
    );
    $explain->set_markup(
        '<b><big>Recommended products:</big></b>

<small>[PROMOTED CONTENT] I get a comission each time you buy one of those products using these links.</small>'
    );
    $explain->set_halign('start');

    $box->append($explain);

    for my $product (@products) {
        my $product_box = Gtk4::Box->new( 'horizontal', 10 );
        my $image_file  = Exd->root->child( $product->{image} );
        my $image       = Gtk4::Image->new_from_file($image_file);
        $image->set_pixel_size(256);
        $product_box->append($image);
        my $right_side_product_box = Gtk4::Box->new( 'vertical', 10 );
        my $label_available_in     = Gtk4::Label->new(undef);
        $label_available_in->set_halign('start');
        $label_available_in->set_markup(
            '<small>Available in: ' . $product->{country} . '</small>' );
        $right_side_product_box->append($label_available_in);
        my @lines = split /\n/, $product->{description};

        for ( my $i = 0 ; 1 ; $i++ ) {
            if ( !( $i < scalar @lines ) ) {
                last;
            }
            my $line      = $lines[$i];
            my $size_line = 85;
            if ( length $line > $size_line ) {
                splice @lines, $i, 1, substr( $line, 0, $size_line ),
                  substr( $line, $size_line );
            }
        }
        $product->{description} = join "\n", @lines;
        my $label_description = Gtk4::Label->new( $product->{description} );
        $label_description->set_halign('start');
        $right_side_product_box->append($label_description);
        my $buy_button = Gtk4::Button->new_with_label('Buy now');
        $buy_button->set_margin_end(60);
        $buy_button->set_halign('end');
        $buy_button->signal_connect(
            clicked => sub {
                my $launcher = Gtk4::UriLauncher->new( $product->{url} );
                $launcher->launch( $self->window, undef, undef );
            }
        );
        $buy_button->set_hexpand(1);
        $right_side_product_box->append($buy_button);
        $product_box->append($right_side_product_box);
        $box->append($product_box);
    }

    $win->set_child($scroll);
    $win->set_transient_for( $self->window );
    $win->present;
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

            $self->file_format->set_script($script);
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

sub _update_editor_buffer($self) {
    my $editor = $self->_editor;
    if ( defined $editor ) {
        my $buffer = $editor->get_buffer();
        $buffer->set_text( $self->file_format->get_script, -1 );
    }
}

sub _populate_preview( $self, $box_editor_preview ) {
    my $preview_picture       = Gtk4::Picture->new;
    my $preview_scroll_window = Gtk4::ScrolledWindow->new;
    $self->_preview_widget($preview_scroll_window);
    $preview_scroll_window->set_child($preview_picture);
    $preview_scroll_window->set_property( 'width-request', 384 );
    $box_editor_preview->append($preview_scroll_window);
    $self->_generate_preview_file();
}

sub _generate_preview_file( $self, $verbose = 1 ) {
    $self->_preview_file(1) if -f $self->_preview_file;
    my $device =
      Exd::DeviceToImage->new( output_file => '' . $self->_preview_file );
    $self->_run_script( $device, $verbose );
}

sub _preview_file( $self, $inc = 0 ) {
    if ($inc) {
        $self->_preview_number( $self->_preview_number + 1 );
    }
    my $i = $self->_preview_number;
    $self->_tempdir_previews->child("preview-$i.png");
}

sub _tempdir_previews($self) {
    if ( !defined $self->_tempdir_previews_guts ) {
        $self->_tempdir_previews_guts( Path::Tiny->tempdir );
    }
    return $self->_tempdir_previews_guts;
}

sub _run_script( $self, $device = undef, $verbose = 1 ) {
    my $buffer     = $self->_editor->get_buffer;
    my $begin_iter = $buffer->get_iter_at_offset(0);
    my $end_iter   = $buffer->get_end_iter;
    my $script     = $buffer->get_text( $begin_iter, $end_iter, 0 );
    if ( !defined $device ) {
        $self->app->_log( $self->instance_id, 'You have to select a printer.' );
        return;
    }
    local $| = 1;
    $self->app->send_packet_to_daemon(
        $self,
        {
            type => 'run_script',
            data => {
                exd_dir => '' . $self->file_format->dir,
                device  => $device->serialize,
                verbose => $verbose,
            }
        }
    );
}

sub _on_receive_price($self) {
    my $price          = $self->_price;
    my $discount       = $self->_discount;
    my $starting_price = $self->_starting_price;
    if ( !$self->_is_showing_paywall ) {
        return;
    }
    my $window_price_discount = $self->_window_price_discount;
    if ( !defined $window_price_discount ) {
        return;
    }
    my $box = Gtk4::Box->new( 'horizontal', 10 );
    {
        $box->set_halign('center');
        $starting_price =~ s/^(.)$/0$1/;
        $starting_price =~ s/(..)$/.$1/;
        $starting_price =~ s/^\./0./;
        if ($price < 2) {
            my $label_free     = Gtk4::Label->new(undef);
            $label_free->set_markup("<big>Free now forever for limited time! Normal price: $starting_price</big>");
            $box->append($label_free);
            next;
        }
        my $discount_label = Gtk4::Label->new(undef);
        $discount_label->set_markup("-$discount%");
        $price          =~ s/^(.)$/0$1/;
        $price          =~ s/(..)$/.$1/;
        $price          =~ s/^\./0./;
        my $starting_price_label = Gtk4::Label->new;
        $starting_price_label->set_markup("<small><s>$starting_price€</s></small>");
        $discount_label->add_css_class('discount');

        if ( !defined $price ) {
            return;
        }
        my $price_label = Gtk4::Label->new(undef);
        $price_label->set_markup("<big>$price€</big>");
        $box->append($price_label);
        if ( defined $discount && $discount > 2 ) {
            $box->append($starting_price_label);
            $box->append($discount_label);
        }
    }
    $window_price_discount->set_child($box);
}

sub receive_packet( $self, $packet ) {
    if ( $packet->{type} eq 'price' ) {
        my $data = $packet->{data};
        my ( $price, $discount, $starting_price ) =
          $data->@{ 'price', 'discount', 'starting_price' };
        $self->_price($price);
        $self->_discount($discount);
        $self->_starting_price($starting_price);
        $self->_on_receive_price;
        return;
    }
    if ( $packet->{type} eq 'log' ) {
        my $data = $packet->{data};
        $data =~ s/\s+$//;
        $data =~ s/^\s+//;
        if ( $data =~ /^\s*$/ ) {
            return;
        }
        $data .= "\n";
        $self->_add_to_log($data);
        return;
    }
    if ( $packet->{type} eq 'save-return' ) {
        my $data = $packet->{data};
        $self->_safe_to_exit( $data->{safe_to_exit} );
        if ( $self->_want_to_close && $self->_safe_to_exit ) {
            $self->window->close;
        }
        return;
    }
    if ( $packet->{type} eq 'activated!' ) {
        $self->mark_activated;
        return;
    }
    warn 'Packet not recognized ' . Data::Dumper::Dumper $packet;
}

sub mark_activated($self) {
    $self->_activated(1);
}

sub _add_to_log( $self, $text ) {
    my $execute_log = $self->_execute_log;
    my $buffer      = $execute_log->get_buffer;
    my $end_iter    = $buffer->get_end_iter;

    $buffer->insert( $end_iter, $text, -1 );
}

sub _on_preview($self) {
    my $scroll = $self->_preview_widget;
    if (
        -f $self->_preview_file
        && ( !defined $self->_last_valid_preview_file
            || $self->_last_valid_preview_file ne $self->_preview_file )
      )
    {
        $self->_last_valid_preview_file( $self->_preview_file );
        my $preview_picture = Gtk4::Picture->new;
        $preview_picture->set_filename( '' . $self->_preview_file );
        my $image = GD::Image->new( '' . $self->_preview_file );
        $preview_picture->set_property( 'width-request', $image->width );
        $preview_picture->set_halign('end');
        $preview_picture->set_valign('start');
        $preview_picture->set_property( 'height-request', $image->height );
        $scroll->set_child($preview_picture);
    }
}

sub _open_fonts_gallery($self) {
    my $font_gallery = Exd::Gui::FontGallery->new( instance => $self );
    $font_gallery->start;
}

sub _create_gallery_image( $self, $hash ) {
    my $picture    = Gtk4::Picture->new;
    my $image_file = $self->file_format->get_image($hash);
    $picture->set_property( 'width-request',  180 );
    $picture->set_property( 'height-request', 180 );
    $picture->set_content_fit('fill');
    $picture->set_filename($image_file);
    return $picture;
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
                            $self->app->_log( $self->instance_id,
                                "$file is not png." );
                            return;
                        }
                        $self->file_format->add_png_image(
                            path($file)->slurp_raw, $label );
                        $buffer->set_text( '', -1 );
                        $self->_update_gallery_images( $window,
                            $images_scroll );
                    };
                    if ($@) {
                        warn $@;
                        $self->app->_log( $self->instance_id, $@ );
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

sub _update_gallery_images( $self, $window, $images_scroll ) {
    my %image_hashes_to_label = $self->file_format->image_hashes_to_label->%*;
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
                    $self->set_clipboard("\$exd->get_image('$hash')");
                    $window->close;
                }
            );
            $copy_gd->signal_connect(
                'clicked',
                sub {
                    $self->set_clipboard("\$exd->get_image_gd('$hash')");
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
                    $self->set_clipboard(
                        "\$exd->get_image_from_label('$label')");
                    $window->close;
                }
            );
            $copy_gd->signal_connect(
                'clicked',
                sub {
                    $self->set_clipboard(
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

sub _get_row_image( $self, $i, $gallery_box, $row_image ) {
    if ( $i % 3 == 0 ) {
        $row_image = Gtk4::Box->new( 'horizontal', 10 );
        $gallery_box->append($row_image);
    }
    return $row_image;
}

sub set_clipboard( $self, $text ) {
    my $display   = Gdk::Display::get_default();
    my $clipboard = $display->get_clipboard;
    my $wrapper =
      Glib::Object::Introspection::GValueWrapper->new( 'Glib::String', $text );
    $clipboard->set($wrapper);
}

sub _save_as_action($self) {
    my $file_format = $self->file_format;
    my $dialog      = Gtk4::FileDialog->new;
    $dialog->set_initial_name('project.exd');
    $dialog->save(
        $self->window,
        undef,
        sub ( $source, $res, $data ) {
            eval {
                my $file = $dialog->save_finish($res);
                $file = $file->get_path;
                $self->_send_save_request( '' . $file_format->dir, $file );
            };
        }
    );
}

sub _open_action($self) {
    my $file_format = $self->file_format;
    my $dialog      = Gtk4::FileDialog->new;
    $dialog->set_initial_name('project.exd');
    my $window = $self->window;
    $dialog->open(
        $window, undef,
        sub ( $source, $res, $data ) {
            my $file;
            eval { $file = $dialog->open_finish($res); };
            if ($@) {
                $self->app->_log( $self->instance_id, $@ );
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
                        $self->app->_log( $self->instance_id, $@ );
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
    $window->set_title( "Hiperthermia (Thermal Printer) "
          . ( $self->_exd->debug ? 'DEBUG ' : '' )
          . path( $self->_save_path )->basename );
    $self->file_format( Exd::FileFormat->from_zip_file($file) );
    $self->_update_editor_buffer;
}

sub _save_action($self) {
    my $instance_id = $self->instance_id;
    my $file_format = $self->file_format;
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

sub _send_get_price($self) {
    $self->app->send_packet_to_daemon(
        $self,
        {
            type => 'get-price',
        }
    );
}

sub _send_save_request( $self, $exd_dir, $dest_file ) {
    $self->app->send_packet_to_daemon(
        $self,
        {
            type => 'save',
            data => {
                exd_dir   => $exd_dir,
                dest_file => $dest_file,
            }
        }
    );
}
1;

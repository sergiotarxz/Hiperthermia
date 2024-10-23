package Exd::Gui::FontGallery;

use v5.40.0;

use strict;
use warnings;
use utf8;

use Moo;

use Pango;
use Exd::Fontconfig;

has instance    => ( is => 'ro', required => 1 );
has _window     => ( is => 'rw', );
has _fontconfig => ( is => 'lazy' );

sub _build__fontconfig($self) {
    return Exd::Fontconfig->new;
}

sub start($self) {
    my $window = Gtk4::Window->new;
    $self->_window($window);
    $self->_update_window;
    $window->present;
}

sub _update_window($self) {
    my $window = $self->_window;
    $window->set_default_size( 650, 600 );
    $window->set_title('Font gallery');
    $window->set_transient_for( $self->instance->window );
    my $box_window       = Gtk4::Box->new( 'horizontal', 10 );
    my $box_system_fonts = Gtk4::Box->new( 'vertical',   10 );
    my $box_exd_fonts    = Gtk4::Box->new( 'vertical',   10 );
    $self->_generate_system_fonts($box_system_fonts);
    $self->_generate_exd_fonts($box_exd_fonts);
    $box_window->append($box_system_fonts);
    $box_window->append($box_exd_fonts);
    $box_window->set_hexpand(1);
    $box_window->set_vexpand(1);
    $window->set_child($box_window);
}

sub _generate_system_fonts( $self, $box ) {
    my $label       = Gtk4::Label->new('System fonts');
    my $font_window = Gtk4::ScrolledWindow->new;
    $font_window->set_vexpand(1);
    $font_window->set_hexpand(1);
    $box->append($label);
    my $box_fonts = Gtk4::Box->new( 'vertical', 10 );
    $box_fonts->set_vexpand(1);
    $box_fonts->set_hexpand(1);
    my %seen_fonts;

    for my $font ( $self->_fontconfig->list_fonts->@* ) {
        if ( $seen_fonts{ $font->{family} . '#' . $font->{style} } ) {
            next;
        }
        $seen_fonts{ $font->{family} . '#' . $font->{style} } = 1;
        $self->_create_box_for_system_font( $font, $box_fonts );
    }
    $font_window->set_child($box_fonts);
    $box->append($font_window);
    $box->set_hexpand(1);
    $box->set_vexpand(1);
}

sub _create_box_for_system_font( $self, $font, $box ) {
    my $family     = $font->{family};
    my $style      = $font->{style};
    my $file      = $font->{file};
    my $box_font   = Gtk4::Box->new( 'vertical', 10 );
    my $font_label = Gtk4::Label->new("$family $style");
    my $dest       = Pango::FontDescription->from_string("$family $style 10");
    my $attributes = Pango::AttrList->new;
    my $attr       = Pango::AttrFontDesc->new($dest);
    $attributes->insert($attr);
    $font_label->set_attributes($attributes);
    $font_label->set_halign('start');
    $font_label->set_hexpand(1);
    $box_font->append($font_label);
    $box_font->set_hexpand(1);
    my $box_buttons = Gtk4::Box->new( 'horizontal', 10 );
    my $button_copy = Gtk4::Button->new_with_label('Copy to file');
    $button_copy->signal_connect(clicked => sub {
        $self->instance->file_format->fontconfig->import_font($file);
        $self->_update_window;
    });
    $box_buttons->set_margin_start(10);
    $box_buttons->append($button_copy);
    $box_font->append($box_buttons);
    $box->append($box_font);
}

sub _create_box_for_exd_font($self, $font, $box) {
    my $family     = $font->{family};
    my $style      = $font->{style};
    my $box_font   = Gtk4::Box->new( 'vertical', 10 );
    my $font_label = Gtk4::Label->new("$family $style");
    my $dest       = Pango::FontDescription->from_string("$family $style 10");
    my $attributes = Pango::AttrList->new;
    my $attr       = Pango::AttrFontDesc->new($dest);
    $attributes->insert($attr);
    $font_label->set_attributes($attributes);
    $font_label->set_halign('start');
    $font_label->set_hexpand(1);
    $box_font->append($font_label);
    $box_font->set_hexpand(1);
    my $box_buttons = Gtk4::Box->new( 'horizontal', 10 );
    my $button_copy = Gtk4::Button->new_with_label('Copy to clipboard');
    $button_copy->signal_connect( clicked => sub {
       $self->instance->set_clipboard("'$family $style'");
       $self->_window->close;
    });
    $box_buttons->set_margin_start(10);
    $box_buttons->append($button_copy);
    $box_font->append($box_buttons);
    $box->append($box_font);
}

sub _generate_exd_fonts( $self, $box ) {
    my $label       = Gtk4::Label->new('File fonts');
    my $font_window = Gtk4::ScrolledWindow->new;
    $font_window->set_vexpand(1);
    $font_window->set_hexpand(1);
    $box->append($label);
    my $box_fonts = Gtk4::Box->new( 'vertical', 10 );
    $box_fonts->set_vexpand(1);
    $box_fonts->set_hexpand(1);
    my %seen_fonts;

    for my $font ( $self->instance->file_format->fontconfig->list_fonts->@* ) {
        if ( $seen_fonts{ $font->{family} . '#' . $font->{style} } ) {
            next;
        }
        $seen_fonts{ $font->{family} . '#' . $font->{style} } = 1;
        $self->_create_box_for_exd_font( $font, $box_fonts );
    }
    $font_window->set_child($box_fonts);
    $box->append($font_window);
    $box->set_hexpand(1);
    $box->set_vexpand(1);
}
1;

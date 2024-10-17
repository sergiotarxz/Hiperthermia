package Exd::Utils::String;

use v5.40.0;

use strict;
use warnings;
use utf8;

use Encode qw/decode/;

sub print_text($class, $text, $font, $font_size) {
    my $height;
    my $surface = Cairo::ImageSurface->create( 'argb32', 380, 500 );
    my $cr      = Cairo::Context->create($surface);
    my $layout = Pango::Cairo::create_layout($cr);
    my $context = $layout->get_context;
    my $metrics = $context->get_metrics($font, undef);
    $height = ($metrics->get_ascent + $metrics->get_descent + $layout->get_spacing) / 1024;
    my @lines = $class->_split_text_lines( $text, 380, $font, $font_size );
    my $current_image;
    my $tempdir = Path::Tiny->tempdir;
    my $i = 0;
    while (@lines) {
        my $file    = $tempdir->child("result-@{[$i++]}.png");
        say ''.$file;
        my $current_line = shift @lines;
        
        my $surface = Cairo::ImageSurface->create( 'argb32', 380, $height );
        my $cr      = Cairo::Context->create($surface);
        $cr->set_source_rgb( 1, 1, 1 );

        $cr->rectangle( 0, 0, 380, $height );

        $cr->fill;
        $cr->set_source_rgb( 0, 0, 0 );

        my $x      = 0;
        for my $part (@$current_line) {
            $cr->move_to( 0, 0 );
            my $layout = Pango::Cairo::create_layout($cr);
            my $context = $layout->get_context;
            my $metrics = $context->get_metrics($font, undef);
            if ( !ref $part ) {
                Pango::Cairo::update_layout( $cr, $layout );
                $layout->set_text($part);
                $layout->set_font_description($font);
                $cr->move_to( $x, 0 );
                my ($new_x) = $layout->get_pixel_size;
                $x += $new_x;
                Pango::Cairo::show_layout( $cr, $layout );
                next;
            }
            my $gd_image   = $part;
            my $tempdir    = Path::Tiny->tempdir( CLEANUP => 0 );
            my $image_file = $tempdir->child('out.png');
            $gd_image->_file($image_file);
            my $image      = Cairo::ImageSurface->create_from_png($image_file);
            my $ori_width  = $gd_image->width;
            my $ori_height = $gd_image->height;
            my $scale_w    = $font_size / $ori_width;
            my $total_height = ($height) / $scale_w;

            my $scale_h      = $font_size / $ori_height;
            $cr->save;
            $cr->scale( $scale_w, $scale_h );
            $cr->set_source_surface(
                $image,
                $x / $scale_w,
                ((($metrics->get_ascent / 1024 - $metrics->get_descent / 1024 - $layout->get_baseline / 1024 )) / $scale_h),
            );
            $cr->paint;
            $cr->restore;
            $x += $font_size;
        }

        $surface->write_to_png( $file . '' );
        my $image = GD::Image->newFromPng( $file . '' );
        if (!defined $current_image) {
            my $new_current = GD::Image->new( $image->width,
                $image->height );
            $new_current->copy( $image, 0, $image->height, 0, 0,
                $image->width, $image->height );
            $current_image = $image;
            next;
        }
        my $new_current = GD::Image->new( $current_image->width,
            $current_image->height + $image->height );
        $new_current->copy( $current_image, 0, 0, 0, 0,
            $current_image->width, $current_image->height);
        $new_current->copy( $image, 0, $current_image->height, 0, 0,
            $image->width, $image->height );
        $current_image = $new_current;
    }
    return $current_image;
}

sub _split_text_lines( $class, $text, $max_width, $font, $font_size ) {
    my @return;
    my @lines;
    if ( !ref $text ) {
        @lines = map { $_ } split "\n", $text, -1;
    }
    else {
        my $i = 0;
        for my $element (@$text) {
            if ( ref $element ) {
                push @lines, $element;
                $i++;
                next;
            }
            $element = $element;
            push @lines, $element;
            $i++;
        }
    }
    my $surface = Cairo::ImageSurface->create( 'argb32', 380, 100 );
    my $cr      = Cairo::Context->create($surface);
    my $layout  = Pango::Cairo::create_layout($cr);
    $layout->set_font_description($font);
    while (@lines) {
        my $current_line = $class->_get_next_line( \@lines );
        my ( $w, $h ) =
          $class->_get_size_text( $cr, $layout, $font, $font_size, $current_line );
        my $final_line = [];
        my $remainder  = [];
        if ( $w >= $max_width ) {
          LOOP_SPLIT: while (1) {
                my $word = $class->_get_word($current_line);
                if ( !defined $word ) {
                    die 'wtf?';
                }
                my ( $w, $h ) =
                  $class->_get_size_text( $cr, $layout, $font, $font_size,
                    $class->_join_line_with_word( $final_line, $word ) );
                if ( $w > $max_width ) {
                    my ( $w_cutted_word, $h_cutted_word ) =
                      $class->_get_size_text( $cr, $layout, $font, $font_size,
                        [$word] );
                    if ( $w_cutted_word > $max_width ) {
                        my $i = 0;
                        $final_line = $class->_join_line_with_word( $final_line, $word );
                        my $last_cut;
                        while (1) {
                            my $possible_cut =
                              $class->_substr_line( $final_line, 0, $i );
                            my ( $w_cutted_word, $h_cutted_word ) =
                              $class->_get_size_text( $cr, $layout, $font, $font_size,
                                $possible_cut );
                            if ( $w_cutted_word > $max_width ) {
                                $remainder =
                                  $class->_substr_line( [ @$final_line, @$current_line ],
                                    $i - 1, undef, 1);
                                say $remainder;
                                $final_line =
                                  $class->_substr_line( $final_line, 0, $i - 1 );
                                $current_line = $final_line;
                                last LOOP_SPLIT;
                            }
                            $i++;
                        }
                    }
                    $remainder = $class->_unshift_line_with_word( $word, $current_line );
                    $current_line = $final_line;
                    last;
                }
                $final_line = $class->_join_line_with_word( $final_line, $word );
            }
        }
        $remainder->[0] =~ s/^\s+//
          if defined $remainder->[0] && !( ref $remainder->[0] );
        unshift @lines, @$remainder if scalar @$remainder > 0;
        push @return, $current_line;
    }
    return @return;
}

sub _get_next_line($class, $lines) {
    my @result;
    my $last_is_image = 0;
    my $first         = 1;
    my $finish        = 0;
    state $calls = 0;
    $calls++;
    while (1) {
        my $current_line = shift @$lines;
        my $pre_split;
        my $post_split;
        if ( !defined $current_line ) {
            last;
        }
        if (   ( !( ref $current_line ) && !$first && !$last_is_image )
            || ( $current_line =~ /^(.*?)?\n(.*)?$/s ) )
        {
            $pre_split  = $1 if defined $1;
            $post_split = $2 if defined $2;
            $finish     = 1;
        }
        $first         = 0;
        $last_is_image = !!( ref $current_line );
        if ($finish) {
            if ($post_split) {
                push @result, $pre_split if $pre_split || $post_split;
                unshift @$lines, $post_split if $post_split;
            }
            else {
                unshift @$lines, $current_line;
            }
            last;
        }
        push @result, $current_line;
    }
    return \@result;
}

sub _get_size_text( $class, $cr, $layout, $font, $font_size, $text ) {
    my $x = 0;
    my $i;
    for my $element (@$text) {
        $cr->move_to( $x, 0 );
        if ( ref $element ) {
            $x += $font_size;
            next;
        }
        $layout->set_text($element);
        $layout->set_font_description($font);
        my ($new_x) = $layout->get_pixel_size;
        warn $new_x;
        $x += $new_x;
    }
    return $x;
}

sub _get_word($class, $line) {
    if ( ref $line->[0] ) {
        return shift @$line;
    }
    return unless @$line;
    $line->[0] =~ /^(\s*\S*)(.*)$/;
    if ( $2 eq '' ) {
        shift @$line;
    }
    else {
        $line->[0] = $2;
    }
    return $1;
}

sub _join_line_with_word( $class, $line, $word ) {
    my $result = [@$line];
    if (   scalar @$result == 0
        || scalar @$result == 0
        || ref $word
        || ref $result->[$#$result] )
    {
        push @$result, $word;
    }
    else {
        $result->[$#$result] .= $word;
    }
    return $result;

}

sub _substr_line( $class, $text, $offset, $how_much = undef, $verbose = 0 ) {
    my $result        = [];
    my $cur_offset    = 0;
    my $element       = 0;
    my $needed_offset = 0;
    while ( $cur_offset < $offset ) {
        if ( !defined $text->[$element] ) {
            die 'Overflow';
        }
        if ( ref $text->[$element] ) {
            $cur_offset += 1;
        }
        else {
            my $length = ( length $text->[$element] ) - 1;
            say "length: $length cur_offset: $cur_offset, offset: $offset" if $verbose;
            if ( $cur_offset + $length >= $offset ) {
                $needed_offset = $offset - $cur_offset;
                last;
            }
            $cur_offset += $length;
        }
        $element++;
    }
    my $gotten = 0;
    while ( !defined $how_much || $gotten < $how_much ) {
        if ( !defined $text->[$element] ) {
            last;
        }
        if ( ref $text->[$element] ) {
            push @$result, $text->[$element];
            $gotten += 1;
        }
        else {
            my $substr_length = ( length $text->[$element] ) - $needed_offset;
            print Data::Dumper::Dumper $how_much if $verbose;
            if ( defined $how_much && $gotten + $substr_length > $how_much ) {
                $substr_length = $how_much - $gotten;
            }
            $result = $class->_join_line_with_word( $result, substr $text->[$element],
                $needed_offset, $substr_length );
            $needed_offset = 0;
            $gotten += $substr_length;
        }
        $element++;
    }
    return $result;
}

sub _unshift_line_with_word( $self, $word, $line ) {
    my $result = [@$line];
    if ( defined $result->[0] && !ref $result->[0] ) {
        $result->[0] = $word . $result->[0];
    }
    else {
        unshift @$result, $word;
    }
    return $result;

}
1;

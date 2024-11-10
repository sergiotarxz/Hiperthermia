package Exd::Fontconfig;

use v5.40.0;

use strict;
use warnings;
use utf8;

use Moo;

sub list_fonts($self) {
    my $fonts = $self->_list_fonts_c;
    return $fonts;
}
1;

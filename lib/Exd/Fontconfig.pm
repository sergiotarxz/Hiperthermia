package Exd::Fontconfig;

use v5.40.0;

use strict;
use warnings;
use utf8;

use Moo;

use Inline C => DATA => LIBS => '-lfontconfig -lfreetype';

sub list_fonts($self) {
    my $fonts = $self->_list_fonts_c;
    return $fonts;
}
1;
__DATA__
__C__
#include <stdio.h>
#include <fontconfig/fontconfig.h>

AV *
_list_fonts_c(SV *self) {
    AV *return_array = newAV();
    FcConfig *config = FcConfigGetCurrent();
    FcFontSet *fonts = FcConfigGetFonts(config, FcSetSystem);
    if (fonts == NULL) {
        return return_array;
    }
    for (int i = 0; i < fonts->nfont; i++) {
        FcPattern *pattern = fonts->fonts[i];
        FcChar8 *family;
        FcChar8 *style;
        FcChar8 *file;
        FcPatternGetString(pattern, FC_FAMILY, 0, &family);
        FcPatternGetString(pattern, FC_STYLE, 0, &style);
        FcPatternGetString(pattern, FC_FILE, 0, &file);
        char *familyKey;
        HV *hash = newHV();
        SV *hash_ref = newRV_noinc((SV *) hash);
        hv_stores(hash, "family", newSVpv(family, 0));
        hv_stores(hash, "style",  newSVpv(style, 0));
        hv_stores(hash, "file",   newSVpv(file, 0));
        av_push(return_array, hash_ref);
    }
    return return_array;
}

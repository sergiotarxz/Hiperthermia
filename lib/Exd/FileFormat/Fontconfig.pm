package Exd::FileFormat::Fontconfig;

use v5.40.0;

use strict;
use warnings;

use Moo;
use Path::Tiny;

use Data::Dumper;

use Inline C => DATA => LIBS => '-lfontconfig -lfreetype';

has exd => (is => 'ro', required => 1, weak_ref => 1);

sub set_current($self) {
    my $exd_font_dir = $self->_font_dir;
    my $dir = $exd_font_dir->child('dir');
    my $config = $exd_font_dir->child('config');
    $self->_set_current_c(''.$dir);
}

sub list_fonts($self) {
    return $self->_list_fonts_c;
}

sub _font_dir($self) {
    return $self->exd->dir->child('fonts');
}

sub migration1($self) {
    my $exd = $self->exd;
    my $app_font_dir = path(__FILE__)->parent->parent->parent->parent->child('fonts/dir');
    my $exd_font_dir = $self->_font_dir->child('dir');
    $exd_font_dir->mkpath;
    $app_font_dir->visit(sub ($path, $state) {
        return if !-f $path;
        my $new_file = $exd_font_dir->child($path->relative($app_font_dir).'');
        $new_file->parent->mkpath;
        system 'cp', '-v', $path, $new_file;
    });
#    $self->set_current;
#    print Data::Dumper::Dumper $self->list_fonts;
}
1;
__DATA__
__C__
#include <stdio.h>
#include <fontconfig/fontconfig.h>

void
_set_current_c(SV *self, char *font_dir) {
    FcConfig *new_config = FcConfigCreate();
    FcConfigAppFontAddDir(new_config, font_dir);
    FcConfigBuildFonts(new_config);
    FcConfigSetCurrent(new_config);
}

AV *
_list_fonts_c(SV *self) {
    AV *return_array = newAV();
    FcConfig *config = FcConfigGetCurrent();
    FcFontSet *fonts = FcConfigGetFonts(config, FcSetApplication);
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
        SV *hash_ref = newRV_inc((SV *) hash);
        hv_stores(hash, "family", newRV_inc(sv_2mortal(newSVpv(family, 0))));
        hv_stores(hash, "style",  newRV_inc(sv_2mortal(newSVpv(style, 0))));
        hv_stores(hash, "file",   newRV_inc(sv_2mortal(newSVpv(file, 0))));
        av_push(return_array, hash_ref);
    }
    return return_array;
}

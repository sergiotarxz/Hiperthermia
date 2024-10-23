package Exd::FileFormat::Fontconfig;

use v5.40.0;

use strict;
use warnings;

use Digest::SHA qw/sha256_hex/;
use Moo;
use Path::Tiny;

use Data::Dumper;

use Inline C => DATA => LIBS => '-lfontconfig -lfreetype';

has exd => ( is => 'ro', required => 1, weak_ref => 1 );

sub set_current($self) {
    my $exd_font_dir = $self->_font_dir;
    my $dir          = $exd_font_dir->child('dir');
    my $config       = $exd_font_dir->child('config');
    $self->_set_current_c( '' . $dir );
}

sub restore_system_config($self) {
    $self->_restore_system_config_c;
}

sub list_fonts($self) {
    my $fonts = $self->_list_fonts_c($self->_font_dir->child('dir'));
    return $fonts;
}

sub _font_dir($self) {
    return $self->exd->dir->child('fonts');
}

sub import_font($self, $file) {
    my $exd_font_dir = $self->_font_dir->child('dir');
    my $font_file = path($file);
    my $sha = sha256_hex $font_file->slurp_raw;
    system 'cp', '-v', $font_file, $exd_font_dir->child($sha);
    my $name = $font_file->basename;
    $name =~ s/\..*?$//;
    eval {
        $self->_add_font_to_database($name, $sha);
    };
    if ($@) {
        warn $@;
    }
}

sub migration1($self) {
    my $exd = $self->exd;
    my $app_font_dir =
      path(__FILE__)->parent->parent->parent->parent->child('fonts/dir');
    my $exd_font_dir = $self->_font_dir->child('dir');
    $exd_font_dir->mkpath;
    $app_font_dir->visit(
        sub ( $path, $state ) {
            return if !-f $path;
            my $new_file =
              $exd_font_dir->child( $path->relative($app_font_dir) . '' );
            $new_file->parent->mkpath;
            system 'cp', '-v', $path, $new_file;
        }
    );
}

sub migration2($self) {
    my $exd          = $self->exd;
    my $exd_font_dir = $self->_font_dir->child('dir');
    my @font_files;

    $exd_font_dir->visit(
        sub ( $path, $state ) {
            return if !-f $path;
            push @font_files, $path;
        },
        { recurse => 1 }
    );

    for my $font_file (@font_files) {
        my $sha = sha256_hex $font_file->slurp_raw;
        system 'cp', '-v', $font_file, $exd_font_dir->child($sha);
        system 'rm', $font_file;
        my $name = $font_file->basename;
        $name =~ s/\..*?$//;
        $self->_add_font_to_database($name, $sha);
    }
}

sub _add_font_to_database($self, $font_name, $hash) {
    my $dbh = $self->exd->dbh;
    $dbh->do('INSERT INTO font_hash_to_name (hash, name) VALUES (?, ?);', {},
        $hash, $font_name);
}
1;
__DATA__
__C__
#include <stdio.h>
#include <fontconfig/fontconfig.h>

FcConfig *old_system_config = NULL;

void
_restore_system_config_c(SV *self) {
    if (old_system_config != NULL) {
        FcConfigSetCurrent(old_system_config);
    }
}

void
_set_current_c(SV *self, char *font_dir) {
    if (old_system_config == NULL) {
        old_system_config = FcConfigGetCurrent();
    }
    FcConfig *new_config = FcConfigCreate();
    FcConfigAppFontAddDir(new_config, font_dir);
    FcConfigBuildFonts(new_config);
    FcConfigSetCurrent(new_config);
}

AV *
_list_fonts_c(SV *self, char *font_dir) {
    AV *return_array = newAV();
    FcConfig *config = FcConfigCreate();
    FcConfigAppFontAddDir(config, font_dir);
    FcConfigBuildFonts(config);
    FcFontSet *fonts = FcConfigGetFonts(config, FcSetApplication);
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

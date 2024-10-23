package Exd::FileFormat::DB::Migrations;

use v5.40.0;

use strict;
use warnings;
use utf8;

use feature 'signatures';
use Exd::FileFormat::Fontconfig;

sub MIGRATIONS {
    return (
        'CREATE TABLE options (
            name TEXT PRIMARY KEY,
            value TEXT
        );',
        'CREATE TABLE label_to_image_hash (
            label TEXT NOT NULL PRIMARY KEY,
            hash TEXT NOT NULL
        );',
        sub ($exd, $dbh) {
            my $fontconfig = Exd::FileFormat::Fontconfig->new(exd => $exd);
            $fontconfig->migration1;
        },
        'CREATE TABLE font_hash_to_name (
            hash TEXT NOT NULL PRIMARY KEY,
            name TEXT NOT NULL
        );',
        sub ($exd, $dbh) {
            eval {
                my $fontconfig = Exd::FileFormat::Fontconfig->new(exd => $exd);
                $fontconfig->migration2;
            };
            if ($@) {
                warn $@;
            }
        }
    );
}
1;

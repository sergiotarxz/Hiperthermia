package Exd::FileFormat::DB::Migrations;

use v5.40.0;

use strict;
use warnings;
use utf8;

use feature 'signatures';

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
    );
}
1;

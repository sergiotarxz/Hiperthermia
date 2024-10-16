package Exd::DB::Migrations;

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
        'CREATE TABLE cached_bluetooth_printers (
            address TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            port INTEGER NOT NULL
        );',
    );
}
1;

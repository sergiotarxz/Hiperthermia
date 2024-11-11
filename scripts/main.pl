#!/usr/bin/env perl

use v5.40.0;
use strict;
use warnings;

use File::Basename qw/dirname/;

{
    system 'perl', 'Build.PL';
    system 'perl', 'Build', 'build';
}

use blib;

use Exd::Gui;

Exd::Gui->new->start();

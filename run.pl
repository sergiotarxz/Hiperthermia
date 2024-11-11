#!/usr/bin/env perl

use v5.40.0;
use strict;
use warnings;

use File::Basename qw/dirname/;

use blib '/app/Hiperthermia';
chdir '/app/Hiperthermia';

use Exd::Gui;

Exd::Gui->new->start();

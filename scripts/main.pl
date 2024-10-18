#!/usr/bin/env perl

use v5.40.0;
use strict;
use warnings;

use Exd::Gui;

my $exd_file = $ARGV[0];

Exd::Gui->new->start($exd_file);

#!/usr/bin/env perl

use v5.40.0;
use strict;
use warnings;

use File::Basename qw/dirname/;
BEGIN {
    say dirname(dirname(__FILE__)).'/lib';
};
use lib dirname(dirname(__FILE__)).'/lib';

use Exd::Gui;

Exd::Gui->new->start();

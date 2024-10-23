package Exd::FileFormat::DB;

use v5.40.0;

use strict;
use warnings;
use utf8;

use DBI;
use Path::Tiny;

use Exd::FileFormat::DB::Migrations;

my $dbh;

sub connect {
    if ( defined $dbh ) {
        return $dbh;
    }
    my $class    = shift or die 'Missing arg class';
    my $exd = shift or die 'Missing arg exd';
    my $database = $exd->dir->child('db.sqlite3');
    $dbh = DBI->connect(
        "dbi:SQLite:dbname=$database",
        ,
        undef, undef,
        {
            RaiseError => 1,
        },
    );
    $class->_migrate($exd, $dbh);
    return $dbh;
}

sub _migrate {
    my $class = shift;
    my $exd   = shift;
    my $dbh   = shift;
    local $dbh->{RaiseError} = 0;
    local $dbh->{PrintError} = 0;
    say 'Trying to migrate';
    my @migrations = Exd::FileFormat::DB::Migrations::MIGRATIONS();
    if ( $class->get_current_migration($dbh) > @migrations ) {
        warn "Something happened there, wrong migration number.";
    }
    if ( $class->get_current_migration($dbh) >= @migrations ) {
        say STDERR "Migrations already applied.";
        return;
    }
    $class->_apply_migrations( $exd, $dbh, \@migrations );
    say 'Database migrated';
}

sub _apply_migrations {
    my $class      = shift;
    my $exd        = shift;
    my $dbh        = shift;
    my $migrations = shift;
    for (
        my $i = $class->get_current_migration($dbh) ;
        $i < @$migrations ;
        $i++
      )
    {
        local $dbh->{RaiseError} = 1;
        my $current_migration = $migrations->[$i];
        my $migration_number  = $i + 1;
        $class->_apply_migration( $exd, $dbh, $current_migration, $migration_number );
    }
}

sub _apply_migration {
    my $class             = shift;
    my $exd               = shift;
    my $dbh               = shift;
    my $current_migration = shift;
    my $migration_number  = shift;
    {
        if (ref $current_migration eq 'CODE') {
            $current_migration->($exd, $dbh);
            next;
        }
        $dbh->do($current_migration);
    }
    $dbh->do( <<'EOF', undef, 'current_migration', $migration_number );
INSERT INTO options
VALUES ($1, $2) 
ON CONFLICT (name) DO 
UPDATE SET value = $2;
EOF
}

sub get_current_migration {
    my $class  = shift;
    my $dbh    = shift;
    my $result = $dbh->selectrow_hashref( <<'EOF', undef, 'current_migration' );
select value from options where name = ?;
EOF
    return int( $result->{value} // 0 );
}
1;

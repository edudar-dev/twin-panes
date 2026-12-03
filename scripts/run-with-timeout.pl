#!/usr/bin/perl
# Usage: run-with-timeout.pl SECONDS COMMAND [ARGUMENT...]
# Runs the command in its own process group. When the time is up or this script is
# interrupted or terminated, kills the command and every process descended from it
# (exit 124, 130 or 143).
use strict;
use warnings;
use POSIX qw(setpgid);

my $seconds = shift @ARGV;
my $pid = fork();
defined($pid) or die "fork: $!";
if (!$pid) {
    setpgid(0, 0) == 0 or die "setpgid: $!";
    exec { $ARGV[0] } @ARGV;
    die "exec: $!";
}
sub process_tree {
    my ($root) = @_;
    my @listing = qx(/bin/ps -A -o pid=,ppid=);
    warn "Cannot list processes; only the step's process group will be killed\n" if $?;
    my %children;
    for (@listing) {
        my ($child, $parent) = split;
        push @{ $children{$parent} }, $child;
    }
    my @tree = ($root);
    for (my $i = 0; $i < @tree; $i++) {
        push @tree, @{ $children{ $tree[$i] } || [] };
    }
    return @tree;
}
# Descendants such as swiftpm-testing-helper lead their own process groups, so killing
# the step's group misses them. Stop them all before killing any: once a parent dies its
# children move to pid 1 and can't be found, and a running one can still start more.
sub kill_step {
    my %stopped;
    while (my @running = grep { !$stopped{$_} } process_tree($pid)) {
        kill "STOP", @running;
        $stopped{$_} = 1 for @running;
    }
    kill "KILL", -$pid, keys %stopped;
}
sub stop_step {
    my ($status, $message) = @_;
    print STDERR "$message\n";
    kill_step();
    waitpid($pid, 0);
    exit $status;
}
$SIG{ALRM} = sub { stop_step(124, "Step timed out after $seconds seconds") };
$SIG{INT} = sub { stop_step(130, "Step interrupted") };
$SIG{TERM} = sub { stop_step(143, "Step terminated") };
alarm($seconds);
waitpid($pid, 0);
my $status = $?;
alarm(0);
exit(($status & 127) ? 128 + ($status & 127) : $status >> 8);

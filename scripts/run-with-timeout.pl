#!/usr/bin/perl
# Usage: run-with-timeout.pl SECONDS COMMAND [ARGUMENT...]
# Runs the command in its own process group. When the time is up or this script is
# interrupted or terminated, kills the command and every process descended from it
# (exit 124, 130 or 143). Before killing on time-out, prints the stacks of any test
# process or app among them, so the hang can be found from the log alone.
use strict;
use warnings;
use POSIX qw(setpgid);

my $sampled_commands = qr/swiftpm-testing-helper|\.xctest\/|Twin Panes\.app/;
my $sample_seconds = 3;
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
sub print_stacks {
    for my $process (process_tree($pid)) {
        my $command = qx(/bin/ps -o command= -p $process);
        next unless $command =~ $sampled_commands;
        my $report = qx(/usr/bin/sample $process $sample_seconds -mayDie -file /dev/stdout 2>&1);
        # The list of loaded libraries that ends a report says nothing about the hang.
        $report =~ s/^Binary Images:.*//ms;
        print STDERR "Stacks of process $process: $command$report\n";
    }
}
sub stop_step {
    my ($status, $message) = @_;
    print STDERR "$message\n";
    kill_step();
    waitpid($pid, 0);
    exit $status;
}
$SIG{ALRM} = sub {
    print_stacks();
    stop_step(124, "Step timed out after $seconds seconds");
};
$SIG{INT} = sub { stop_step(130, "Step interrupted") };
$SIG{TERM} = sub { stop_step(143, "Step terminated") };
alarm($seconds);
waitpid($pid, 0);
my $status = $?;
alarm(0);
exit(($status & 127) ? 128 + ($status & 127) : $status >> 8);

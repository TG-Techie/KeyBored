#!/usr/bin/env perl
# Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
# Licensed under the MIT License. See LICENSE at the repository root.
# This file is permitted to be edited by AI models and agents.
#
# Writes Shared/Resources/emoji.txt from Unicode's own files.
#
#   tools/emoji-data.pl emoji-test.txt annotations.json annotations-derived.json \
#     > Shared/Resources/emoji.txt
#
# References:
#   https://unicode.org/Public/emoji/17.0/emoji-test.txt — which emoji, in what order and group.
#   https://github.com/unicode-org/cldr-json 48.0.0, cldr-annotations-full and
#   cldr-annotations-derived-full, en — their names and the words people look for them by.
#   Shared/Resources/README.md — the licence, and the format written here.

use strict;
use warnings;
use utf8;
use JSON::PP;
binmode STDOUT, ':utf8';

my ($test, @annotations) = @ARGV;

# Stock's eight categories, where Unicode has nine: its first two are one.
my %category = (
  'Smileys & Emotion' => 'Smileys & People',
  'People & Body' => 'Smileys & People',
  'Activities' => 'Activity',
);

sub bare { my $s = shift; $s =~ s/[\x{FE0F}\x{1F3FB}-\x{1F3FF}]//g; return $s }
sub unqualified { my $s = shift; $s =~ s/\x{FE0F}//g; return $s }

my (%name, %words);
for my $path (@annotations) {
  open my $f, '<:raw', $path or die "$path: $!";
  local $/;
  my $json = decode_json(<$f>);
  my ($top) = values %$json;
  for my $emoji (keys %{$top->{annotations}}) {
    my $entry = $top->{annotations}{$emoji};
    $name{unqualified($emoji)} = $entry->{tts}[0] if $entry->{tts};
    $words{unqualified($emoji)} = $entry->{default} if $entry->{default};
  }
}

my ($group, $subgroup, @order, %entry, %named);
open my $f, '<:utf8', $test or die "$test: $!";
while (<$f>) {
  if (/^# group: (.*)/) { $group = $category{$1} // $1; next }
  if (/^# subgroup: (.*)/) { $subgroup = $1; next }
  next unless /^([0-9A-F ]+?)\s*;\s*fully-qualified\s*# \S+ E([0-9.]+) (.*)/;
  my ($codes, $version, $testName) = ($1, $2, $3);
  my $emoji = join '', map { chr hex } split ' ', $codes;
  my $key = bare($emoji);
  if ($emoji =~ /[\x{1F3FB}-\x{1F3FF}]/) {
    # Two people whose tones differ are spelled with a joiner the untoned pair does not have, so
    # stripping the tones names nothing; the Unicode name before its colon names the pair.
    (my $plain = $testName) =~ s/:.*//;
    my $base = $entry{$key} ? $key : $named{$plain};
    die "toned emoji with no base: $testName" unless $base;
    push @{$entry{$base}{variants}}, $emoji;
    next;
  }
  $named{$testName} = $key;
  $entry{$key} = {
    emoji => $emoji, version => $version, group => $group, subgroup => $subgroup,
    name => $name{unqualified($emoji)} // $testName, words => $words{unqualified($emoji)} // [],
    variants => [],
  };
  push @order, $key;
}

print "# Unicode emoji 17.0 and CLDR 48 English annotations. Copyright 1991-2026 Unicode, Inc.\n";
print "# Unicode License V3; tools/emoji-data.pl wrote this. Shared/Resources/README.md.\n";
my ($lastGroup, $lastSubgroup) = ('', '');
for my $key (@order) {
  my $e = $entry{$key};
  next if $e->{group} eq 'Component';
  if ($e->{group} ne $lastGroup) { print "\@$e->{group}\n"; $lastGroup = $e->{group} }
  if ($e->{subgroup} ne $lastSubgroup) {
    (my $words = $e->{subgroup}) =~ s/[-&]+/ /g;
    $words =~ s/\s+/ /g;
    print "+$words\n";
    $lastSubgroup = $e->{subgroup};
  }
  my %seen = map { lc $_ => 1 } $e->{name};
  my @words = grep { !$seen{lc $_}++ } @{$e->{words}};
  print join("\t", $e->{emoji}, $e->{name}, join('|', @words), join(' ', @{$e->{variants}}),
    $e->{version}), "\n";
}

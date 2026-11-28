#!/usr/bin/env python3
# Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com>
# Licensed under the MIT License. See LICENSE at the repository root.
# This file is permitted to be edited by AI models and agents.
#
# Derives Shared/Resources/12dicts-frequency-bands.txt, one `word band` per line, from 12dicts.
#
#   python3 -I tools/wordbands.py <12dicts folder> <bundled word list> <output>
#
# `2+2+3frq` groups headwords into 21 numbered bands, most used first, and drops regular
# inflections. `2+2+3lem` says which headword an inflection belongs to, so a regular inflection
# takes its headword's band plus one. The plus one is this project's, not 12dicts'.
#
# References:
#   Shared/Resources/README.md for where 12dicts came from and its terms.

import re
import sys
from pathlib import Path

folder, word_list, output = sys.argv[1:4]
known = set(Path(word_list).read_text().split())
WORD = re.compile("[a-z]+")


def words(text):
  """The plain words on one line, without cross-references, markers, or parentheses."""
  for item in text.split(","):
    word = re.sub(r"\(.*?\)", "", item.split("->")[0]).strip(" *+!").lower()
    if WORD.fullmatch(word):
      yield word


def read(name):
  return (Path(folder) / "Lemmatized" / name).read_text(encoding="latin-1").splitlines()


bands = {}
band = 0
for line in read("2+2+3frq.txt"):
  header = re.match(r"-+ (\d+) -+", line)
  if header:
    band = int(header[1])
    continue
  for word in words(line):
    bands[word] = min(bands.get(word, band), band)

inherited = {}
head = None
for line in read("2+2+3lem.txt"):
  if not line.startswith(" "):
    head = next(words(line), None)
    continue
  if head not in bands:
    continue
  for word in words(line):
    if re.search("(s|ed|ing)$", word) and not re.search("(ss|ness)$", word):
      inherited[word] = min(inherited.get(word, 99), bands[head] + 1)

for word, band in inherited.items():
  bands[word] = min(bands.get(word, band), band)

kept = sorted(word for word in bands if word in known)
Path(output).write_text("".join(f"{word} {bands[word]}\n" for word in kept))
print(f"{len(kept)} of {len(known)} words have a band")

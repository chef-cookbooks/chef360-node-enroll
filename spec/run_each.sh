#!/bin/sh
# Runs every spec file in its own rspec process (see the note in spec_helper.rb).
cd "$(dirname "$0")/.." || exit 1
rc=0
for f in $(find spec/unit -name '*_spec.rb' | sort); do
  echo "== $f"
  chef exec rspec "$f" || rc=1
done
exit $rc

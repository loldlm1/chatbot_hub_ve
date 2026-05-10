#!/usr/bin/env bash
set -euo pipefail

ROOT="${1:-.}"
SKILL="$ROOT/SKILL.md"

if [ ! -f "$SKILL" ]; then
  echo "Missing SKILL.md" >&2
  exit 1
fi

if ! grep -q '^---$' "$SKILL"; then
  echo "SKILL.md is missing YAML front matter delimiters" >&2
  exit 1
fi

if ! grep -q '^name: premium-product-ui-builder$' "$SKILL"; then
  echo "SKILL.md is missing expected name" >&2
  exit 1
fi

if ! grep -q '^description:' "$SKILL"; then
  echo "SKILL.md is missing description" >&2
  exit 1
fi

echo "premium-product-ui-builder skill looks valid."

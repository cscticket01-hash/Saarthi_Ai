#!/usr/bin/env bash
# Retry only GitHub Releases' intermittent expired signed-URL response.
# A new Flutter/Dart process requests a fresh redirect on every attempt.
set -uo pipefail

if [[ "$#" -eq 0 ]]; then
  echo "::error::No command supplied to the GitHub release asset retry wrapper."
  exit 2
fi

max_attempts=4
log_file="$(mktemp)"
trap 'rm -f "$log_file"' EXIT

for ((attempt = 1; attempt <= max_attempts; attempt++)); do
  : > "$log_file"
  "$@" 2>&1 | tee "$log_file"
  command_status=${PIPESTATUS[0]}

  if [[ "$command_status" -eq 0 ]]; then
    exit 0
  fi

  # Do not retry real compilation, test, analyzer, or application failures.
  if ! grep -Fq '618 jwt:expired' "$log_file"; then
    exit "$command_status"
  fi

  if [[ "$attempt" -eq "$max_attempts" ]]; then
    echo "::error::GitHub Release asset download still returned HTTP 618 after $max_attempts attempts."
    exit "$command_status"
  fi

  delay=$((attempt * 5))
  echo "::warning::GitHub Release returned 618 jwt:expired; requesting a fresh asset URL in ${delay}s (attempt $((attempt + 1))/$max_attempts)."
  sleep "$delay"
done

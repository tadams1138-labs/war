#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -lt 2 ]; then
  printf 'Usage: with-app-secrets.sh <terraform-root> <command> [args...]\n' >&2
  exit 2
fi

root=$1
shift

export_output() {
  local output=$1 variable=$2 value
  value=$(terraform -chdir="$root" output -raw "$output" 2>/dev/null) || value=
  if [ -z "$value" ]; then
    printf 'with-app-secrets: output %s is missing or empty in %s; apply the infra pipeline for this environment first\n' "$output" "$root" >&2
    exit 1
  fi
  printf '::add-mask::%s\n' "$value"
  printf -v "$variable" '%s' "$value"
  export "${variable?}"
}

export_output jwt_secret JWT_SECRET
export_output internal_task_token INTERNAL_TASK_TOKEN
exec "$@"

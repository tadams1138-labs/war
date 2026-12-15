#!/usr/bin/env bash
set -euo pipefail

wrapper=war-infra/scripts/with-app-secrets.sh
fixtures=$(mktemp -d)
trap 'rm -rf "$fixtures"' EXIT
failures=0

check() {
  local name=$1
  shift
  if (set -e; "$@"); then
    printf 'ok %s\n' "$name"
  else
    printf 'FAIL %s\n' "$name"
    failures=$((failures + 1))
  fi
}

# A stand-in for terraform that answers `output -raw <name>` from files named
# after each output in $FAKE_OUTPUTS, and logs its arguments to $FAKE_LOG.
fake_terraform() {
  local dir=$1
  mkdir -p "$dir/bin" "$dir/outputs"
  cat > "$dir/bin/terraform" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_LOG"
name=${!#}
if [ -f "$FAKE_OUTPUTS/$name" ]; then
  cat "$FAKE_OUTPUTS/$name"
else
  printf 'Error: Output "%s" not found\n' "$name" >&2
  exit 1
fi
EOF
  chmod +x "$dir/bin/terraform"
}

run_wrapper() {
  local dir=$1
  shift
  PATH="$dir/bin:$PATH" FAKE_OUTPUTS="$dir/outputs" FAKE_LOG="$dir/log" \
    bash "$wrapper" "$@" > "$dir/stdout" 2> "$dir/stderr"
}

passes_outputs_to_command() {
  # // Arrange
  local dir
  dir=$(mktemp -d "$fixtures/case.XXXXXX")
  fake_terraform "$dir"
  printf 'jwt-value' > "$dir/outputs/jwt_secret"
  printf 'token-value' > "$dir/outputs/internal_task_token"
  # // Act
  run_wrapper "$dir" some/root env || return 1
  # // Assert
  grep -Fxq 'JWT_SECRET=jwt-value' "$dir/stdout" &&
    grep -Fxq 'INTERNAL_TASK_TOKEN=token-value' "$dir/stdout" &&
    grep -Fxq -- '-chdir=some/root output -raw jwt_secret' "$dir/log" &&
    grep -Fxq -- '-chdir=some/root output -raw internal_task_token' "$dir/log"
}

masks_values_before_command_runs() {
  # // Arrange
  local dir
  dir=$(mktemp -d "$fixtures/case.XXXXXX")
  fake_terraform "$dir"
  printf 'jwt-value' > "$dir/outputs/jwt_secret"
  printf 'token-value' > "$dir/outputs/internal_task_token"
  # // Act
  run_wrapper "$dir" some/root echo command-ran || return 1
  # // Assert
  [ "$(cat "$dir/stdout")" = $'::add-mask::jwt-value\n::add-mask::token-value\ncommand-ran' ]
}

fails_naming_missing_output() {
  # // Arrange
  local dir status=0
  dir=$(mktemp -d "$fixtures/case.XXXXXX")
  fake_terraform "$dir"
  printf 'jwt-value' > "$dir/outputs/jwt_secret"
  # // Act
  run_wrapper "$dir" some/root echo command-ran || status=$?
  # // Assert
  cat "$dir/stderr"
  [ "$status" -eq 1 ] &&
    grep -Fq 'with-app-secrets: output internal_task_token is missing or empty in some/root; apply the infra pipeline for this environment first' "$dir/stderr" &&
    ! grep -Fq command-ran "$dir/stdout"
}

fails_naming_empty_output() {
  # // Arrange
  local dir status=0
  dir=$(mktemp -d "$fixtures/case.XXXXXX")
  fake_terraform "$dir"
  : > "$dir/outputs/jwt_secret"
  printf 'token-value' > "$dir/outputs/internal_task_token"
  # // Act
  run_wrapper "$dir" some/root echo command-ran || status=$?
  # // Assert
  cat "$dir/stderr"
  [ "$status" -eq 1 ] &&
    grep -Fq 'with-app-secrets: output jwt_secret is missing or empty in some/root' "$dir/stderr" &&
    ! grep -Fq command-ran "$dir/stdout"
}

check passes_outputs_to_command passes_outputs_to_command
check masks_values_before_command_runs masks_values_before_command_runs
check fails_naming_missing_output fails_naming_missing_output
check fails_naming_empty_output fails_naming_empty_output
[ "$failures" -eq 0 ]

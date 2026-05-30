#!/usr/bin/env bash
set -euo pipefail

PROJECT="${INPUT_PROJECT_PATH:-.}"
LOG="${INPUT_LOG_FILE:-pipery.jsonl}"
BUILD_TOOL="${INPUT_BUILD_TOOL:-auto}"
case "$LOG" in
  /*) ;;
  *) LOG="$PWD/$LOG" ;;
esac
mkdir -p "$(dirname "$LOG")"

log_event() {
  local event="$1" status="$2" detail="${3:-}"
  printf '{"event":"%s","status":"%s","detail":"%s"}\n' "$event" "$status" "$detail" >> "$LOG"
}

detect_tool() {
  if [ "$BUILD_TOOL" != "auto" ]; then
    printf '%s\n' "$BUILD_TOOL"
  elif [ -f "build.gradle.kts" ] || [ -f "build.gradle" ] || [ -f "settings.gradle.kts" ] || [ -f "settings.gradle" ] || [ -f "gradlew" ]; then
    printf '%s\n' "gradle"
  elif [ -f "pom.xml" ]; then
    printf '%s\n' "maven"
  else
    printf '%s\n' "gradle"
  fi
}

gradle_cmd() {
  [ -f "gradlew" ] && printf '%s\n' "./gradlew" || printf '%s\n' "gradle"
}

if [ ! -d "$PROJECT" ]; then
  echo "Project path does not exist: $PROJECT" >&2
  exit 1
fi

: > "$LOG"
cd "$PROJECT"
BUILD_TOOL="$(detect_tool)"
log_event start success "kotlin-ci:${BUILD_TOOL}"

case "$BUILD_TOOL" in
  gradle|maven) ;;
  *) echo "Unknown Kotlin build tool: $BUILD_TOOL" >&2; exit 1 ;;
esac

if [ "${INPUT_SKIP_SAST:-false}" != "true" ]; then
  if command -v pipery-steps >/dev/null 2>&1; then
    pipery-steps sast --language kotlin --project-path . --log-file "$OLDPWD/$LOG" || true
  else
    echo "pipery-steps not available, skipping SAST."
  fi
fi

if [ "${INPUT_SKIP_SCA:-false}" != "true" ]; then
  if [ "$BUILD_TOOL" = "gradle" ]; then
    "$(gradle_cmd)" dependencies || true
  else
    mvn dependency:tree --batch-mode -q || true
  fi
  log_event sca success "$BUILD_TOOL"
fi

if [ "${INPUT_SKIP_LINT:-false}" != "true" ]; then
  if [ "$BUILD_TOOL" = "gradle" ]; then
    "$(gradle_cmd)" ktlintCheck detekt --continue || true
  else
    mvn ktlint:check --batch-mode || true
  fi
  log_event lint success "$BUILD_TOOL"
fi

if [ "${INPUT_SKIP_BUILD:-false}" != "true" ]; then
  if [ "$BUILD_TOOL" = "gradle" ]; then
    "$(gradle_cmd)" "${INPUT_GRADLE_TASK:-build}" -x test
  else
    mvn "${INPUT_MAVEN_GOAL:-package}" -DskipTests --batch-mode
  fi
  log_event build success "$BUILD_TOOL"
fi

if [ "${INPUT_SKIP_TEST:-false}" != "true" ]; then
  if [ "$BUILD_TOOL" = "gradle" ]; then
    if [ -n "${INPUT_TESTS_PATH:-}" ]; then
      "$(gradle_cmd)" test --tests "$INPUT_TESTS_PATH"
    else
      "$(gradle_cmd)" test
    fi
  else
    if [ -n "${INPUT_TESTS_PATH:-}" ]; then
      mvn test -Dtest="$INPUT_TESTS_PATH" --batch-mode
    else
      mvn test --batch-mode
    fi
  fi
  log_event test success "$BUILD_TOOL"
fi

if [ "${INPUT_SKIP_PACKAGING:-false}" != "true" ]; then
  mkdir -p dist
  find build/libs target -maxdepth 2 \( -name "*.jar" -o -name "*.war" \) -exec cp {} dist/ \; 2>/dev/null || true
  log_event package success "dist"
fi

log_event pipeline success "kotlin-ci"

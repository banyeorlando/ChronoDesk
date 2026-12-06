#!/bin/zsh
set -euo pipefail
SCRIPT_DIR=${0:A:h}
PROJECT_ROOT=${SCRIPT_DIR:h}
cd "$PROJECT_ROOT"
swift build --product ChronoDeskApp
BIN_DIR=$(swift build --show-bin-path)
OUTPUT=${1:-$(mktemp -d /tmp/chronodesk-goal-ui.XXXXXX)}
mkdir -p "$OUTPUT"
swiftc -parse-as-library -module-name ChronoDeskGoalReminderSmoke \
  -I "$BIN_DIR/Modules" \
  "$SCRIPT_DIR/smoke-goal-reminder.swift" \
  Sources/ChronoDeskApp/AppSurfaceView.swift \
  Sources/ChronoDeskApp/GoalAchievementReminderController.swift \
  "$BIN_DIR"/ChronoDeskCore.build/*.swift.o \
  -framework AppKit -lsqlite3 \
  -o "$OUTPUT/ChronoDeskGoalReminderSmoke"
CHRONODESK_ALLOW_MULTIPLE_INSTANCES=1 "$OUTPUT/ChronoDeskGoalReminderSmoke"

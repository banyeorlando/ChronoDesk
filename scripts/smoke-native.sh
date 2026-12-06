#!/bin/zsh
set -euo pipefail
SCRIPT_DIR=${0:A:h}
PROJECT_ROOT=${SCRIPT_DIR:h}
cd "$PROJECT_ROOT"
swift build --product ChronoDeskApp
BIN_DIR=$(swift build --show-bin-path)
OUTPUT=${1:-$(mktemp -d /tmp/chronodesk-ui.XXXXXX)}
mkdir -p "$OUTPUT"
swiftc -parse-as-library -module-name ChronoDeskNativeSmoke \
  -I "$BIN_DIR/Modules" \
  "$SCRIPT_DIR/smoke-native.swift" \
  Sources/ChronoDeskApp/AppSurfaceView.swift \
  Sources/ChronoDeskApp/HistoryWindowController.swift \
  Sources/ChronoDeskApp/DayEditorController.swift \
  Sources/ChronoDeskApp/GoalEditorController.swift \
  Sources/ChronoDeskApp/DateRangeEditorController.swift \
  Sources/ChronoDeskApp/CheckInReminderController.swift \
  Sources/ChronoDeskApp/MonthCalendarView.swift \
  Sources/ChronoDeskApp/WorkDayChartView.swift \
  Sources/ChronoDeskApp/WorkBarChartView.swift \
  Sources/ChronoDeskApp/MonthlyTrendsWindowController.swift \
  Sources/ChronoDeskApp/StatusItemController.swift \
  Sources/ChronoDeskApp/SettingsWindowController.swift \
  Sources/ChronoDeskApp/ReleaseNotesWindowController.swift \
  Sources/ChronoDeskApp/GoalForecastPresentation.swift \
  Sources/ChronoDeskApp/GoalAchievementReminderController.swift \
  Sources/ChronoDeskApp/WorkTimeLineView.swift \
  "$BIN_DIR"/ChronoDeskCore.build/*.swift.o \
  -framework AppKit -framework ServiceManagement -lsqlite3 \
  -o "$OUTPUT/ChronoDeskNativeSmoke"
CHRONODESK_ALLOW_MULTIPLE_INSTANCES=1 "$OUTPUT/ChronoDeskNativeSmoke" "$OUTPUT"

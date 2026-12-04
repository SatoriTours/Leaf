## UI-visible result of pumping deferred tasks. No worker resources.
type
  TaskPumpReport* = object
    deliveredCount, droppedCount, callbackCount, failedCount: int
    hasPending: bool

proc newTaskPumpReportInternal*(delivered, dropped, callbacks, failed: int,
    pending: bool): TaskPumpReport =
  TaskPumpReport(deliveredCount: delivered, droppedCount: dropped,
    callbackCount: callbacks, failedCount: failed, hasPending: pending)
proc delivered*(report: TaskPumpReport): int = report.deliveredCount
proc dropped*(report: TaskPumpReport): int = report.droppedCount
proc callbacks*(report: TaskPumpReport): int = report.callbackCount
proc failed*(report: TaskPumpReport): int = report.failedCount
proc pending*(report: TaskPumpReport): bool = report.hasPending

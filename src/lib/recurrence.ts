export type RecurrenceFrequency = "WEEKLY" | "MONTHLY" | "YEARLY";

function dateAtUtcDay(year: number, month: number, day: number) {
  const lastDay = new Date(Date.UTC(year, month + 1, 0)).getUTCDate();
  return new Date(Date.UTC(year, month, Math.min(day, lastDay)));
}

export function nextRecurringDate(
  currentDueDate: Date,
  frequency: RecurrenceFrequency,
  anchorDate = currentDueDate,
) {
  if (frequency === "WEEKLY") {
    return new Date(Date.UTC(
      currentDueDate.getUTCFullYear(),
      currentDueDate.getUTCMonth(),
      currentDueDate.getUTCDate() + 7,
    ));
  }
  if (frequency === "MONTHLY") {
    return dateAtUtcDay(
      currentDueDate.getUTCFullYear(),
      currentDueDate.getUTCMonth() + 1,
      anchorDate.getUTCDate(),
    );
  }
  return dateAtUtcDay(
    currentDueDate.getUTCFullYear() + 1,
    anchorDate.getUTCMonth(),
    anchorDate.getUTCDate(),
  );
}

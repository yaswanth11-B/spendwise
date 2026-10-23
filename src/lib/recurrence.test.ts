import { describe, expect, it } from "vitest";
import { nextRecurringDate } from "@/lib/recurrence";
import { recurringExpenseCreateSchema } from "@/lib/validation";

describe("recurring expense schedule dates", () => {
  it("keeps a 31st-of-the-month schedule anchored at month end", () => {
    const start = new Date("2026-01-31T00:00:00.000Z");
    const february = nextRecurringDate(start, "MONTHLY", start);
    const march = nextRecurringDate(february, "MONTHLY", start);

    expect(february.toISOString().slice(0, 10)).toBe("2026-02-28");
    expect(march.toISOString().slice(0, 10)).toBe("2026-03-31");
  });

  it("clamps a yearly leap-day schedule in a non-leap year", () => {
    const leapDay = new Date("2024-02-29T00:00:00.000Z");
    expect(nextRecurringDate(leapDay, "YEARLY", leapDay).toISOString().slice(0, 10))
      .toBe("2025-02-28");
  });

  it("advances weekly rules by seven UTC days", () => {
    expect(nextRecurringDate(new Date("2026-10-25T00:00:00.000Z"), "WEEKLY").toISOString().slice(0, 10))
      .toBe("2026-11-01");
  });

  it("rejects invalid dates and end dates before the next due date", () => {
    const parsed = recurringExpenseCreateSchema.safeParse({
      description: "Rent",
      amount: 1000,
      categoryId: `c${"a".repeat(24)}`,
      frequency: "MONTHLY",
      startDate: "2026-02-30",
      nextDueDate: "2026-02-28",
      endDate: "2026-02-20",
    });
    expect(parsed.success).toBe(false);
  });
});

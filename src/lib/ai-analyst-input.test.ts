import { describe, expect, it } from "vitest";
import { validateAnalystQuestion } from "@/lib/ai-analyst-input";

describe("AI analyst disconnected input", () => {
  it("trims and accepts a non-empty question without sending it", () => {
    expect(validateAnalystQuestion("  What changed this month?  ")).toEqual({
      question: "What changed this month?",
      error: "",
    });
  });

  it("rejects blank questions and values longer than 500 characters", () => {
    expect(validateAnalystQuestion("   ").error).toBe("Enter a question to continue.");
    expect(validateAnalystQuestion("x".repeat(501)).error).toBe("Keep your question under 500 characters.");
  });

  it("accepts the 500-character limit", () => {
    expect(validateAnalystQuestion("x".repeat(500))).toMatchObject({ error: "" });
  });
});

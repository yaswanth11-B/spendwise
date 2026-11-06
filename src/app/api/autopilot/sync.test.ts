import { createHmac } from "node:crypto";
import { Prisma } from "@prisma/client";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { possibleFingerprintMatch } from "@/lib/autopilot-duplicates";

describe("AutoPilot cross-source duplicate matching", () => {
  const timestamp = "2026-10-12T10:00:00.000Z";
  const candidate = {
    merchant: "Cafe House",
    amount: 125,
    type: "EXPENSE" as const,
    classification: "PAYMENT" as const,
    sourceKind: "NOTIFICATION",
    sourceTransactionAt: timestamp,
    detectedAt: timestamp,
  };
  let findMany: ReturnType<typeof vi.fn>;
  let transactionClient: Prisma.TransactionClient;

  beforeEach(() => {
    vi.stubEnv("AUTH_SECRET", "test-reference-hash-secret");
    findMany = vi.fn().mockResolvedValue([]);
    transactionClient = {
      transaction: { findMany },
    } as unknown as Prisma.TransactionClient;
  });

  it("finds app/SMS duplicates by same reference, amount, direction, and nearby date", async () => {
    findMany.mockResolvedValueOnce([{ id: "existing" }]);
    const result = await possibleFingerprintMatch(
      transactionClient,
      "user-a",
      { ...candidate, referenceId: "UPI12345678" },
    );

    expect(result).toEqual({ transactionIds: ["existing"], truncated: false });
    const query = findMany.mock.calls[0][0];
    expect(query.where).toMatchObject({
      userId: "user-a",
      sourceReferenceHash: createHmac("sha256", "test-reference-hash-secret")
        .update("UPI12345678")
        .digest("hex"),
      amount: new Prisma.Decimal("125"),
      type: "EXPENSE",
      classification: "PAYMENT",
    });
    expect(query.where.sourceReferenceHash).not.toContain("UPI12345678");
  });

  it("does not flag same-amount transactions with different merchants or distant timestamps", async () => {
    findMany.mockResolvedValueOnce([
      {
        id: "different-merchant",
        merchant: "Different Shop",
        sourceTransactionAt: new Date(timestamp),
        date: new Date(timestamp),
      },
      {
        id: "distant",
        merchant: "Cafe House",
        sourceTransactionAt: new Date("2026-10-12T10:10:00.000Z"),
        date: new Date("2026-10-12T10:10:00.000Z"),
      },
    ]);

    const result = await possibleFingerprintMatch(
      transactionClient,
      "user-a",
      candidate,
    );

    expect(result).toEqual({ transactionIds: [], truncated: false });
    expect(findMany.mock.calls[0][0].where).toMatchObject({
      amount: new Prisma.Decimal("125"),
      type: "EXPENSE",
      classification: "PAYMENT",
    });
  });

  it("returns possible matches for review without merging records", async () => {
    findMany.mockResolvedValueOnce([
      {
        id: "same-time-payment",
        merchant: "Cafe House",
        sourceTransactionAt: new Date(timestamp),
        date: new Date(timestamp),
      },
    ]);

    const result = await possibleFingerprintMatch(
      transactionClient,
      "user-a",
      candidate,
    );

    expect(result).toEqual({
      transactionIds: ["same-time-payment"],
      truncated: false,
    });
  });
});

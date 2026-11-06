import { describe, expect, it } from "vitest";
import {
  financialAccountCreateSchema,
  financialAccountUpdateSchema,
  transactionCreateSchema,
  transactionUpdateSchema,
} from "./validation";

const base = { merchant: "Cafe", amount: 125, date: "2026-11-01T12:00:00.000Z" };
const cuid = "clxxxxxxxxxxxxxxxxxxxxxxxxx";

describe("cloud ledger payload compatibility", () => {
  it("keeps legacy account and transaction payloads valid", () => {
    expect(financialAccountCreateSchema.safeParse({
      name: "Checking",
      accountType: "CHECKING",
    }).success).toBe(true);
    expect(transactionCreateSchema.safeParse(base).success).toBe(true);
  });

  it("validates explicit opening balance pairs and allows clearing them", () => {
    expect(financialAccountCreateSchema.safeParse({
      name: "Checking",
      accountType: "CHECKING",
      openingBalance: 1250.5,
      openingBalanceDate: "2026-11-01T00:00:00.000Z",
    }).success).toBe(true);
    expect(financialAccountCreateSchema.safeParse({
      name: "Checking",
      accountType: "CHECKING",
      openingBalance: 1250,
    }).success).toBe(false);
    expect(financialAccountUpdateSchema.safeParse({
      openingBalance: null,
      openingBalanceDate: null,
    }).success).toBe(true);
  });

  it("accepts account attribution, classifications and adjustment links", () => {
    expect(transactionCreateSchema.safeParse({
      ...base,
      accountId: cuid,
      currency: "INR",
      transactionKind: "MERCHANT_POS",
    }).success).toBe(true);
    expect(transactionCreateSchema.safeParse({
      ...base,
      type: "EXPENSE",
      classification: "REFUND",
      reversalOfId: cuid,
      accountId: cuid,
    }).success).toBe(true);
    expect(transactionCreateSchema.safeParse({
      ...base,
      classification: "REVERSAL",
      reversalOfId: cuid,
    }).success).toBe(true);
    expect(transactionCreateSchema.safeParse({
      ...base,
      classification: "TRANSFER",
      sourceAccountId: cuid,
      destinationAccountId: "clyyyyyyyyyyyyyyyyyyyyyyyyy",
      transferPurpose: "SAVINGS",
    }).success).toBe(true);
  });

  it("rejects invalid amounts, dates, currencies, hashes, and transfer account misuse", () => {
    expect(transactionCreateSchema.safeParse({ ...base, amount: 1.001 }).success).toBe(false);
    expect(transactionCreateSchema.safeParse({ ...base, date: "2026-02-30T12:00:00Z" }).success).toBe(false);
    expect(transactionCreateSchema.safeParse({ ...base, currency: "USD" }).success).toBe(false);
    expect(transactionCreateSchema.safeParse({ ...base, sourceReferenceHash: "bad" }).success).toBe(false);
    expect(transactionCreateSchema.safeParse({
      ...base,
      classification: "TRANSFER",
      accountId: cuid,
      sourceAccountId: cuid,
      destinationAccountId: "clyyyyyyyyyyyyyyyyyyyyyyyyy",
      transferPurpose: "SAVINGS",
    }).success).toBe(false);
    expect(transactionUpdateSchema.safeParse({ accountId: null }).success).toBe(true);
    expect(transactionUpdateSchema.parse({ merchant: "Edited" })).toEqual({ merchant: "Edited" });
  });
});

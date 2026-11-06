import { Prisma } from "@prisma/client";
import { describe, expect, it, vi } from "vitest";
import {
  TransactionLinkError,
  validateTransactionLinks,
} from "./transaction-links";

function client({
  accounts = [],
  original = null,
  adjusted = 0,
  adjustments = [],
  attributedAccount = null,
}: {
  accounts?: { id: string }[];
  attributedAccount?: { id: string } | null;
  original?: { id: string; type: "INCOME" | "EXPENSE"; amount: number; categoryId: string | null; accountId?: string | null } | null;
  adjusted?: number;
  adjustments?: {
    amount: number;
    classification: "REFUND" | "REVERSAL";
    type: "INCOME" | "EXPENSE";
    categoryId: string | null;
      accountId?: string | null;
  }[];
} = {}) {
  return {
    financialAccount: {
      findMany: vi.fn().mockResolvedValue(accounts),
      findFirst: vi.fn().mockResolvedValue(attributedAccount),
    },
    transaction: {
      findFirst: vi.fn().mockResolvedValue(original),
      findMany: vi.fn().mockResolvedValue(adjustments),
      aggregate: vi.fn().mockResolvedValue({
        _sum: { amount: new Prisma.Decimal(adjusted) },
      }),
    },
    $queryRaw: vi.fn().mockResolvedValue([]),
  } as unknown as Prisma.TransactionClient;
}

describe("transaction account and adjustment ownership", () => {
  it("accepts a transfer only when both distinct accounts belong to the owner", async () => {
    const transactionClient = client({
      accounts: [{ id: "source" }, { id: "destination" }],
    });

    await expect(validateTransactionLinks(transactionClient, "user-a", {
      amount: 25,
      type: "EXPENSE",
      classification: "TRANSFER",
      sourceAccountId: "source",
      destinationAccountId: "destination",
      transferPurpose: "SAVINGS",
    })).resolves.toEqual({});
  });

  it("rejects account IDs that are not both owned by the authenticated user", async () => {
    const transactionClient = client({ accounts: [{ id: "source" }] });

    await expect(validateTransactionLinks(transactionClient, "user-a", {
      amount: 25,
      type: "EXPENSE",
      classification: "TRANSFER",
      sourceAccountId: "source",
      destinationAccountId: "other-users-account",
      transferPurpose: "SAVINGS",
    })).rejects.toBeInstanceOf(TransactionLinkError);
  });

  it("caps confirmed refunds at the original expense and inherits its category", async () => {
    const transactionClient = client({
      original: {
        id: "original",
        type: "EXPENSE",
        amount: 100,
        categoryId: "owner-food",
        accountId: "owned-account",
      },
      adjustments: [{
        amount: 60,
        classification: "REFUND",
        type: "INCOME",
        categoryId: "owner-food",
        accountId: "owned-account",
      }],
    });

    await expect(validateTransactionLinks(transactionClient, "user-a", {
      amount: 40,
      type: "INCOME",
      classification: "REFUND",
      reversalOfId: "original",
    })).resolves.toEqual({ categoryId: "owner-food", accountId: "owned-account" });
    await expect(validateTransactionLinks(transactionClient, "user-a", {
      amount: 41,
      type: "INCOME",
      classification: "REFUND",
      reversalOfId: "original",
    })).rejects.toMatchObject({ kind: "amount" });
  });

  it("validates ordinary account attribution against the authenticated owner", async () => {
    const transactionClient = client({ attributedAccount: { id: "owned-account" } });
    await expect(validateTransactionLinks(transactionClient, "user-a", {
      amount: 25,
      type: "EXPENSE",
      classification: "PAYMENT",
      accountId: "owned-account",
    })).resolves.toEqual({});

    const foreignClient = client();
    await expect(validateTransactionLinks(foreignClient, "user-a", {
      amount: 25,
      type: "EXPENSE",
      classification: "PAYMENT",
      accountId: "other-users-account",
    })).rejects.toMatchObject({ kind: "account" });
  });

  it("rejects a refund attributed to an account other than its original", async () => {
    const transactionClient = client({
      original: {
        id: "original",
        type: "EXPENSE",
        amount: 100,
        categoryId: "owner-food",
        accountId: "owned-account",
      },
    });
    await expect(validateTransactionLinks(transactionClient, "user-a", {
      amount: 10,
      type: "INCOME",
      classification: "REFUND",
      reversalOfId: "original",
      accountId: "different-account",
    })).rejects.toMatchObject({ kind: "account" });
  });

  it("inherits account for valid reversals and refuses originals outside the owner", async () => {
    const transactionClient = client({
      original: {
        id: "original",
        type: "EXPENSE",
        amount: 100,
        categoryId: "owner-food",
        accountId: "owned-account",
      },
    });
    await expect(validateTransactionLinks(transactionClient, "user-a", {
      amount: 100,
      type: "EXPENSE",
      classification: "REVERSAL",
      reversalOfId: "original",
    })).resolves.toEqual({ categoryId: "owner-food", accountId: "owned-account" });

    const foreignOriginal = client();
    await expect(validateTransactionLinks(foreignOriginal, "user-a", {
      amount: 10,
      type: "INCOME",
      classification: "REFUND",
      reversalOfId: "other-users-transaction",
    })).rejects.toMatchObject({ kind: "original" });
  });

  it("prevents editing an original payment below its confirmed adjustments", async () => {
    const transactionClient = client({
      adjustments: [{
        amount: 80,
        classification: "REFUND",
        type: "INCOME",
        categoryId: "owner-food",
      }],
    });

    await expect(validateTransactionLinks(transactionClient, "user-a", {
      id: "original",
      amount: 79,
      type: "EXPENSE",
      classification: "PAYMENT",
      categoryId: "owner-food",
    })).rejects.toMatchObject({ kind: "amount" });
  });

  it("allows a reversal only for the remaining amount and rejects later refunds", async () => {
    const original = {
      id: "original", type: "EXPENSE" as const, amount: 100,
      categoryId: "food", accountId: "account",
    };
    const partialRefund = {
      amount: 40, classification: "REFUND" as const, type: "INCOME" as const,
      categoryId: "food", accountId: "account",
    };
    await expect(validateTransactionLinks(client({
      original, adjustments: [partialRefund],
    }), "user-a", {
      amount: 60, type: "EXPENSE", classification: "REVERSAL",
      reversalOfId: "original",
    })).resolves.toMatchObject({ accountId: "account" });
    await expect(validateTransactionLinks(client({
      original, adjustments: [partialRefund],
    }), "user-a", {
      amount: 59, type: "EXPENSE", classification: "REVERSAL",
      reversalOfId: "original",
    })).rejects.toMatchObject({ kind: "amount" });
    await expect(validateTransactionLinks(client({
      original,
      adjustments: [partialRefund, {
        amount: 60, classification: "REVERSAL", type: "EXPENSE",
        categoryId: "food", accountId: "account",
      }],
    }), "user-a", {
      amount: 1, type: "INCOME", classification: "REFUND",
      reversalOfId: "original",
    })).rejects.toMatchObject({ kind: "amount" });
  });
});

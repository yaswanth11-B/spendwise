import { Prisma } from "@prisma/client";
import { beforeEach, describe, expect, it, vi } from "vitest";

const { authenticate, prisma, transactionClient } = vi.hoisted(() => {
  const transaction = {
    findFirst: vi.fn(),
    findMany: vi.fn(),
    create: vi.fn(),
    updateMany: vi.fn(),
  };
  const transactionClient = {
    $queryRaw: vi.fn(),
    transaction,
  };
  return {
    authenticate: vi.fn(),
    transactionClient,
    prisma: {
      $transaction: vi.fn(),
      transaction,
      category: { findFirst: vi.fn() },
    },
  };
});

vi.mock("@/lib/mobile-auth", () => ({
  authenticatedMobileUserId: authenticate,
}));
vi.mock("@/lib/api-auth", () => ({
  privateJson: (body: unknown, init?: ResponseInit) => Response.json(body, init),
}));
vi.mock("@/lib/prisma", () => ({ prisma }));

import { POST as syncAutopilot } from "@/app/api/autopilot/sync/route";
import { POST as smartConfirm } from "@/app/api/transactions/[id]/smart-confirm/route";

const transactionId = `c${"a".repeat(24)}`;
const categoryId = `c${"b".repeat(24)}`;
const detectedAt = "2026-10-27T12:00:30.000+05:30";

function candidate(overrides: Record<string, unknown> = {}) {
  return {
    candidateId: "candidate-001",
    sourceKind: "NOTIFICATION",
    sourceEventId: "event-abc",
    merchant: "Cafe",
    amount: 125.5,
    currency: "INR",
    type: "EXPENSE",
    sourceTransactionAt: "2026-10-27T06:25:00.000Z",
    detectedAt,
    locationConsent: false,
    ...overrides,
  };
}

function request(path: string, body: unknown) {
  return new Request(`http://localhost${path}`, {
    method: "POST",
    headers: {
      authorization: `Bearer ${"A".repeat(43)}`,
      "content-type": "application/json",
    },
    body: JSON.stringify(body),
  });
}

describe("AutoPilot sync and SmartConfirm API", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    authenticate.mockResolvedValue("user-a");
    prisma.$transaction.mockImplementation((callback) => callback(transactionClient));
    prisma.transaction.findFirst.mockResolvedValue(null);
    prisma.transaction.findMany.mockResolvedValue([]);
    prisma.transaction.create.mockResolvedValue({
      id: transactionId,
      reviewStatus: "NEEDS_REVIEW",
    });
    prisma.transaction.updateMany.mockResolvedValue({ count: 1 });
    prisma.category.findFirst.mockResolvedValue({ id: categoryId });
  });

  it("requires a verified mobile bearer identity before syncing", async () => {
    authenticate.mockResolvedValue(null);

    const response = await syncAutopilot(
      request("/api/autopilot/sync", { candidates: [candidate()] }),
    );

    expect(response.status).toBe(401);
    expect(prisma.transaction.create).not.toHaveBeenCalled();
  });

  it("rejects unstructured sensitive content, unsupported currency, invalid times, and unconsented coordinates", async () => {
    const cases = [
      candidate({ message: "raw notification text" }),
      candidate({ userId: "client-user" }),
      candidate({ currency: "USD" }),
      candidate({ detectedAt: "not-a-timestamp" }),
      candidate({ amount: 125.501 }),
      candidate({ latitude: 12.5 }),
      candidate({ latitude: 12.5, longitude: 77.5, locationConsent: false }),
      candidate({ latitude: 91, longitude: 77.5, locationConsent: true }),
    ];

    for (const invalid of cases) {
      const response = await syncAutopilot(
        request("/api/autopilot/sync", { candidates: [invalid] }),
      );
      expect(response.status).toBe(400);
    }

    expect(prisma.transaction.create).not.toHaveBeenCalled();
  });

  it("stores only a consented coordinate pair and keeps transaction and detection times distinct", async () => {
    const response = await syncAutopilot(
      request("/api/autopilot/sync", {
        candidates: [candidate({ locationConsent: true, latitude: 12.5, longitude: 77.5 })],
      }),
    );

    expect(response.status).toBe(200);
    expect(prisma.transaction.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          userId: "user-a",
          externalId: "autopilot:v1:NOTIFICATION:event:event-abc",
          reviewStatus: "NEEDS_REVIEW",
          date: new Date("2026-10-27T06:25:00.000Z"),
          sourceTransactionAt: new Date("2026-10-27T06:25:00.000Z"),
          sourceTransactionAtOriginal: "2026-10-27T06:25:00.000Z",
          detectedAt: new Date(detectedAt),
          locationLatitude: new Prisma.Decimal("12.5"),
          locationLongitude: new Prisma.Decimal("77.5"),
          locationCapturedAt: new Date(detectedAt),
        }),
      }),
    );
    expect(prisma.transaction.create.mock.calls[0][0].data.userId).not.toBe("client-user");
  });

  it("makes sync retries idempotent by the namespaced stable event ID", async () => {
    prisma.transaction.findFirst
      .mockResolvedValueOnce(null)
      .mockResolvedValueOnce({ id: transactionId, reviewStatus: "CONFIRMED" });
    const payload = { candidates: [candidate()] };

    const first = await syncAutopilot(request("/api/autopilot/sync", payload));
    const second = await syncAutopilot(request("/api/autopilot/sync", payload));
    const firstBody = await first.json();
    const secondBody = await second.json();

    expect(prisma.transaction.create).toHaveBeenCalledOnce();
    expect(transactionClient.$queryRaw).toHaveBeenCalled();
    expect(firstBody.results[0].reviewStatus).toBe("NEEDS_REVIEW");
    expect(secondBody.results[0]).toMatchObject({
      transactionId,
      reviewStatus: "CONFIRMED",
      created: false,
    });
  });

  it("reports fingerprint matches as possible duplicates without discarding candidates", async () => {
    prisma.transaction.findMany.mockResolvedValue([
      {
        id: "possible-duplicate",
        merchant: " Cafe ",
        amount: new Prisma.Decimal("125.50"),
        type: "EXPENSE",
        sourceKind: "SMS",
        sourceTransactionAt: new Date("2026-10-27T06:25:45.000Z"),
        date: new Date("2026-10-27T06:25:45.000Z"),
      },
    ]);

    const response = await syncAutopilot(
      request("/api/autopilot/sync", {
        candidates: [candidate({ sourceEventId: undefined, candidateId: "candidate-002" })],
      }),
    );

    expect(response.status).toBe(200);
    expect(prisma.transaction.create).toHaveBeenCalledOnce();
    await expect(response.json()).resolves.toMatchObject({
      results: [{
        created: true,
        possibleDuplicate: true,
        possibleDuplicateTransactionIds: ["possible-duplicate"],
        reviewStatus: "NEEDS_REVIEW",
      }],
    });
  });

  it("preserves duplicate warnings and identifies matching records on a stable-ID retry", async () => {
    prisma.transaction.findFirst
      .mockResolvedValueOnce(null)
      .mockResolvedValueOnce({
        id: transactionId,
        reviewStatus: "NEEDS_REVIEW",
      });
    prisma.transaction.findMany.mockResolvedValue([
      {
        id: "other-transaction",
        merchant: "Cafe",
        amount: new Prisma.Decimal("125.50"),
        type: "EXPENSE",
        sourceTransactionAt: new Date("2026-10-27T06:25:00.000Z"),
        date: new Date("2026-10-27T06:25:00.000Z"),
      },
    ]);

    const first = await syncAutopilot(
      request("/api/autopilot/sync", { candidates: [candidate()] }),
    );
    const retry = await syncAutopilot(
      request("/api/autopilot/sync", { candidates: [candidate()] }),
    );

    expect(first.status).toBe(200);
    expect(retry.status).toBe(200);
    expect(prisma.transaction.create).toHaveBeenCalledOnce();
    await expect(retry.json()).resolves.toMatchObject({
      results: [{
        transactionId,
        created: false,
        possibleDuplicate: true,
        possibleDuplicateTransactionIds: ["other-transaction"],
      }],
    });
  });

  it("keeps every lookup and state transition scoped to the authenticated user", async () => {
    prisma.transaction.findFirst.mockResolvedValue(null);
    const response = await smartConfirm(
      request(`/api/transactions/${transactionId}/smart-confirm`, { action: "confirm" }),
      { params: Promise.resolve({ id: transactionId }) },
    );

    expect(response.status).toBe(404);
    expect(prisma.transaction.findFirst).toHaveBeenCalledWith({
      where: { id: transactionId, userId: "user-a" },
      select: { id: true, reviewStatus: true },
    });
    expect(prisma.transaction.updateMany).not.toHaveBeenCalled();
  });

  it("confirms only unresolved records and stale confirm retries cannot revert them", async () => {
    prisma.transaction.findFirst
      .mockResolvedValueOnce({ id: transactionId, reviewStatus: "CONFIRMED" })
      .mockResolvedValueOnce({
        id: transactionId,
        reviewStatus: "CONFIRMED",
        merchant: "Cafe",
        amount: new Prisma.Decimal(125.5),
        type: "EXPENSE",
      });

    const response = await smartConfirm(
      request(`/api/transactions/${transactionId}/smart-confirm`, { action: "confirm" }),
      { params: Promise.resolve({ id: transactionId }) },
    );

    expect(response.status).toBe(200);
    expect(prisma.transaction.updateMany).toHaveBeenCalledWith({
      where: { id: transactionId, userId: "user-a", reviewStatus: "NEEDS_REVIEW" },
      data: { reviewStatus: "CONFIRMED" },
    });
    await expect(response.json()).resolves.toMatchObject({
      transaction: { reviewStatus: "CONFIRMED" },
    });
  });

  it("does not apply stale correction fields after a transaction is confirmed", async () => {
    prisma.transaction.findFirst
      .mockResolvedValueOnce({ id: transactionId, reviewStatus: "CONFIRMED" })
      .mockResolvedValueOnce({
        id: transactionId,
        reviewStatus: "CONFIRMED",
        merchant: "Original Cafe",
        amount: new Prisma.Decimal(125.5),
        type: "EXPENSE",
      });

    const response = await smartConfirm(
      request(`/api/transactions/${transactionId}/smart-confirm`, {
        action: "correct",
        merchant: "Stale edit",
        amount: 1,
        currency: "INR",
        type: "INCOME",
      }),
      { params: Promise.resolve({ id: transactionId }) },
    );

    expect(response.status).toBe(200);
    expect(prisma.transaction.updateMany).not.toHaveBeenCalled();
    await expect(response.json()).resolves.toMatchObject({
      transaction: { reviewStatus: "CONFIRMED", merchant: "Original Cafe" },
    });
  });

  it("corrects unresolved transactions only, validates category ownership, and leaves them for explicit confirmation", async () => {
    prisma.transaction.findFirst
      .mockResolvedValueOnce({ id: transactionId, reviewStatus: "NEEDS_REVIEW" })
      .mockResolvedValueOnce({
        id: transactionId,
        reviewStatus: "NEEDS_REVIEW",
        merchant: "Corrected Cafe",
        amount: new Prisma.Decimal(130),
        type: "EXPENSE",
      });

    const response = await smartConfirm(
      request(`/api/transactions/${transactionId}/smart-confirm`, {
        action: "correct",
        merchant: "Corrected Cafe",
        amount: 130,
        currency: "INR",
        type: "EXPENSE",
        categoryId,
      }),
      { params: Promise.resolve({ id: transactionId }) },
    );

    expect(response.status).toBe(200);
    expect(prisma.category.findFirst).toHaveBeenCalledWith({
      where: { id: categoryId, userId: "user-a" },
      select: { id: true },
    });
    expect(prisma.transaction.updateMany).toHaveBeenCalledWith({
      where: { id: transactionId, userId: "user-a", reviewStatus: "NEEDS_REVIEW" },
      data: expect.objectContaining({ merchant: "Corrected Cafe", categoryId }),
    });
    await expect(response.json()).resolves.toMatchObject({
      transaction: { reviewStatus: "NEEDS_REVIEW" },
    });
  });

  it("leaves a transaction unresolved for review_later", async () => {
    prisma.transaction.findFirst.mockResolvedValue({
      id: transactionId,
      reviewStatus: "NEEDS_REVIEW",
    });

    const response = await smartConfirm(
      request(`/api/transactions/${transactionId}/smart-confirm`, { action: "review_later" }),
      { params: Promise.resolve({ id: transactionId }) },
    );

    expect(response.status).toBe(200);
    expect(prisma.transaction.updateMany).not.toHaveBeenCalled();
    await expect(response.json()).resolves.toMatchObject({
      transactionId,
      reviewStatus: "NEEDS_REVIEW",
    });
  });
});

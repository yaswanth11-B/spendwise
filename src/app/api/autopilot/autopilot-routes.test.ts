import { Prisma } from "@prisma/client";
import { beforeEach, describe, expect, it, vi } from "vitest";

const { authenticate, prisma, transactionClient, reviewAction } = vi.hoisted(() => {
  const transaction = {
    findFirst: vi.fn(),
    findMany: vi.fn(),
    create: vi.fn(),
    updateMany: vi.fn(),
  };
  const reviewAction = {
    findUnique: vi.fn(),
    findFirst: vi.fn(),
    create: vi.fn(),
  };
  const transactionClient = {
    $queryRaw: vi.fn(),
    transaction,
    transactionReviewAction: reviewAction,
    category: { findFirst: vi.fn() },
  };
  return {
    authenticate: vi.fn(),
    transactionClient,
    reviewAction,
    prisma: {
      $transaction: vi.fn(),
      transaction,
      transactionReviewAction: reviewAction,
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
    reviewAction.findUnique.mockResolvedValue(null);
    reviewAction.findFirst.mockResolvedValue(null);
    reviewAction.create.mockResolvedValue({ id: "action-id" });
    transactionClient.category.findFirst.mockResolvedValue({ id: categoryId });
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

  it("accepts manually entered candidates using the transaction model's MANUAL source kind", async () => {
    const response = await syncAutopilot(
      request("/api/autopilot/sync", {
        candidates: [
          candidate({
            candidateId: "manual:candidate-001",
            sourceKind: "MANUAL",
            sourceEventId: undefined,
            sourceTransactionAt: undefined,
          }),
        ],
      }),
    );

    expect(response.status).toBe(200);
    expect(prisma.transaction.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          sourceKind: "MANUAL",
          reviewStatus: "NEEDS_REVIEW",
        }),
      }),
    );
  });

  it("auto-confirms eligible high-confidence captures after server duplicate checks", async () => {
    prisma.transaction.create.mockResolvedValue({
      id: transactionId,
      reviewStatus: "CONFIRMED",
    });
    const response = await syncAutopilot(
      request("/api/autopilot/sync", {
        candidates: [
          candidate({
            confidence: "HIGH",
            confidenceReason: "complete_parse_unique_reference",
            referenceId: "UPI123456",
            sourceTransactionAt: "2026-10-27T06:25:00.000Z",
            alertKind: "TRANSACTION",
            suggestedCategory: "Food & Dining",
          }),
        ],
      }),
    );

    expect(response.status).toBe(200);
    expect(transactionClient.category.findFirst).toHaveBeenCalledWith({
      where: { userId: "user-a", name: "Food & Dining" },
      select: { id: true },
    });
    expect(prisma.transaction.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          userId: "user-a",
          reviewStatus: "CONFIRMED",
          categoryId,
          description: "Capture assessment: complete parse unique reference.",
        }),
      }),
    );
    await expect(response.json()).resolves.toMatchObject({
      results: [{ reviewStatus: "CONFIRMED", created: true }],
    });
  });

  it("keeps a high-confidence candidate pending when server duplicate evidence exists", async () => {
    prisma.transaction.findMany.mockResolvedValue([
      {
        id: "matching-transaction",
        merchant: "Cafe",
        amount: new Prisma.Decimal("125.50"),
        type: "EXPENSE",
        sourceTransactionAt: new Date("2026-10-27T06:25:00.000Z"),
        date: new Date("2026-10-27T06:25:00.000Z"),
      },
    ]);
    const response = await syncAutopilot(
      request("/api/autopilot/sync", {
        candidates: [
          candidate({
            confidence: "HIGH",
            confidenceReason: "complete_parse_unique_reference",
            referenceId: "UPI123456",
          }),
        ],
      }),
    );

    expect(response.status).toBe(200);
    expect(prisma.transaction.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({ reviewStatus: "NEEDS_REVIEW" }),
      }),
    );
    await expect(response.json()).resolves.toMatchObject({
      results: [{
        reviewStatus: "NEEDS_REVIEW",
        possibleDuplicate: true,
        possibleDuplicateTransactionIds: ["matching-transaction"],
      }],
    });
  });

  it("rejects high-confidence claims without complete server-verifiable evidence", async () => {
    const response = await syncAutopilot(
      request("/api/autopilot/sync", {
        candidates: [
          candidate({
            confidence: "HIGH",
            confidenceReason: "complete_parse_unique_reference",
            referenceId: undefined,
          }),
        ],
      }),
    );

    expect(response.status).toBe(400);
    expect(prisma.transaction.create).not.toHaveBeenCalled();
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
        possibleDuplicateMatchesTruncated: false,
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
        possibleDuplicateMatchesTruncated: false,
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
    expect(prisma.transaction.findFirst).toHaveBeenCalledWith(expect.objectContaining({
      where: { id: transactionId, userId: "user-a" },
    }));
    expect(prisma.transaction.updateMany).not.toHaveBeenCalled();
  });

  it("confirms only unresolved records and stale confirm retries cannot revert them", async () => {
    prisma.transaction.findFirst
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
    expect(prisma.transaction.updateMany).not.toHaveBeenCalled();
    await expect(response.json()).resolves.toMatchObject({
      transaction: { reviewStatus: "CONFIRMED" },
      idempotent: true,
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
    expect(transactionClient.category.findFirst).toHaveBeenCalledWith({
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

  it("rejects an owned unresolved candidate and records a reason and idempotency key", async () => {
    prisma.transaction.findFirst
      .mockResolvedValueOnce({
        id: transactionId,
        reviewStatus: "NEEDS_REVIEW",
        merchant: "Cafe",
        amount: new Prisma.Decimal("125.50"),
        type: "EXPENSE",
      })
      .mockResolvedValueOnce({
        id: transactionId,
        reviewStatus: "REJECTED",
        merchant: "Cafe",
        amount: new Prisma.Decimal("125.50"),
        type: "EXPENSE",
      });

    const response = await smartConfirm(
      request(`/api/transactions/${transactionId}/smart-confirm`, {
        action: "reject",
        idempotencyKey: "reject-key-0001",
        reason: "Not my transaction",
      }),
      { params: Promise.resolve({ id: transactionId }) },
    );

    expect(response.status).toBe(200);
    expect(prisma.transaction.updateMany).toHaveBeenCalledWith({
      where: { id: transactionId, userId: "user-a", reviewStatus: "NEEDS_REVIEW" },
      data: { reviewStatus: "REJECTED" },
    });
    expect(reviewAction.create).toHaveBeenCalledWith({
      data: {
        transactionId,
        userId: "user-a",
        action: "REJECT",
        idempotencyKey: "reject-key-0001",
        reason: "Not my transaction",
      },
    });
    await expect(response.json()).resolves.toMatchObject({
      transaction: { id: transactionId, reviewStatus: "REJECTED" },
      reviewStatus: "REJECTED",
      idempotent: false,
    });
  });

  it("requires authentication and hides another user's candidate on rejection", async () => {
    authenticate.mockResolvedValueOnce(null);
    const unauthorized = await smartConfirm(
      request(`/api/transactions/${transactionId}/smart-confirm`, { action: "reject" }),
      { params: Promise.resolve({ id: transactionId }) },
    );
    expect(unauthorized.status).toBe(401);

    authenticate.mockResolvedValue("user-a");
    prisma.transaction.findFirst.mockResolvedValue(null);
    const notOwned = await smartConfirm(
      request(`/api/transactions/${transactionId}/smart-confirm`, { action: "reject" }),
      { params: Promise.resolve({ id: transactionId }) },
    );

    expect(notOwned.status).toBe(404);
    expect(prisma.transaction.updateMany).not.toHaveBeenCalled();
    expect(reviewAction.create).not.toHaveBeenCalled();
  });

  it("returns an idempotent acknowledgement when an offline rejection retries", async () => {
    const rejected = {
      transactionId,
      action: "REJECT",
      reason: null,
    };
    reviewAction.findUnique.mockResolvedValue(rejected);
    prisma.transaction.findFirst.mockResolvedValue({
      id: transactionId,
      reviewStatus: "REJECTED",
      merchant: "Cafe",
      amount: new Prisma.Decimal("125.50"),
      type: "EXPENSE",
    });

    const response = await smartConfirm(
      request(`/api/transactions/${transactionId}/smart-confirm`, {
        action: "reject",
        idempotencyKey: "offline-reject-0001",
      }),
      { params: Promise.resolve({ id: transactionId }) },
    );

    expect(response.status).toBe(200);
    expect(prisma.transaction.updateMany).not.toHaveBeenCalled();
    await expect(response.json()).resolves.toMatchObject({
      reviewStatus: "REJECTED",
      idempotent: true,
    });
  });

  it("rejects confirm-versus-reject races and already-resolved candidates", async () => {
    prisma.transaction.findFirst
      .mockResolvedValueOnce({
        id: transactionId,
        reviewStatus: "NEEDS_REVIEW",
        merchant: "Cafe",
        amount: new Prisma.Decimal("125.50"),
        type: "EXPENSE",
      })
      .mockResolvedValueOnce({
        id: transactionId,
        reviewStatus: "CONFIRMED",
        merchant: "Cafe",
        amount: new Prisma.Decimal("125.50"),
        type: "EXPENSE",
      });
    prisma.transaction.updateMany.mockResolvedValueOnce({ count: 0 });

    const race = await smartConfirm(
      request(`/api/transactions/${transactionId}/smart-confirm`, {
        action: "reject",
        idempotencyKey: "race-reject-key-01",
      }),
      { params: Promise.resolve({ id: transactionId }) },
    );
    expect(race.status).toBe(409);

    prisma.transaction.findFirst.mockResolvedValue({
      id: transactionId,
      reviewStatus: "CONFIRMED",
      merchant: "Cafe",
      amount: new Prisma.Decimal("125.50"),
      type: "EXPENSE",
    });
    const resolved = await smartConfirm(
      request(`/api/transactions/${transactionId}/smart-confirm`, {
        action: "reject",
        idempotencyKey: "late-reject-key-01",
      }),
      { params: Promise.resolve({ id: transactionId }) },
    );
    expect(resolved.status).toBe(409);
    expect(reviewAction.create).not.toHaveBeenCalled();
  });

  it("returns a safe conflict when an idempotency key races with another transaction", async () => {
    prisma.transaction.findFirst.mockResolvedValue({
      id: transactionId,
      reviewStatus: "NEEDS_REVIEW",
      merchant: "Cafe",
      amount: new Prisma.Decimal("125.50"),
      type: "EXPENSE",
    });
    reviewAction.findUnique
      .mockResolvedValueOnce(null)
      .mockResolvedValueOnce({
        transactionId: "cdddddddddddddddddddddddd",
        action: "REJECT",
        reason: null,
      });
    reviewAction.create.mockRejectedValueOnce(
      new Prisma.PrismaClientKnownRequestError("Unique constraint", {
        code: "P2002",
        clientVersion: "7.10.1",
      }),
    );

    const response = await smartConfirm(
      request(`/api/transactions/${transactionId}/smart-confirm`, {
        action: "reject",
        idempotencyKey: "shared-reject-key-01",
      }),
      { params: Promise.resolve({ id: transactionId }) },
    );

    expect(response.status).toBe(409);
    await expect(response.json()).resolves.toMatchObject({
      error: "Idempotency key was already used for a different action.",
    });
  });
});

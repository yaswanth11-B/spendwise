import { beforeEach, describe, expect, it, vi } from "vitest";

const { auth, prisma } = vi.hoisted(() => ({
  auth: vi.fn(),
  prisma: {
    category: { findMany: vi.fn(), findFirst: vi.fn() },
    importBatch: { upsert: vi.fn(), findFirst: vi.fn(), update: vi.fn() },
    transaction: { findMany: vi.fn(), createMany: vi.fn() },
    recurringExpense: {
      findMany: vi.fn(),
      findFirst: vi.fn(),
      create: vi.fn(),
      updateMany: vi.fn(),
      deleteMany: vi.fn(),
    },
    $transaction: vi.fn(),
  },
}));

vi.mock("@/auth", () => ({ auth }));
vi.mock("@/lib/prisma", () => ({ prisma }));

import { POST as previewImport } from "@/app/api/imports/preview/route";
import { POST as commitImport } from "@/app/api/imports/route";
import { GET as getRecurring, POST as createRecurring } from "@/app/api/recurring-expenses/route";
import { PATCH as updateRecurring } from "@/app/api/recurring-expenses/[id]/route";
import { POST as advanceRecurring } from "@/app/api/recurring-expenses/[id]/advance/route";

const categoryId = `c${"a".repeat(24)}`;
const batchId = `c${"b".repeat(24)}`;
const recurringId = `c${"d".repeat(24)}`;
const validRows = [{
  rowNumber: 2,
  data: {
    date: "2026-10-04T00:00:00.000Z",
    description: "Cafe",
    amount: 25,
    type: "EXPENSE",
    categoryId,
    externalId: "bank-42",
  },
  errors: [],
}];

function csvRequest(body = "date,description,amount,type,category,external_id\n2026-10-04,Cafe,25,EXPENSE,Food,bank-42") {
  return new Request("http://localhost/api/imports/preview", {
    method: "POST",
    headers: {
      origin: "http://localhost",
      "content-type": "text/csv",
      "x-file-name": "transactions.csv",
    },
    body,
  });
}

describe("Phase 5 authentication and ownership", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    auth.mockResolvedValue(null);
    prisma.$transaction.mockImplementation((callback: (client: typeof prisma) => Promise<unknown>) => callback(prisma));
  });

  it("rejects unauthenticated import and recurring-rule requests before database access", async () => {
    expect((await previewImport(csvRequest())).status).toBe(401);
    expect((await commitImport(new Request("http://localhost/api/imports", { method: "POST" }))).status).toBe(401);
    expect((await getRecurring()).status).toBe(401);
    expect(prisma.category.findMany).not.toHaveBeenCalled();
    expect(prisma.importBatch.findFirst).not.toHaveBeenCalled();
    expect(prisma.recurringExpense.findMany).not.toHaveBeenCalled();
  });

  it("limits upload MIME/name and reports malformed CSV without creating a batch", async () => {
    auth.mockResolvedValue({ user: { id: "user-a" } });
    const unsupported = await previewImport(new Request("http://localhost/api/imports/preview", {
      method: "POST",
      headers: { origin: "http://localhost", "content-type": "application/json", "x-file-name": "file.csv" },
      body: "{}",
    }));
    const malformed = await previewImport(csvRequest('date,description,amount,type,category\n2026-10-01,"unclosed,4,EXPENSE,Food'));

    expect(unsupported.status).toBe(415);
    expect(malformed.status).toBe(400);
    expect(prisma.importBatch.upsert).not.toHaveBeenCalled();
  });

  it("rejects oversized CSV bodies before reading or persisting them", async () => {
    auth.mockResolvedValue({ user: { id: "user-a" } });
    const response = await previewImport(new Request("http://localhost/api/imports/preview", {
      method: "POST",
      headers: {
        origin: "http://localhost",
        "content-type": "text/csv",
        "x-file-name": "transactions.csv",
        "content-length": String(2 * 1024 * 1024 + 1),
      },
      body: "date,description,amount,type,category",
    }));

    expect(response.status).toBe(400);
    expect(prisma.category.findMany).not.toHaveBeenCalled();
    expect(prisma.importBatch.upsert).not.toHaveBeenCalled();
  });

  it("creates a preview batch for the authenticated user and scopes category lookup", async () => {
    auth.mockResolvedValue({ user: { id: "user-a" } });
    prisma.category.findMany.mockResolvedValue([{ id: categoryId, name: "Food" }]);
    prisma.importBatch.upsert.mockResolvedValue({
      id: batchId,
      status: "PREVIEWED",
      rows: validRows,
      totalRows: 1,
      validRows: 1,
      invalidRows: 0,
      imported: 0,
      skipped: 0,
      failed: 0,
    });

    const response = await previewImport(csvRequest());
    const body = await response.json();

    expect(response.status).toBe(200);
    expect(body.validRows).toBe(1);
    expect(body.preview[0].description).toBe("Cafe");
    expect(prisma.category.findMany).toHaveBeenCalledWith({
      where: { userId: "user-a" },
      select: { id: true, name: true },
    });
    expect(prisma.importBatch.upsert).toHaveBeenCalledWith(expect.objectContaining({
      where: { userId_fileHash: { userId: "user-a", fileHash: expect.any(String) } },
      create: expect.objectContaining({ userId: "user-a", totalRows: 1 }),
      update: {},
    }));
  });

  it("imports only owned categories and records an idempotent completed batch", async () => {
    auth.mockResolvedValue({ user: { id: "user-a" } });
    prisma.importBatch.findFirst.mockResolvedValue({
      id: batchId,
      userId: "user-a",
      status: "PREVIEWED",
      rows: validRows,
      totalRows: 1,
    });
    prisma.category.findMany.mockResolvedValue([{ id: categoryId }]);
    prisma.transaction.findMany.mockResolvedValue([]);
    prisma.transaction.createMany.mockResolvedValue({ count: 1 });

    const request = () => new Request("http://localhost/api/imports", {
      method: "POST",
      headers: { origin: "http://localhost", "content-type": "application/json" },
      body: JSON.stringify({ batchId }),
    });
    const response = await commitImport(request());
    expect(await response.json()).toMatchObject({ processed: 1, imported: 1, skipped: 0, failed: 0 });
    expect(prisma.importBatch.findFirst).toHaveBeenCalledWith({ where: { id: batchId, userId: "user-a" } });
    expect(prisma.transaction.createMany).toHaveBeenCalledWith(expect.objectContaining({
      skipDuplicates: true,
      data: [expect.objectContaining({
        userId: "user-a",
        categoryId,
        importBatchId: batchId,
        externalId: "bank-42",
      })],
    }));
    expect(prisma.importBatch.update).toHaveBeenCalledWith(expect.objectContaining({
      data: expect.objectContaining({ status: "COMPLETED", rows: [], imported: 1 }),
    }));

    prisma.importBatch.findFirst.mockResolvedValue({
      id: batchId,
      status: "COMPLETED",
      rows: [],
      totalRows: 1,
      imported: 1,
      skipped: 0,
      failed: 0,
    });
    const retry = await commitImport(request());
    expect(await retry.json()).toMatchObject({ imported: 1 });
    expect(prisma.transaction.createMany).toHaveBeenCalledTimes(1);
  });

  it("does not expose or commit an import batch owned by another user", async () => {
    auth.mockResolvedValue({ user: { id: "user-a" } });
    prisma.importBatch.findFirst.mockResolvedValue(null);
    const response = await commitImport(new Request("http://localhost/api/imports", {
      method: "POST",
      headers: { origin: "http://localhost", "content-type": "application/json" },
      body: JSON.stringify({ batchId }),
    }));

    expect(response.status).toBe(404);
    expect(prisma.importBatch.findFirst).toHaveBeenCalledWith({ where: { id: batchId, userId: "user-a" } });
    expect(prisma.transaction.createMany).not.toHaveBeenCalled();
  });

  it("skips a source external ID already imported by the same user", async () => {
    auth.mockResolvedValue({ user: { id: "user-a" } });
    prisma.importBatch.findFirst.mockResolvedValue({
      id: batchId,
      status: "PREVIEWED",
      rows: validRows,
      totalRows: 1,
    });
    prisma.category.findMany.mockResolvedValue([{ id: categoryId }]);
    prisma.transaction.findMany.mockResolvedValue([{ externalId: "bank-42" }]);

    const response = await commitImport(new Request("http://localhost/api/imports", {
      method: "POST",
      headers: { origin: "http://localhost", "content-type": "application/json" },
      body: JSON.stringify({ batchId }),
    }));

    expect(await response.json()).toMatchObject({ processed: 1, imported: 0, skipped: 1, failed: 0 });
    expect(prisma.transaction.findMany).toHaveBeenCalledWith(expect.objectContaining({
      where: { userId: "user-a", externalId: { in: ["bank-42"] } },
    }));
    expect(prisma.transaction.createMany).not.toHaveBeenCalled();
  });

  it("checks recurring categories and scopes rule updates to the session user", async () => {
    auth.mockResolvedValue({ user: { id: "user-a" } });
    prisma.category.findFirst.mockResolvedValue(null);
    const create = await createRecurring(new Request("http://localhost/api/recurring-expenses", {
      method: "POST",
      headers: { origin: "http://localhost", "content-type": "application/json" },
      body: JSON.stringify({
        description: "Rent",
        amount: 1000,
        categoryId,
        frequency: "MONTHLY",
        startDate: "2026-10-31",
        nextDueDate: "2026-10-31",
      }),
    }));
    expect(create.status).toBe(404);
    expect(prisma.category.findFirst).toHaveBeenCalledWith({
      where: { id: categoryId, userId: "user-a" },
      select: { id: true },
    });
    expect(prisma.recurringExpense.create).not.toHaveBeenCalled();

    prisma.recurringExpense.findFirst.mockResolvedValue(null);
    const update = await updateRecurring(new Request(`http://localhost/api/recurring-expenses/${recurringId}`, {
      method: "PATCH",
      headers: { origin: "http://localhost", "content-type": "application/json" },
      body: JSON.stringify({ isActive: false }),
    }), { params: Promise.resolve({ id: recurringId }) });
    expect(update.status).toBe(404);
    expect(prisma.recurringExpense.findFirst).toHaveBeenCalledWith(expect.objectContaining({
      where: { id: recurringId, userId: "user-a" },
    }));
    expect(prisma.recurringExpense.updateMany).not.toHaveBeenCalled();
  });

  it("does not advance paused rules", async () => {
    auth.mockResolvedValue({ user: { id: "user-a" } });
    prisma.recurringExpense.findFirst.mockResolvedValue({
      id: recurringId,
      isActive: false,
      nextDueDate: new Date("2026-10-31T00:00:00.000Z"),
    });
    const response = await advanceRecurring(new Request(`http://localhost/api/recurring-expenses/${recurringId}/advance`, {
      method: "POST",
      headers: { origin: "http://localhost", "content-type": "application/json" },
      body: JSON.stringify({ expectedNextDueDate: "2026-10-31" }),
    }), { params: Promise.resolve({ id: recurringId }) });

    expect(response.status).toBe(409);
    expect(prisma.recurringExpense.updateMany).not.toHaveBeenCalled();
  });
});

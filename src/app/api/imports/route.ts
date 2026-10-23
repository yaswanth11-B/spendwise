import { Prisma } from "@prisma/client";
import { authenticatedUserId, isSameOrigin, privateJson } from "@/lib/api-auth";
import { CsvImportError, parseStoredImportRows } from "@/lib/csv-import";
import { prisma } from "@/lib/prisma";
import { importCommitSchema } from "@/lib/validation";

async function getBody(request: Request): Promise<unknown> {
  try {
    return await request.json();
  } catch (error) {
    if (error instanceof SyntaxError) return null;
    throw error;
  }
}

export async function POST(request: Request) {
  const userId = await authenticatedUserId();
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });
  if (!isSameOrigin(request)) {
    return privateJson({ error: "Invalid request origin" }, { status: 403 });
  }

  const parsed = importCommitSchema.safeParse(await getBody(request));
  if (!parsed.success) {
    return privateJson({ error: "A valid import batch is required." }, { status: 400 });
  }

  try {
    const result = await prisma.$transaction(async (transactionClient) => {
      const batch = await transactionClient.importBatch.findFirst({
        where: { id: parsed.data.batchId, userId },
      });
      if (!batch) return { error: "Import preview not found.", status: 404 as const };
      if (batch.status === "COMPLETED") {
        return {
          status: 200 as const,
          processed: batch.totalRows,
          imported: batch.imported,
          skipped: batch.skipped,
          failed: batch.failed,
        };
      }

      const rows = parseStoredImportRows(batch.rows);
      const readyRows = rows.filter((row) => row.data);
      const categoryIds = [...new Set(readyRows.flatMap((row) => row.data ? [row.data.categoryId] : []))];
      const categories = await transactionClient.category.findMany({
        where: { userId, id: { in: categoryIds } },
        select: { id: true },
      });
      const ownedCategoryIds = new Set(categories.map((category) => category.id));
      const failed = rows.filter((row) => row.errors.length > 0 || (row.data && !ownedCategoryIds.has(row.data.categoryId))).length;

      const externalIds = readyRows.flatMap((row) =>
        row.data?.externalId && ownedCategoryIds.has(row.data.categoryId) ? [row.data.externalId] : [],
      );
      const existing = externalIds.length
        ? await transactionClient.transaction.findMany({
          where: { userId, externalId: { in: externalIds } },
          select: { externalId: true },
        })
        : [];
      const seenExternalIds = new Set(existing.flatMap((item) => item.externalId ? [item.externalId] : []));
      let skippedById = 0;
      const createRows = readyRows.flatMap((row) => {
        if (!row.data || !ownedCategoryIds.has(row.data.categoryId)) return [];
        if (row.data.externalId && seenExternalIds.has(row.data.externalId)) {
          skippedById += 1;
          return [];
        }
        if (row.data.externalId) seenExternalIds.add(row.data.externalId);
        return [{
          userId,
          categoryId: row.data.categoryId,
          type: row.data.type,
          merchant: row.data.description,
          amount: new Prisma.Decimal(row.data.amount),
          date: new Date(row.data.date),
          externalId: row.data.externalId,
          importBatchId: batch.id,
          importRow: row.rowNumber,
        }];
      });

      const created = createRows.length
        ? await transactionClient.transaction.createMany({ data: createRows, skipDuplicates: true })
        : { count: 0 };
      const imported = created.count;
      const skipped = skippedById + createRows.length - imported;
      await transactionClient.importBatch.update({
        where: { id: batch.id },
        data: {
          status: "COMPLETED",
          rows: [],
          validRows: readyRows.length,
          invalidRows: batch.totalRows - readyRows.length,
          imported,
          skipped,
          failed,
          completedAt: new Date(),
        },
      });
      return { status: 200 as const, processed: batch.totalRows, imported, skipped, failed };
    }, { isolationLevel: Prisma.TransactionIsolationLevel.Serializable });

    if ("error" in result) {
      return privateJson({ error: result.error }, { status: result.status });
    }
    return privateJson(result);
  } catch (error) {
    if (error instanceof CsvImportError) {
      return privateJson({ error: error.message }, { status: 400 });
    }
    if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === "P2034") {
      return privateJson({ error: "This import is already being processed. Retry in a moment." }, { status: 409 });
    }
    throw error;
  }
}

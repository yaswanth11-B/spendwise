import { createHash } from "node:crypto";
import { authenticatedUserId, isSameOrigin, privateJson } from "@/lib/api-auth";
import {
  CsvImportError,
  MAX_CSV_BYTES,
  parseCsvImport,
} from "@/lib/csv-import";
import { prisma } from "@/lib/prisma";

async function readCsvBody(request: Request) {
  const declaredLength = Number(request.headers.get("content-length"));
  if (Number.isFinite(declaredLength) && declaredLength > MAX_CSV_BYTES) {
    throw new CsvImportError("CSV files must be 2 MB or smaller.");
  }
  if (!request.body) throw new CsvImportError("The CSV file is empty.");

  const reader = request.body.getReader();
  const chunks: Uint8Array[] = [];
  let totalBytes = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    totalBytes += value.byteLength;
    if (totalBytes > MAX_CSV_BYTES) {
      await reader.cancel();
      throw new CsvImportError("CSV files must be 2 MB or smaller.");
    }
    chunks.push(value);
  }

  const bytes = Buffer.concat(chunks.map((chunk) => Buffer.from(chunk)));
  let text: string;
  try {
    text = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
  } catch {
    throw new CsvImportError("The CSV must use valid UTF-8 text.");
  }
  return { bytes, text };
}

function batchResponse(batch: {
  id: string;
  status: "PREVIEWED" | "COMPLETED";
  rows: unknown;
  totalRows: number;
  validRows: number;
  invalidRows: number;
  imported: number;
  skipped: number;
  failed: number;
}) {
  const rows = Array.isArray(batch.rows) ? batch.rows as {
    rowNumber: number;
    data: { date: string; description: string; amount: number; type: string; categoryId: string; externalId: string | null } | null;
    errors: string[];
  }[] : [];
  const validRows = rows.filter((row) => row.data);
  const invalidRows = rows.filter((row) => row.errors.length > 0);
  return {
    batchId: batch.id,
    status: batch.status,
    totalRows: batch.totalRows,
    validRows: batch.status === "COMPLETED" ? batch.validRows : validRows.length,
    invalidRows: batch.status === "COMPLETED" ? batch.invalidRows : invalidRows.length,
    imported: batch.imported,
    skipped: batch.skipped,
    failed: batch.failed,
    preview: validRows.slice(0, 20).map(({ rowNumber, data }) => ({ rowNumber, ...data })),
    errors: invalidRows.slice(0, 100).map(({ rowNumber, errors }) => ({ rowNumber, errors })),
    omittedPreviewRows: Math.max(0, validRows.length - 20),
    omittedErrorRows: Math.max(0, invalidRows.length - 100),
  };
}

export async function POST(request: Request) {
  const userId = await authenticatedUserId();
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });
  if (!isSameOrigin(request)) {
    return privateJson({ error: "Invalid request origin" }, { status: 403 });
  }
  const contentType = request.headers.get("content-type")?.split(";")[0].trim().toLowerCase();
  const fileName = request.headers.get("x-file-name") ?? "";
  if (contentType !== "text/csv" || !/^[^/\\]{1,255}\.csv$/i.test(fileName)) {
    return privateJson({ error: "Upload a .csv file using the CSV file format." }, { status: 415 });
  }

  try {
    const { bytes, text } = await readCsvBody(request);
    const categories = await prisma.category.findMany({
      where: { userId },
      select: { id: true, name: true },
    });
    const rows = parseCsvImport(text, categories);
    const fileHash = createHash("sha256").update(bytes).digest("hex");
    const batch = await prisma.importBatch.upsert({
      where: { userId_fileHash: { userId, fileHash } },
      create: {
        userId,
        fileHash,
        rows: JSON.parse(JSON.stringify(rows)),
        totalRows: rows.length,
        validRows: rows.filter((row) => row.data).length,
        invalidRows: rows.filter((row) => row.errors.length > 0).length,
      },
      update: {},
    });
    return privateJson(batchResponse(batch));
  } catch (error) {
    if (error instanceof CsvImportError) {
      return privateJson({ error: error.message }, { status: 400 });
    }
    throw error;
  }
}

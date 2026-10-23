import { z } from "zod";
import { transactionCreateSchema } from "@/lib/validation";

export const MAX_CSV_BYTES = 2 * 1024 * 1024;
export const MAX_CSV_ROWS = 5000;
const requiredHeaders = ["date", "description", "amount", "type", "category"];
const allowedHeaders = new Set([...requiredHeaders, "external_id"]);

export type CsvImportRow = {
  rowNumber: number;
  data: {
    date: string;
    description: string;
    amount: number;
    type: "INCOME" | "EXPENSE";
    categoryId: string;
    externalId: string | null;
  } | null;
  errors: string[];
};

type OwnedCategory = { id: string; name: string };

export class CsvImportError extends Error {}

function parseRecords(text: string) {
  const records: string[][] = [];
  let record: string[] = [];
  let field = "";
  let quoted = false;
  let quoteClosed = false;

  for (let index = 0; index < text.length; index += 1) {
    const character = text[index];
    if (quoted) {
      if (character === '"') {
        if (text[index + 1] === '"') {
          field += '"';
          index += 1;
        } else {
          quoted = false;
          quoteClosed = true;
        }
      } else {
        field += character;
      }
      continue;
    }

    if (quoteClosed && character !== "," && character !== "\r" && character !== "\n" && character !== " " && character !== "\t") {
      throw new CsvImportError("Malformed CSV: unexpected character after a closing quote.");
    }
    if (character === '"' && field.length > 0 && !quoteClosed) {
      throw new CsvImportError("Malformed CSV: a quote appeared inside an unquoted field.");
    }
    if (character === '"' && !field && !quoteClosed) {
      quoted = true;
    } else if (character === "," ) {
      record.push(field.trim());
      field = "";
      quoteClosed = false;
    } else if (character === "\r" || character === "\n") {
      if (character === "\r" && text[index + 1] === "\n") index += 1;
      record.push(field.trim());
      if (record.some((value) => value.length > 0)) records.push(record);
      record = [];
      field = "";
      quoteClosed = false;
    } else {
      field += character;
    }
  }
  if (quoted) throw new CsvImportError("Malformed CSV: an opening quote was not closed.");
  if (field.length || record.length || quoteClosed) {
    record.push(field.trim());
    if (record.some((value) => value.length > 0)) records.push(record);
  }
  return records;
}

const storedRowSchema = z.object({
  rowNumber: z.number().int().positive(),
  data: z.object({
    date: z.string(),
    description: z.string(),
    amount: z.number().positive(),
    type: z.enum(["INCOME", "EXPENSE"]),
    categoryId: z.string().cuid(),
    externalId: z.string().nullable(),
  }).nullable(),
  errors: z.array(z.string()),
});

export function parseCsvImport(text: string, categories: OwnedCategory[]): CsvImportRow[] {
  const records = parseRecords(text.replace(/^\uFEFF/, ""));
  if (!records.length) throw new CsvImportError("The CSV file is empty.");
  if (records.length - 1 > MAX_CSV_ROWS) {
    throw new CsvImportError(`A file can contain at most ${MAX_CSV_ROWS} data rows.`);
  }

  const headers = records[0].map((header) => header.trim().toLowerCase());
  if (new Set(headers).size !== headers.length || headers.some((header) => !allowedHeaders.has(header))) {
    throw new CsvImportError("Use the supported CSV headers: date, description, amount, type, category, and optional external_id.");
  }
  if (requiredHeaders.some((header) => !headers.includes(header))) {
    throw new CsvImportError("The CSV is missing a required column. Required: date, description, amount, type, category.");
  }

  const categoryIdsByName = new Map<string, string[]>();
  for (const category of categories) {
    const key = category.name.trim().toLocaleLowerCase("en");
    categoryIdsByName.set(key, [...(categoryIdsByName.get(key) ?? []), category.id]);
  }

  return records.slice(1).map((record, index) => {
    const errors: string[] = [];
    const values = Object.fromEntries(headers.map((header, column) => [header, record[column] ?? ""]));
    if (record.length !== headers.length) errors.push("Row has a different number of columns than the header.");

    const date = values.date ?? "";
    const parsedDate = /^\d{4}-\d{2}-\d{2}$/.test(date) ? new Date(`${date}T00:00:00.000Z`) : null;
    if (!parsedDate || parsedDate.toISOString().slice(0, 10) !== date) errors.push("Date must be a real date in YYYY-MM-DD format.");

    const amountText = values.amount ?? "";
    if (!/^\d+(?:\.\d{1,2})?$/.test(amountText)) errors.push("Amount must be positive and have no more than two decimal places.");
    const amount = Number(amountText);
    if (!Number.isFinite(amount) || amount <= 0 || amount > 9999999999.99) {
      errors.push("Amount must be greater than zero and no more than ₹9,999,999,999.99.");
    }

    const description = (values.description ?? "").trim();
    if (!description || description.length > 120) errors.push("Description is required and must be at most 120 characters.");

    const type = (values.type ?? "").trim().toUpperCase();
    if (type !== "INCOME" && type !== "EXPENSE") errors.push("Type must be INCOME or EXPENSE.");

    const categoryName = (values.category ?? "").trim().toLocaleLowerCase("en");
    const matchingCategories = categoryIdsByName.get(categoryName) ?? [];
    if (matchingCategories.length !== 1) errors.push(
      matchingCategories.length ? "Category name is ambiguous; choose a uniquely named category." : "Category must match one of your existing categories.",
    );

    const externalId = (values.external_id ?? "").trim() || null;
    if (externalId && externalId.length > 200) errors.push("External ID must be at most 200 characters.");

    if (!errors.length) {
      const transaction = transactionCreateSchema.safeParse({
        merchant: description,
        amount,
        type,
        date: `${date}T00:00:00.000Z`,
        categoryId: matchingCategories[0],
      });
      if (!transaction.success) errors.push("Transaction fields are invalid.");
    }

    return {
      rowNumber: index + 2,
      data: errors.length ? null : {
        date: `${date}T00:00:00.000Z`,
        description,
        amount,
        type: type as "INCOME" | "EXPENSE",
        categoryId: matchingCategories[0],
        externalId,
      },
      errors,
    };
  });
}

export function parseStoredImportRows(value: unknown) {
  if (!Array.isArray(value)) throw new CsvImportError("Import preview data is invalid.");
  const rows: z.infer<typeof storedRowSchema>[] = [];
  for (const row of value) {
    const parsed = storedRowSchema.safeParse(row);
    if (!parsed.success) throw new CsvImportError("Import preview data is invalid.");
    rows.push(parsed.data);
  }
  return rows;
}

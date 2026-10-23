import { describe, expect, it } from "vitest";
import { CsvImportError, parseCsvImport } from "@/lib/csv-import";

const categories = [{ id: `c${"a".repeat(24)}`, name: "Food & dining" }];

describe("CSV transaction parsing", () => {
  it("parses quoted descriptions and validates against owned categories", () => {
    const rows = parseCsvImport(
      'date,description,amount,type,category,external_id\r\n2026-10-04,"Cafe, corner",125.50,EXPENSE,Food & dining,bank-42\r\n',
      categories,
    );

    expect(rows).toEqual([{
      rowNumber: 2,
      data: {
        date: "2026-10-04T00:00:00.000Z",
        description: "Cafe, corner",
        amount: 125.5,
        type: "EXPENSE",
        categoryId: categories[0].id,
        externalId: "bank-42",
      },
      errors: [],
    }]);
  });

  it("reports invalid amounts, dates, types, and unowned categories by row", () => {
    const rows = parseCsvImport(
      "date,description,amount,type,category\n2026-02-30,Coffee,2.001,TRANSFER,Other",
      categories,
    );
    expect(rows[0].data).toBeNull();
    expect(rows[0].errors).toHaveLength(4);
    expect(rows[0].errors.join(" ")).toContain("YYYY-MM-DD");
    expect(rows[0].errors.join(" ")).toContain("two decimal places");
    expect(rows[0].errors.join(" ")).toContain("INCOME or EXPENSE");
    expect(rows[0].errors.join(" ")).toContain("existing categories");
  });

  it("rejects malformed CSV quoting and unsupported headers", () => {
    expect(() => parseCsvImport('date,description,amount,type,category\n2026-10-01,"Coffee,5,EXPENSE,Food', categories))
      .toThrow(CsvImportError);
    expect(() => parseCsvImport("date,description,amount,type\n2026-10-01,Coffee,5,EXPENSE", categories))
      .toThrow(/missing a required column/i);
    expect(() => parseCsvImport("date,description,amount,type,category,script\n", categories))
      .toThrow(/supported CSV headers/i);
  });

  it("rejects ambiguous category names rather than guessing", () => {
    const rows = parseCsvImport(
      "date,description,amount,type,category\n2026-10-01,Coffee,5,EXPENSE,food",
      [
        { id: categories[0].id, name: "Food" },
        { id: `c${"b".repeat(24)}`, name: "food" },
      ],
    );
    expect(rows[0].errors).toContain("Category name is ambiguous; choose a uniquely named category.");
  });
});

"use client";

import { useState, type ChangeEvent } from "react";

type ImportPreview = {
  batchId: string;
  status: "PREVIEWED" | "COMPLETED";
  totalRows: number;
  validRows: number;
  invalidRows: number;
  imported: number;
  skipped: number;
  failed: number;
  preview: {
    rowNumber: number;
    date: string;
    description: string;
    amount: number;
    type: string;
    categoryId: string;
    externalId: string | null;
  }[];
  errors: { rowNumber: number; errors: string[] }[];
  omittedPreviewRows: number;
  omittedErrorRows: number;
};

const maxFileBytes = 2 * 1024 * 1024;
const currency = new Intl.NumberFormat("en-IN", { style: "currency", currency: "INR" });

export default function TransactionImportPanel({ onImported }: { onImported: () => Promise<void> }) {
  const [file, setFile] = useState<File | null>(null);
  const [preview, setPreview] = useState<ImportPreview | null>(null);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [pending, setPending] = useState(false);

  function selectFile(event: ChangeEvent<HTMLInputElement>) {
    setError("");
    setNotice("");
    setPreview(null);
    const selected = event.target.files?.[0] ?? null;
    if (selected && (!selected.name.toLowerCase().endsWith(".csv") || selected.size > maxFileBytes)) {
      setFile(null);
      setError(selected.size > maxFileBytes ? "CSV files must be 2 MB or smaller." : "Choose a file with a .csv extension.");
      event.target.value = "";
      return;
    }
    setFile(selected);
  }

  async function createPreview() {
    if (!file) return;
    setPending(true);
    setError("");
    setNotice("");
    try {
      const response = await fetch("/api/imports/preview", {
        method: "POST",
        headers: { "Content-Type": "text/csv", "X-File-Name": file.name },
        body: file,
      });
      const body = await response.json();
      if (!response.ok) throw new Error(body.error ?? "Unable to preview this CSV.");
      setPreview(body as ImportPreview);
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Unable to preview this CSV.");
    } finally {
      setPending(false);
    }
  }

  async function importRows() {
    if (!preview || preview.status === "COMPLETED") return;
    setPending(true);
    setError("");
    try {
      const response = await fetch("/api/imports", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ batchId: preview.batchId }),
      });
      const body = await response.json();
      if (!response.ok) throw new Error(body.error ?? "Unable to import these transactions.");
      setPreview({ ...preview, status: "COMPLETED", ...body });
      setNotice(`Import complete: ${body.imported} imported, ${body.skipped} skipped, ${body.failed} failed.`);
      if (body.imported > 0) await onImported();
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Unable to import these transactions.");
    } finally {
      setPending(false);
    }
  }

  return (
    <section className="panel phase-five-panel" id="imports" aria-labelledby="import-title">
      <div className="panel-heading">
        <div>
          <span className="eyebrow">BRING YOUR HISTORY</span>
          <h2 id="import-title">Import transactions</h2>
        </div>
        <span className="import-size-note">CSV · up to 2 MB</span>
      </div>
      <p className="phase-five-copy">
        Required columns: <code>date, description, amount, type, category</code>. Dates use YYYY-MM-DD,
        types are INCOME or EXPENSE, and category names must match your categories. Optional <code>external_id</code>
        skips records already imported with that ID. Re-uploading the same file is safe.
      </p>
      <div className="import-controls">
        <label className="file-picker">Choose CSV<input type="file" accept=".csv,text/csv" onChange={selectFile} /></label>
        <span className="selected-file">{file?.name ?? "No file selected"}</span>
        <button className="primary-action" disabled={!file || pending} onClick={() => void createPreview()} type="button">
          {pending && !preview ? "Checking…" : "Preview"}
        </button>
      </div>
      {error && <p className="phase-five-error" role="alert">{error}</p>}
      {notice && <p className="phase-five-success" role="status">{notice}</p>}

      {preview && (
        <div className="import-preview">
          <div className="import-summary" role="status">
            <strong>{preview.totalRows} rows</strong>
            <span>{preview.validRows} valid</span>
            <span>{preview.invalidRows} invalid</span>
            {preview.status === "COMPLETED" && <span>{preview.imported} imported · {preview.skipped} skipped · {preview.failed} failed</span>}
          </div>
          {preview.preview.length > 0 && (
            <div className="phase-five-table-wrap">
              <table className="phase-five-table">
                <thead><tr><th>ROW</th><th>DATE</th><th>DESCRIPTION</th><th>TYPE</th><th>AMOUNT</th></tr></thead>
                <tbody>{preview.preview.map((row) => (
                  <tr key={row.rowNumber}>
                    <td>{row.rowNumber}</td><td>{row.date.slice(0, 10)}</td><td>{row.description}</td>
                    <td>{row.type}</td><td>{currency.format(row.amount)}</td>
                  </tr>
                ))}</tbody>
              </table>
              {preview.omittedPreviewRows > 0 && <p className="phase-five-copy">Showing 20 of {preview.validRows} valid rows.</p>}
            </div>
          )}
          {preview.errors.length > 0 && (
            <div className="import-row-errors">
              <strong>Rows to review</strong>
              <ul>{preview.errors.map((row) => (
                <li key={row.rowNumber}><b>Row {row.rowNumber}:</b> {row.errors.join(" ")}</li>
              ))}</ul>
              {preview.omittedErrorRows > 0 && <p className="phase-five-copy">Showing the first 100 invalid rows.</p>}
            </div>
          )}
          {preview.status === "PREVIEWED" && (
            <button className="primary-action" disabled={pending} onClick={() => void importRows()} type="button">
              {pending ? "Importing…" : preview.validRows ? `Import ${preview.validRows} valid rows` : "Finalize invalid rows"}
            </button>
          )}
          {preview.status === "COMPLETED" && <p className="phase-five-success">This file has already been finalized. Retrying it will not add duplicate rows.</p>}
        </div>
      )}
    </section>
  );
}

"use client";

import { useCallback, useEffect, useState, type FormEvent } from "react";
import type { DashboardAnalytics } from "@/lib/analytics";

type Category = DashboardAnalytics["categoryOptions"][number];
type RecurringRule = {
  id: string;
  description: string;
  amount: number;
  categoryId: string;
  frequency: "WEEKLY" | "MONTHLY" | "YEARLY";
  startDate: string;
  nextDueDate: string;
  endDate: string | null;
  isActive: boolean;
  category: { id: string; name: string; color: string };
};

const currency = new Intl.NumberFormat("en-IN", { style: "currency", currency: "INR" });
const today = new Date().toISOString().slice(0, 10);

export default function RecurringExpensesPanel({ categories }: { categories: Category[] }) {
  const [rules, setRules] = useState<RecurringRule[]>([]);
  const [loading, setLoading] = useState(true);
  const [pendingId, setPendingId] = useState("");
  const [error, setError] = useState("");
  const [formError, setFormError] = useState("");
  const [notice, setNotice] = useState("");
  const [editor, setEditor] = useState<RecurringRule | "new" | null>(null);

  const loadRules = useCallback(async () => {
    try {
      const response = await fetch("/api/recurring-expenses");
      const body = await response.json();
      if (!response.ok) throw new Error(body.error ?? "Unable to load recurring expenses.");
      setRules(body.rules as RecurringRule[]);
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Unable to load recurring expenses.");
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    let cancelled = false;
    fetch("/api/recurring-expenses")
      .then(async (response) => {
        const body = await response.json();
        if (!response.ok) throw new Error(body.error ?? "Unable to load recurring expenses.");
        return body.rules as RecurringRule[];
      })
      .then((nextRules) => {
        if (!cancelled) setRules(nextRules);
      })
      .catch((caught: unknown) => {
        if (!cancelled) setError(caught instanceof Error ? caught.message : "Unable to load recurring expenses.");
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });
    return () => { cancelled = true; };
  }, []);

  async function updateRule(rule: RecurringRule, payload: Record<string, unknown>, success: string) {
    setPendingId(rule.id);
    setError("");
    setNotice("");
    try {
      const response = await fetch(`/api/recurring-expenses/${rule.id}`, {
        method: "PATCH",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(payload),
      });
      const body = await response.json();
      if (!response.ok) throw new Error(body.error ?? "Unable to update this rule.");
      setNotice(success);
      await loadRules();
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Unable to update this rule.");
    } finally {
      setPendingId("");
    }
  }

  async function deleteRule(rule: RecurringRule) {
    if (!window.confirm(`Delete the recurring rule for ${rule.description}?`)) return;
    setPendingId(rule.id);
    setError("");
    try {
      const response = await fetch(`/api/recurring-expenses/${rule.id}`, { method: "DELETE" });
      const body = await response.json();
      if (!response.ok) throw new Error(body.error ?? "Unable to delete this rule.");
      setNotice("Recurring rule deleted.");
      await loadRules();
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Unable to delete this rule.");
    } finally {
      setPendingId("");
    }
  }

  async function advanceRule(rule: RecurringRule) {
    setPendingId(rule.id);
    setError("");
    setNotice("");
    try {
      const response = await fetch(`/api/recurring-expenses/${rule.id}/advance`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ expectedNextDueDate: rule.nextDueDate }),
      });
      const body = await response.json();
      if (!response.ok) throw new Error(body.error ?? "Unable to advance this due date.");
      setNotice(body.isActive ? `Next due date: ${body.nextDueDate}.` : "Final due date recorded; this rule is now paused.");
      await loadRules();
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Unable to advance this due date.");
    } finally {
      setPendingId("");
    }
  }

  async function saveRule(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!editor) return;
    const form = new FormData(event.currentTarget);
    const body = {
      description: form.get("description"),
      amount: Number(form.get("amount")),
      categoryId: form.get("categoryId"),
      frequency: form.get("frequency"),
      startDate: form.get("startDate"),
      nextDueDate: form.get("nextDueDate"),
      ...(editor !== "new" ? { endDate: form.get("endDate") || null } : form.get("endDate") ? { endDate: form.get("endDate") } : {}),
    };
    const editing = editor !== "new";
    setPendingId("form");
    setError("");
    setFormError("");
    try {
      const response = await fetch(editing ? `/api/recurring-expenses/${editor.id}` : "/api/recurring-expenses", {
        method: editing ? "PATCH" : "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body),
      });
      const result = await response.json();
      if (!response.ok) throw new Error(result.error ?? "Unable to save this rule.");
      setEditor(null);
      setNotice(editing ? "Recurring rule updated." : "Recurring rule created.");
      await loadRules();
    } catch (caught) {
      setFormError(caught instanceof Error ? caught.message : "Unable to save this rule.");
    } finally {
      setPendingId("");
    }
  }

  return (
    <section className="panel phase-five-panel" id="recurring-expenses" aria-labelledby="recurring-title">
      <div className="panel-heading">
        <div><span className="eyebrow">PLAN AHEAD</span><h2 id="recurring-title">Recurring expenses</h2></div>
        <button className="text-link" onClick={() => { setFormError(""); setEditor("new"); }} type="button">+ Add rule</button>
      </div>
      <p className="phase-five-copy">
        Rules track due dates only. No transactions are generated automatically; advance a due date when you have reviewed it.
      </p>
      {error && <p className="phase-five-error" role="alert">{error} <button className="text-link" onClick={() => void loadRules()} type="button">Try again</button></p>}
      {notice && <p className="phase-five-success" role="status">{notice}</p>}
      {loading ? <p className="empty-copy">Loading recurring expenses…</p> : rules.length === 0
        ? <p className="empty-copy">No recurring expense rules yet.</p>
        : <div className="recurring-list">{rules.map((rule) => (
          <article className={`recurring-rule${rule.isActive ? "" : " paused"}`} key={rule.id}>
            <div className="recurring-rule-copy">
              <span className="recurring-category"><i style={{ backgroundColor: rule.category.color }} />{rule.category.name}</span>
              <strong>{rule.description}</strong>
              <span>{currency.format(rule.amount)} · {rule.frequency.toLowerCase()} · next due {rule.nextDueDate}</span>
              {rule.endDate && <small>Ends {rule.endDate}</small>}
            </div>
            <span className={`recurring-status${rule.isActive ? " active" : ""}`}>{rule.isActive ? "Active" : "Paused"}</span>
            <div className="recurring-actions">
              <button className="text-link" disabled={pendingId === rule.id} onClick={() => { setFormError(""); setEditor(rule); }} type="button">Edit</button>
              <button className="text-link" disabled={pendingId === rule.id} onClick={() => void updateRule(rule, { isActive: !rule.isActive }, rule.isActive ? "Rule paused." : "Rule resumed.")} type="button">
                {rule.isActive ? "Pause" : "Resume"}
              </button>
              {rule.isActive && <button className="text-link" disabled={pendingId === rule.id} onClick={() => void advanceRule(rule)} type="button">Advance due</button>}
              <button className="text-link recurring-delete" disabled={pendingId === rule.id} onClick={() => void deleteRule(rule)} type="button">Delete</button>
            </div>
          </article>
        ))}</div>}

      {editor && (
        <div className="modal-backdrop" role="presentation" onMouseDown={(event) => {
          if (event.target === event.currentTarget) setEditor(null);
        }}>
          <section className="editor-modal" role="dialog" aria-modal="true" aria-labelledby="recurring-editor-title">
            <div className="editor-heading">
              <div><span className="eyebrow">RECURRING SCHEDULE</span><h2 id="recurring-editor-title">{editor === "new" ? "Add recurring expense" : "Edit recurring expense"}</h2></div>
              <button className="subtle-icon" aria-label="Close" onClick={() => { setFormError(""); setEditor(null); }} type="button">×</button>
            </div>
            <form className="editor-form" onSubmit={(event) => void saveRule(event)}>
              <label>Description<input name="description" required maxLength={120} defaultValue={editor === "new" ? "" : editor.description} /></label>
              <label>Amount (₹)<input name="amount" type="number" min="0.01" max="9999999999.99" step="0.01" required defaultValue={editor === "new" ? "" : editor.amount} /></label>
              <label>Category<select name="categoryId" required defaultValue={editor === "new" ? categories[0]?.id ?? "" : editor.categoryId}>{categories.map((category) => <option key={category.id} value={category.id}>{category.name}</option>)}</select></label>
              <label>Frequency<select name="frequency" defaultValue={editor === "new" ? "MONTHLY" : editor.frequency}><option value="WEEKLY">Weekly</option><option value="MONTHLY">Monthly</option><option value="YEARLY">Yearly</option></select></label>
              <label>Start date<input name="startDate" type="date" required defaultValue={editor === "new" ? today : editor.startDate} /></label>
              <label>Next due date<input name="nextDueDate" type="date" required defaultValue={editor === "new" ? today : editor.nextDueDate} /></label>
              <label>End date (optional)<input name="endDate" type="date" defaultValue={editor === "new" ? "" : editor.endDate ?? ""} /></label>
              {formError && <p className="phase-five-error" role="alert">{formError}</p>}
              {pendingId === "form" && <p className="phase-five-copy" role="status">Saving…</p>}
              <div className="editor-actions">
                <button className="editor-cancel" onClick={() => { setFormError(""); setEditor(null); }} type="button">Cancel</button>
                <button className="auth-submit" disabled={pendingId === "form" || categories.length === 0} type="submit">Save rule</button>
              </div>
            </form>
          </section>
        </div>
      )}
    </section>
  );
}

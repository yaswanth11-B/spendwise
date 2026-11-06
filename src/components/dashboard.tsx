"use client";

import { useCallback, useRef, useState, type FormEvent, type ReactNode } from "react";
import { signOut } from "next-auth/react";
import {
  Area,
  AreaChart,
  CartesianGrid,
  Cell,
  Pie,
  PieChart,
  ResponsiveContainer,
  Tooltip,
  XAxis,
  YAxis,
} from "recharts";
import type { DashboardAnalytics, DashboardInsight } from "@/lib/analytics";
import RecurringExpensesPanel from "@/components/recurring-expenses-panel";
import TransactionImportPanel from "@/components/transaction-import-panel";
import AiAnalystPanel from "@/components/ai-analyst-panel";

type IconName =
  | "activity"
  | "arrow-down"
  | "arrow-up"
  | "arrow-up-right"
  | "bell"
  | "briefcase"
  | "calendar"
  | "chevron-down"
  | "chevron-right"
  | "credit-card"
  | "dashboard"
  | "food"
  | "help"
  | "menu"
  | "more"
  | "logout"
  | "play"
  | "plus"
  | "search"
  | "settings"
  | "shopping"
  | "sparkles"
  | "transport";

const iconShapes: Record<IconName, ReactNode> = {
  activity: <><path d="M3 12h4l3-8 4 16 3-8h4" /></>,
  "arrow-down": <><path d="M12 5v14" /><path d="m19 12-7 7-7-7" /></>,
  "arrow-up": <><path d="M12 19V5" /><path d="m5 12 7-7 7 7" /></>,
  "arrow-up-right": <><path d="M7 17 17 7" /><path d="M8 7h9v9" /></>,
  bell: <><path d="M18 8a6 6 0 0 0-12 0c0 7-3 7-3 9h18c0-2-3-2-3-9" /><path d="M10 21h4" /></>,
  briefcase: <><rect x="3" y="7" width="18" height="14" rx="2" /><path d="M8 7V5a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2M3 12h18M10 12v2h4v-2" /></>,
  calendar: <><rect x="3" y="5" width="18" height="16" rx="2" /><path d="M16 3v4M8 3v4M3 10h18" /></>,
  "chevron-down": <><path d="m6 9 6 6 6-6" /></>,
  "chevron-right": <><path d="m9 18 6-6-6-6" /></>,
  "credit-card": <><rect x="2" y="5" width="20" height="14" rx="2" /><path d="M2 10h20M6 15h3" /></>,
  dashboard: <><rect x="3" y="3" width="8" height="8" rx="2" /><rect x="13" y="3" width="8" height="5" rx="2" /><rect x="13" y="10" width="8" height="11" rx="2" /><rect x="3" y="13" width="8" height="8" rx="2" /></>,
  food: <><path d="M7 3v7M4 3v4a3 3 0 0 0 6 0V3M7 10v11M17 3v18M17 3a4 4 0 0 0-4 4v5h4" /></>,
  help: <><circle cx="12" cy="12" r="9" /><path d="M9.6 9a2.5 2.5 0 1 1 4.3 1.8c-1.2 1.1-1.9 1.4-1.9 3M12 17h.01" /></>,
  menu: <><path d="M4 6h16M4 12h16M4 18h16" /></>,
  more: <><circle cx="5" cy="12" r="1" /><circle cx="12" cy="12" r="1" /><circle cx="19" cy="12" r="1" /></>,
  logout: <><path d="M10 17l5-5-5-5M15 12H3" /><path d="M12 3h6a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2h-6" /></>,
  play: <><path d="m9 6 10 6-10 6z" /></>,
  plus: <><path d="M12 5v14M5 12h14" /></>,
  search: <><circle cx="11" cy="11" r="7" /><path d="m20 20-4-4" /></>,
  settings: <><circle cx="12" cy="12" r="3" /><path d="m19.4 15 .1.1 1.4 1.1-1.4 2.4-1.7-.6a8 8 0 0 1-1.7 1l-.3 1.8h-2.8l-.3-1.8a8 8 0 0 1-1.7-1l-1.7.6-1.4-2.4 1.4-1.1a7 7 0 0 1 0-2l-1.4-1.1 1.4-2.4 1.7.6a8 8 0 0 1 1.7-1l.3-1.8h2.8l.3 1.8a8 8 0 0 1 1.7 1l1.7-.6 1.4 2.4-1.4 1.1a7 7 0 0 1 0 2Z" transform="translate(-1 -1)" /></>,
  shopping: <><path d="M5 8h14l1 13H4L5 8Z" /><path d="M9 9V6a3 3 0 0 1 6 0v3" /></>,
  sparkles: <><path d="m12 3 1.9 5.8L20 11l-6.1 2.2L12 19l-1.9-5.8L4 11l6.1-2.2L12 3Z" /><path d="m19 14 1.2 2.8L23 18l-2.8 1.2L19 22l-1.2-2.8L15 18l2.8-1.2L19 14Z" /></>,
  transport: <><path d="M5 17h14l1-6-2-6H6l-2 6 1 6Z" /><path d="M5 11h14M7 17v2M17 17v2M7 14h.01M17 14h.01" /></>,
};

function Icon({
  name,
  size = 18,
  strokeWidth = 1.8,
}: {
  name: IconName;
  size?: number;
  strokeWidth?: number;
}) {
  return (
    <svg
      aria-hidden="true"
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={strokeWidth}
      strokeLinecap="round"
      strokeLinejoin="round"
    >
      {iconShapes[name]}
    </svg>
  );
}

const currency = new Intl.NumberFormat("en-IN", {
  style: "currency",
  currency: "INR",
  maximumFractionDigits: 2,
});

function formatCurrency(amount: number) {
  return currency.format(amount);
}

function Sidebar({ userName }: { userName: string }) {
  const primaryLinks: { label: string; href: string; icon: IconName }[] = [
    { label: "Overview", href: "#overview", icon: "dashboard" },
    { label: "Transactions", href: "#transactions", icon: "credit-card" },
    { label: "Budgets", href: "#budgets", icon: "activity" },
    { label: "Imports", href: "#imports", icon: "credit-card" },
    { label: "Recurring", href: "#recurring-expenses", icon: "calendar" },
    { label: "AI Analyst", href: "#ai-analyst", icon: "sparkles" },
    { label: "Insights", href: "#insights", icon: "sparkles" },
  ];

  return (
    <aside className="sidebar">
      <a className="brand" href="#overview" aria-label="Spendwise home">
        <span className="brand-mark"><Icon name="activity" size={19} strokeWidth={2.2} /></span>
        <span>spendwise<span className="brand-period">.</span></span>
      </a>

      <div className="nav-label">WORKSPACE</div>
      <nav className="primary-nav" aria-label="Main navigation">
        {primaryLinks.map((link, index) => (
          <a
            className={`nav-link${index === 0 ? " active" : ""}`}
            href={link.href}
            key={link.label}
            aria-current={index === 0 ? "page" : undefined}
          >
            <Icon name={link.icon} size={18} />
            <span>{link.label}</span>
            {link.label === "Insights" && <span className="nav-new">NEW</span>}
          </a>
        ))}
      </nav>

      <div className="sidebar-spacer" />

      <div className="sidebar-promo">
        <span className="promo-spark"><Icon name="sparkles" size={17} /></span>
        <strong>Your money, in focus.</strong>
        <p>Small steps today make a more confident tomorrow.</p>
        <a href="#insights">Explore insights <Icon name="arrow-up-right" size={14} /></a>
      </div>

      <nav className="secondary-nav" aria-label="Support and settings">
        <a className="nav-link" href="#help"><Icon name="help" size={18} /><span>Help & support</span></a>
        <a className="nav-link" href="#settings"><Icon name="settings" size={18} /><span>Settings</span></a>
      </nav>

      <div className="profile">
        <div className="profile-avatar">{userName.slice(0, 2).toUpperCase()}</div>
        <div className="profile-copy"><strong>{userName}</strong><span>Personal account</span></div>
        <Icon name="more" size={18} />
      </div>
    </aside>
  );
}

function Topbar({ userName }: { userName: string }) {
  return (
    <header className="topbar">
      <div className="breadcrumb"><span>Workspace</span><Icon name="chevron-right" size={14} /><strong>Overview</strong></div>
      <div className="topbar-actions">
        <button className="icon-button search-button" aria-label="Search">
          <Icon name="search" size={18} />
        </button>
        <button className="icon-button notification-button" aria-label="Notifications">
          <Icon name="bell" size={18} /><span className="notification-dot" />
        </button>
        <button className="icon-button" aria-label="Sign out" onClick={() => void signOut({ redirectTo: "/login" })} type="button">
          <Icon name="logout" size={17} />
        </button>
        <div className="topbar-avatar" aria-label={userName}>{userName.slice(0, 2).toUpperCase()}</div>
      </div>
    </header>
  );
}

function StatCard({
  label,
  value,
  changeLabel,
  icon,
  tone,
}: {
  label: string;
  value: string;
  changeLabel: string;
  icon: IconName;
  tone: string;
}) {
  return (
    <article className="stat-card">
      <div className="stat-card-top">
        <span className={`stat-icon ${tone}`}><Icon name={icon} size={18} /></span>
      </div>
      <p className="stat-label">{label}</p>
      <strong className="stat-amount">{value}</strong>
      <div className="stat-foot">
        <span className="stat-comparison">{changeLabel}</span>
      </div>
    </article>
  );
}

function CashFlowChart({
  data,
  month,
}: {
  data: DashboardAnalytics["trend"];
  month: string;
}) {
  const [range, setRange] = useState<"3M" | "6M" | "1Y">("6M");
  const visibleData = data.slice(range === "3M" ? -3 : range === "6M" ? -6 : 0);
  const firstMonth = visibleData[0]?.month;
  const periodLabel = firstMonth
    ? `${new Date(`${firstMonth}-01T00:00:00.000Z`).toLocaleString("en-IN", { month: "short", timeZone: "UTC" })} – ${new Date(`${month}-01T00:00:00.000Z`).toLocaleString("en-IN", { month: "short", year: "numeric", timeZone: "UTC" })}`
    : month;

  return (
    <section className="panel cashflow-panel" aria-labelledby="cashflow-title">
      <div className="panel-heading">
        <div>
          <span className="eyebrow">YOUR MONEY, OVER TIME</span>
          <h2 id="cashflow-title">Cash flow</h2>
          <p className="panel-caption">Income vs. expenses</p>
        </div>
        <div className="range-picker" aria-label="Cash flow date range">
          {(["3M", "6M", "1Y"] as const).map((option) => (
            <button
              className={range === option ? "selected" : ""}
              key={option}
              onClick={() => setRange(option)}
              aria-pressed={range === option}
            >
              {option}
            </button>
          ))}
        </div>
      </div>
      <div className="chart-legend">
        <span><i className="legend-dot income-dot" />Income</span>
        <span><i className="legend-dot expenses-dot" />Expenses</span>
        <span className="chart-period"><Icon name="calendar" size={14} /> {periodLabel}</span>
      </div>
      <div className="cashflow-chart" role="img" aria-label={`Cash flow chart showing income and expenses over the last ${range}`}>
        <ResponsiveContainer width="100%" height="100%">
          <AreaChart data={visibleData} margin={{ top: 10, right: 8, left: -17, bottom: 0 }}>
            <defs>
              <linearGradient id="incomeFill" x1="0" y1="0" x2="0" y2="1">
                <stop offset="0%" stopColor="#286c56" stopOpacity={0.18} />
                <stop offset="95%" stopColor="#286c56" stopOpacity={0.01} />
              </linearGradient>
              <linearGradient id="expenseFill" x1="0" y1="0" x2="0" y2="1">
                <stop offset="0%" stopColor="#dfa176" stopOpacity={0.15} />
                <stop offset="95%" stopColor="#dfa176" stopOpacity={0.01} />
              </linearGradient>
            </defs>
            <CartesianGrid vertical={false} stroke="#edf0ec" strokeDasharray="3 5" />
            <XAxis dataKey="month" axisLine={false} tickLine={false} tick={{ fill: "#98a19a", fontSize: 11 }} dy={10} tickFormatter={(value: string) => new Date(`${value}-01T00:00:00.000Z`).toLocaleString("en-IN", { month: "short", timeZone: "UTC" })} />
            <YAxis
              axisLine={false}
              tickLine={false}
              tick={{ fill: "#98a19a", fontSize: 11 }}
              tickFormatter={(value: number) => `₹${value / 1000}k`}
              ticks={[0, 50000, 100000, 150000, 200000]}
            />
            <Tooltip
              cursor={{ stroke: "#cbd4cc", strokeDasharray: "4 4" }}
              contentStyle={{ border: "1px solid #e7ebe6", borderRadius: 12, boxShadow: "0 8px 24px #23362912", fontSize: 12 }}
              formatter={(value) => [formatCurrency(Number(value)), ""]}
              labelStyle={{ color: "#667168", fontWeight: 600, marginBottom: 4 }}
            />
            <Area type="monotone" dataKey="income" name="Income" stroke="#286c56" strokeWidth={2.5} fill="url(#incomeFill)" activeDot={{ r: 4, strokeWidth: 0 }} />
            <Area type="monotone" dataKey="expenses" name="Expenses" stroke="#dfa176" strokeWidth={2.5} fill="url(#expenseFill)" activeDot={{ r: 4, strokeWidth: 0 }} />
          </AreaChart>
        </ResponsiveContainer>
      </div>
    </section>
  );
}

function SpendingBreakdown({ categories, month }: {
  categories: DashboardAnalytics["categories"];
  month: string;
}) {
  const total = categories.reduce((sum, item) => sum + item.value, 0);

  return (
    <section className="panel breakdown-panel" aria-labelledby="breakdown-title">
      <div className="panel-heading compact-heading">
        <div>
          <span className="eyebrow">{month}</span>
          <h2 id="breakdown-title">Where it goes</h2>
        </div>
        <span className="eyebrow">EXPENSES</span>
      </div>
      <div className="donut-wrap">
        <div className="donut-chart" role="img" aria-label={`Spending breakdown totaling ${formatCurrency(total)}`}>
          <ResponsiveContainer width="100%" height="100%">
            <PieChart>
              <Pie data={categories} dataKey="value" nameKey="name" innerRadius="72%" outerRadius="94%" paddingAngle={3} stroke="none" cornerRadius={5}>
                {categories.map((category) => <Cell key={category.id ?? category.name} fill={category.color} />)}
              </Pie>
              <Tooltip formatter={(value) => formatCurrency(Number(value))} contentStyle={{ border: "1px solid #e7ebe6", borderRadius: 12, fontSize: 12 }} />
            </PieChart>
          </ResponsiveContainer>
          <div className="donut-center"><span>Total spent</span><strong>{formatCurrency(total)}</strong></div>
        </div>
      </div>
      <div className="category-list">
        {categories.length ? categories.map((category) => (
          <div className="category-row" key={category.id ?? category.name}>
            <span className="category-name"><i style={{ backgroundColor: category.color }} />{category.name}</span>
            <strong>{formatCurrency(category.value)}</strong>
          </div>
        )) : <p className="empty-copy">No expenses recorded for this month yet.</p>}
      </div>
    </section>
  );
}

type DashboardBudget = DashboardAnalytics["budgets"][number];
type DashboardCategory = DashboardAnalytics["categoryOptions"][number];
type DashboardTransaction = DashboardAnalytics["transactions"][number];

function BudgetProgress({
  budgets,
  onEdit,
  onAdd,
  onAddCategory,
}: {
  budgets: DashboardAnalytics["budgets"];
  onEdit: (budget: DashboardBudget) => void;
  onAdd: () => void;
  onAddCategory: () => void;
}) {
  return (
    <section className="panel budgets-panel" id="budgets" aria-labelledby="budgets-title">
      <div className="panel-heading">
        <div>
          <span className="eyebrow">STAY ON TRACK</span>
          <h2 id="budgets-title">Monthly budgets</h2>
        </div>
        <div className="budget-actions">
          <button className="text-link" onClick={onAddCategory} type="button">Add category</button>
          <button className="text-link" onClick={onAdd} type="button">+ Budget</button>
        </div>
      </div>
      <div className="budget-list">
        {budgets.length ? budgets.map((budget) => {
          const percentage = budget.percentage;
          const exceeded = percentage >= 100;
          return (
            <button className={`budget-item${exceeded ? " exceeded" : ""}`} key={budget.id} onClick={() => onEdit(budget)} type="button">
              <div className="budget-item-heading">
                <span className="budget-category">
                  <i style={{ color: budget.color }}><Icon name="food" size={17} /></i>
                  <strong>{budget.category}</strong>
                </span>
                <span className="budget-amount"><strong>{formatCurrency(budget.spent)}</strong><span> / {formatCurrency(budget.limit)}</span></span>
              </div>
              <div className="progress-track" role="progressbar" aria-label={`${budget.category} budget used`} aria-valuenow={Math.min(Math.round(percentage), 100)} aria-valuemin={0} aria-valuemax={100}>
                <span style={{ width: `${Math.min(percentage, 100)}%`, backgroundColor: budget.color }} />
              </div>
              <div className="budget-foot">
                <span>{exceeded ? "Over budget" : percentage >= 80 ? "Near limit" : `${Math.round(percentage)}% used`}</span>
                <span>{formatCurrency(budget.remaining)} remaining</span>
              </div>
            </button>
          );
        }) : <div className="empty-copy">No budgets for this month yet. Add a category budget to start tracking.</div>}
      </div>
    </section>
  );
}

function TransactionRow({
  transaction,
  onEdit,
  onDelete,
}: {
  transaction: DashboardTransaction;
  onEdit: (transaction: DashboardTransaction) => void;
  onDelete: (transaction: DashboardTransaction) => void;
}) {
  const isIncome = transaction.type === "INCOME";
  const date = new Intl.DateTimeFormat("en-IN", {
    day: "numeric",
    month: "short",
    year: "numeric",
    timeZone: "UTC",
  }).format(new Date(transaction.date));
  return (
    <tr>
      <td>
        <div className="merchant-cell">
          <span className="merchant-mark" style={{ backgroundColor: `${transaction.color}22`, color: transaction.color }}>{transaction.merchant.slice(0, 2).toUpperCase()}</span>
          <span className="merchant-copy"><strong>{transaction.merchant}</strong><span>{transaction.category} · {isIncome ? "Income" : "Expense"}</span></span>
        </div>
      </td>
      <td className="transaction-date">{date}</td>
      <td><span className={`status-badge ${isIncome ? "completed" : "pending"}`}><i />{isIncome ? "Income" : "Expense"}</span></td>
      <td className={`transaction-amount ${isIncome ? "positive" : ""}`}>{isIncome ? "+" : "−"}{formatCurrency(transaction.amount)}</td>
      <td className="transaction-actions">
        <button className="subtle-icon" aria-label={`Edit ${transaction.merchant}`} onClick={() => onEdit(transaction)} type="button"><Icon name="settings" size={15} /></button>
        <button className="subtle-icon" aria-label={`Delete ${transaction.merchant}`} onClick={() => onDelete(transaction)} type="button"><Icon name="more" size={17} /></button>
      </td>
    </tr>
  );
}

function RecentTransactions({
  transactions,
  onEdit,
  onDelete,
  onAdd,
  loading,
}: {
  transactions: DashboardAnalytics["transactions"];
  onEdit: (transaction: DashboardTransaction) => void;
  onDelete: (transaction: DashboardTransaction) => void;
  onAdd: () => void;
  loading: boolean;
}) {
  return (
    <section className="panel transactions-panel" id="transactions" aria-labelledby="transactions-title">
      <div className="panel-heading">
        <div>
          <span className="eyebrow">THE LATEST</span>
          <h2 id="transactions-title">Recent transactions</h2>
        </div>
        <button className="text-link" onClick={onAdd} type="button">+ Add transaction</button>
      </div>
      {loading ? <p className="empty-copy" role="status">Loading transactions…</p> : transactions.length === 0 ? (
        <p className="empty-copy">No transactions yet. Add one to see your activity here.</p>
      ) : <div className="table-wrap">
        <table>
          <thead><tr><th>MERCHANT</th><th>DATE</th><th>TYPE</th><th>AMOUNT</th><th><span className="sr-only">Actions</span></th></tr></thead>
          <tbody>{transactions.map((transaction) => <TransactionRow transaction={transaction} key={transaction.id} onEdit={onEdit} onDelete={onDelete} />)}</tbody>
        </table>
      </div>}
    </section>
  );
}

function TransactionEditor({
  transaction,
  categories,
  month,
  onClose,
  onSaved,
}: {
  transaction: DashboardTransaction | null;
  categories: DashboardCategory[];
  month: string;
  onClose: () => void;
  onSaved: () => Promise<void>;
}) {
  const [error, setError] = useState("");
  const [pending, setPending] = useState(false);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError("");
    setPending(true);
    const formData = new FormData(event.currentTarget);
    const date = String(formData.get("date"));
    const payload = {
      merchant: String(formData.get("merchant")),
      amount: Number(formData.get("amount")),
      type: String(formData.get("type")),
      date: new Date(`${date}T00:00:00.000Z`).toISOString(),
      categoryId: String(formData.get("categoryId")) || undefined,
    };
    try {
      const response = await fetch(
        transaction ? `/api/transactions/${transaction.id}` : "/api/transactions",
        {
          method: transaction ? "PATCH" : "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify(payload),
        },
      );
      if (!response.ok) {
        const body = await response.json().catch(() => null);
        setError(body?.error ?? "Unable to save this transaction.");
        setPending(false);
        return;
      }
      await onSaved();
    } catch {
      setError("Unable to save this transaction. Please try again.");
      setPending(false);
    }
  }

  return (
    <div className="modal-backdrop" role="presentation" onMouseDown={(event) => {
      if (event.target === event.currentTarget) onClose();
    }}>
      <section className="editor-modal" role="dialog" aria-modal="true" aria-labelledby="transaction-editor-title">
        <div className="editor-heading">
          <div><span className="eyebrow">TRANSACTION</span><h2 id="transaction-editor-title">{transaction ? "Edit transaction" : "Add transaction"}</h2></div>
          <button className="subtle-icon" aria-label="Close" onClick={onClose} type="button">×</button>
        </div>
        <form className="editor-form" onSubmit={submit}>
          <label>Merchant<input name="merchant" maxLength={120} required defaultValue={transaction?.merchant ?? ""} /></label>
          <label>Amount (₹)<input name="amount" type="number" inputMode="decimal" min="0.01" step="0.01" max="9999999999.99" required defaultValue={transaction?.amount ?? ""} /></label>
          <label>Type<select name="type" defaultValue={transaction?.type ?? "EXPENSE"}><option value="EXPENSE">Expense</option><option value="INCOME">Income</option></select></label>
          <label>Category<select name="categoryId" defaultValue={transaction ? (categories.find((category) => category.name === transaction.category)?.id ?? "") : ""}><option value="">Uncategorized</option>{categories.map((category) => <option key={category.id} value={category.id}>{category.name}</option>)}</select></label>
          <label>Date<input name="date" type="date" required defaultValue={transaction?.date.slice(0, 10) ?? `${month}-01`} /></label>
          {error && <p className="editor-error" role="alert">{error}</p>}
          <div className="editor-actions">
            <button className="editor-cancel" onClick={onClose} type="button">Cancel</button>
            <button className="auth-submit" disabled={pending} type="submit">{pending ? "Saving…" : transaction ? "Save changes" : "Add transaction"}</button>
          </div>
        </form>
      </section>
    </div>
  );
}

function BudgetEditor({
  budget,
  categories,
  month,
  onClose,
  onSaved,
}: {
  budget: DashboardBudget | null;
  categories: DashboardCategory[];
  month: string;
  onClose: () => void;
  onSaved: (savedMonth: string) => Promise<void>;
}) {
  const [error, setError] = useState("");
  const [pending, setPending] = useState(false);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError("");
    setPending(true);
    const formData = new FormData(event.currentTarget);
    try {
      const response = await fetch(budget ? `/api/budgets/${budget.id}` : "/api/budgets", {
        method: budget ? "PATCH" : "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          categoryId: formData.get("categoryId"),
          month: formData.get("month"),
          limit: Number(formData.get("limit")),
        }),
      });
      if (!response.ok) {
        const body = await response.json().catch(() => null);
        setError(body?.error ?? "Unable to save this budget.");
        setPending(false);
        return;
      }
      await onSaved(String(formData.get("month")));
    } catch {
      setError("Unable to save this budget. Please try again.");
      setPending(false);
    }
  }

  return (
    <div className="modal-backdrop" role="presentation" onMouseDown={(event) => {
      if (event.target === event.currentTarget) onClose();
    }}>
      <section className="editor-modal" role="dialog" aria-modal="true" aria-labelledby="budget-editor-title">
        <div className="editor-heading">
          <div><span className="eyebrow">MONTHLY PLAN</span><h2 id="budget-editor-title">{budget ? "Update budget" : "Create a budget"}</h2></div>
          <button className="subtle-icon" aria-label="Close" onClick={onClose} type="button">×</button>
        </div>
        <form className="editor-form" onSubmit={submit}>
          <label>Category<select name="categoryId" required defaultValue={budget?.categoryId ?? categories[0]?.id ?? ""}>{categories.map((category) => <option key={category.id} value={category.id}>{category.name}</option>)}</select></label>
          <label>Month<input name="month" type="month" required defaultValue={month} /></label>
          <label>Monthly limit (₹)<input name="limit" type="number" inputMode="decimal" min="0.01" step="0.01" max="9999999999.99" required defaultValue={budget?.limit ?? ""} /></label>
          {error && <p className="editor-error" role="alert">{error}</p>}
          <div className="editor-actions">
            <button className="editor-cancel" onClick={onClose} type="button">Cancel</button>
            <button className="auth-submit" disabled={pending || categories.length === 0} type="submit">{pending ? "Saving…" : "Save budget"}</button>
          </div>
        </form>
      </section>
    </div>
  );
}

function CategoryEditor({
  onClose,
  onSaved,
}: {
  onClose: () => void;
  onSaved: () => Promise<void>;
}) {
  const [error, setError] = useState("");
  const [pending, setPending] = useState(false);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError("");
    setPending(true);
    const formData = new FormData(event.currentTarget);
    try {
      const response = await fetch("/api/categories", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ name: formData.get("name"), color: formData.get("color") }),
      });
      if (!response.ok) {
        const body = await response.json().catch(() => null);
        setError(body?.error ?? "Unable to add this category.");
        setPending(false);
        return;
      }
      await onSaved();
    } catch {
      setError("Unable to add this category. Please try again.");
      setPending(false);
    }
  }

  return (
    <div className="modal-backdrop" role="presentation" onMouseDown={(event) => {
      if (event.target === event.currentTarget) onClose();
    }}>
      <section className="editor-modal" role="dialog" aria-modal="true" aria-labelledby="category-editor-title">
        <div className="editor-heading"><div><span className="eyebrow">MAKE IT YOURS</span><h2 id="category-editor-title">Add a category</h2></div><button className="subtle-icon" aria-label="Close" onClick={onClose} type="button">×</button></div>
        <form className="editor-form" onSubmit={submit}>
          <label>Category name<input name="name" maxLength={60} required /></label>
          <label>Color<input name="color" type="color" defaultValue="#286c56" /></label>
          {error && <p className="editor-error" role="alert">{error}</p>}
          <div className="editor-actions"><button className="editor-cancel" onClick={onClose} type="button">Cancel</button><button className="auth-submit" disabled={pending} type="submit">{pending ? "Saving…" : "Add category"}</button></div>
        </form>
      </section>
    </div>
  );
}

function InsightCard({ insight }: { insight: DashboardInsight }) {
  return (
    <article className={`insight-card ${insight.tone}`}>
      <div className="insight-top">
        <span className="insight-icon"><Icon name={insight.icon as IconName} size={17} /></span>
        <span className="insight-eyebrow">{insight.eyebrow}</span>
        <strong className="insight-metric">{insight.metric}</strong>
      </div>
      <h3>{insight.title}</h3>
      <p>{insight.description}</p>
      <a href={insight.href}>See your insight <Icon name="arrow-up-right" size={14} /></a>
    </article>
  );
}

function InsightsPanel({ insights }: { insights: DashboardInsight[] }) {
  return (
    <section className="insights-section" id="insights" aria-labelledby="insights-title">
      <div className="section-heading">
        <div>
          <span className="eyebrow">A LITTLE MORE CLARITY</span>
          <h2 id="insights-title"><Icon name="sparkles" size={20} /> Your money, made clearer</h2>
        </div>
        <span className="illustrative-label">Based on confirmed data</span>
      </div>
      <div className="insights-grid">{insights.map((insight) => <InsightCard insight={insight} key={insight.title} />)}</div>
    </section>
  );
}

export default function Dashboard({
  userName,
  initialData,
}: {
  userName: string;
  initialData: DashboardAnalytics;
}) {
  const [data, setData] = useState(initialData);
  const [month, setMonth] = useState(initialData.month);
  const [loading, setLoading] = useState(false);
  const refreshId = useRef(0);
  const [pageError, setPageError] = useState("");
  const [transactionEditor, setTransactionEditor] = useState<DashboardTransaction | "new" | null>(null);
  const [budgetEditor, setBudgetEditor] = useState<DashboardBudget | "new" | null>(null);
  const [categoryEditorOpen, setCategoryEditorOpen] = useState(false);

  const reloadAnalytics = useCallback(async (selectedMonth = month) => {
    const requestId = ++refreshId.current;
    setLoading(true);
    setPageError("");
    try {
      const response = await fetch(`/api/dashboard?month=${encodeURIComponent(selectedMonth)}`);
      if (!response.ok) throw new Error("Unable to load dashboard data.");
      const nextData = (await response.json()) as DashboardAnalytics;
      if (requestId === refreshId.current) setData(nextData);
    } catch {
      if (requestId === refreshId.current) {
        setPageError("We couldn’t load your latest financial data. Please try again.");
      }
    } finally {
      if (requestId === refreshId.current) setLoading(false);
    }
  }, [month]);

  async function handleTransactionDelete(transaction: DashboardTransaction) {
    if (!window.confirm(`Delete the ${transaction.type.toLowerCase()} from ${transaction.merchant}?`)) return;
    setPageError("");
    try {
      const response = await fetch(`/api/transactions/${transaction.id}`, { method: "DELETE" });
      if (!response.ok) throw new Error("Delete failed");
      await reloadAnalytics(month);
    } catch {
      setPageError("Unable to delete this transaction. Please try again.");
    }
  }

  async function handleTransactionSaved() {
    setTransactionEditor(null);
    await reloadAnalytics(month);
  }

  async function handleBudgetSaved(savedMonth: string) {
    setBudgetEditor(null);
    setMonth(savedMonth);
    await reloadAnalytics(savedMonth);
  }

  async function handleCategorySaved() {
    setCategoryEditorOpen(false);
    await reloadAnalytics(month);
  }

  const displayedMonth = new Date(`${month}-01T00:00:00.000Z`).toLocaleString("en-IN", {
    month: "long",
    year: "numeric",
    timeZone: "UTC",
  });

  return (
    <div className="app-shell" id="overview">
      <Sidebar userName={userName} />
      <main className="main-area">
        <Topbar userName={userName} />
        <div className="dashboard-content">
          <section className="welcome-row">
            <div>
              <p className="date-label">YOUR MONEY AT A GLANCE</p>
              <h1>Good morning, {userName.split(" ")[0]} <span>✳</span></h1>
              <p className="welcome-copy">Here&apos;s what&apos;s happening with your money in {displayedMonth}.</p>
            </div>
            <div className="welcome-actions">
              <label className="period-button"><Icon name="calendar" size={16} /><span className="sr-only">Select dashboard month</span><input aria-label="Select dashboard month" type="month" value={month} onChange={(event) => {
                const selectedMonth = event.target.value;
                setMonth(selectedMonth);
                void reloadAnalytics(selectedMonth);
              }} /></label>
              <button className="primary-action" onClick={() => setTransactionEditor("new")} type="button"><Icon name="plus" size={16} /> Transaction</button>
            </div>
          </section>

          {pageError && <div className="dashboard-error" role="alert">{pageError}<button onClick={() => void reloadAnalytics(month)} type="button">Try again</button></div>}
          {loading && <p className="analytics-loading" role="status">Updating your dashboard…</p>}

          <section className="stats-grid" aria-label="Monthly financial summary">
            <StatCard label="Total income" value={formatCurrency(data.income)} changeLabel={displayedMonth} icon="arrow-down" tone="green" />
            <StatCard label="Total expenses" value={formatCurrency(data.expenses)} changeLabel={displayedMonth} icon="arrow-up" tone="peach" />
            <StatCard label="Current balance" value={formatCurrency(data.balance)} changeLabel="Recorded income − expenses" icon="briefcase" tone="blue" />
            <StatCard label="Savings rate" value={`${data.savingsRate.toFixed(1)}%`} changeLabel={displayedMonth} icon="activity" tone="lavender" />
          </section>

          <section className="primary-grid" aria-label="Spending overview">
            <CashFlowChart data={data.trend} month={month} />
            <SpendingBreakdown categories={data.categories} month={displayedMonth} />
          </section>

          <section className="secondary-grid">
            <BudgetProgress
              budgets={data.budgets}
              onAdd={() => setBudgetEditor("new")}
              onAddCategory={() => setCategoryEditorOpen(true)}
              onEdit={(budget) => setBudgetEditor(budget)}
            />
            <div className="balance-card">
              <div className="balance-card-top">
                <span className="balance-icon"><Icon name="credit-card" size={18} /></span>
                <span className="balance-chip"><i /> Net position</span>
              </div>
              <span className="balance-label">CURRENT RECORDED BALANCE</span>
              <strong className="balance-amount">{formatCurrency(data.balance)}</strong>
              <div className="balance-divider" />
              <p className="balance-explanation">Calculated as all recorded income minus all recorded expenses through {displayedMonth}. No opening balance or external accounts are included.</p>
              <span className="balance-link">INR · Amounts stored in rupees</span>
              <div className="balance-decoration decoration-one" />
              <div className="balance-decoration decoration-two" />
            </div>
          </section>

          <RecentTransactions
            transactions={data.transactions}
            loading={loading}
            onAdd={() => setTransactionEditor("new")}
            onDelete={(transaction) => void handleTransactionDelete(transaction)}
            onEdit={(transaction) => setTransactionEditor(transaction)}
          />
          <TransactionImportPanel onImported={() => reloadAnalytics(month)} />
          <RecurringExpensesPanel categories={data.categoryOptions} />
          <AiAnalystPanel />
          <InsightsPanel insights={data.insights} />
          <footer className="dashboard-footer">
            <span>Made for your next good money decision.</span>
            <span>Spendwise <i>·</i> Personal finance, with perspective.</span>
          </footer>
        </div>
      </main>
      {transactionEditor && (
        <TransactionEditor
          key={transactionEditor === "new" ? "new" : transactionEditor.id}
          transaction={transactionEditor === "new" ? null : transactionEditor}
          categories={data.categoryOptions}
          month={month}
          onClose={() => setTransactionEditor(null)}
          onSaved={handleTransactionSaved}
        />
      )}
      {budgetEditor && (
        <BudgetEditor
          key={budgetEditor === "new" ? `new-${month}` : budgetEditor.id}
          budget={budgetEditor === "new" ? null : budgetEditor}
          categories={data.categoryOptions}
          month={month}
          onClose={() => setBudgetEditor(null)}
          onSaved={handleBudgetSaved}
        />
      )}
      {categoryEditorOpen && <CategoryEditor onClose={() => setCategoryEditorOpen(false)} onSaved={handleCategorySaved} />}
    </div>
  );
}

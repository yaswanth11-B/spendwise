"use client";

export default function ErrorPage({
  retry,
}: {
  error: unknown;
  retry: () => void;
}) {
  return (
    <main className="auth-page">
      <section className="auth-card" role="alert">
        <p className="auth-eyebrow">SPENDWISE DASHBOARD</p>
        <h1>Unable to load your dashboard</h1>
        <p className="auth-intro">
          Your financial data could not be loaded. Please try again.
        </p>
        <button className="auth-submit" onClick={retry} type="button">
          Try again
        </button>
      </section>
    </main>
  );
}

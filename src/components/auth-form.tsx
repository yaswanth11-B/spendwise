"use client";

import { signIn } from "next-auth/react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";

export default function AuthForm({
  mode,
  showRegistrationConfirmation = false,
}: {
  mode: "login" | "register";
  showRegistrationConfirmation?: boolean;
}) {
  const router = useRouter();
  const [error, setError] = useState("");
  const [pending, setPending] = useState(false);
  const isRegister = mode === "register";

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError("");
    setPending(true);

    const formData = new FormData(event.currentTarget);
    const email = String(formData.get("email") ?? "");
    const password = String(formData.get("password") ?? "");

    try {
      if (isRegister) {
        const response = await fetch("/api/auth/register", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            name: formData.get("name"),
            email,
            password,
          }),
        });
        if (!response.ok) {
          setError(
            response.status === 400
              ? "Check your details and password requirements, then try again."
              : "We couldn’t create your account with those details.",
          );
          setPending(false);
          return;
        }

        const result: unknown = await response.json();
        if (
          response.status !== 201 ||
          typeof result !== "object" ||
          result === null ||
          !("success" in result) ||
          result.success !== true
        ) {
          setError("We couldn’t create your account with those details.");
          setPending(false);
          return;
        }

        router.replace("/login?registered=1");
        router.refresh();
        return;
      }

      const result = await signIn("credentials", {
        email,
        password,
        redirect: false,
      });
      if (!result || result.error) {
        setError("Email or password is incorrect. Please try again.");
        setPending(false);
        return;
      }

      router.replace("/");
      router.refresh();
    } catch {
      setError(
        isRegister
          ? "We couldn’t create your account right now. Please try again."
          : "Unable to sign in right now. Please try again.",
      );
      setPending(false);
    }
  }

  return (
    <main className="auth-page">
      <Link className="auth-brand" href="/" aria-label="Spendwise home">
        <span className="auth-brand-mark">✳</span>
        <span>spendwise<span>.</span></span>
      </Link>
      <section className="auth-card">
        <span className="auth-eyebrow">{isRegister ? "A FRESH START" : "WELCOME BACK"}</span>
        <h1>{isRegister ? "Make room for clarity." : "Good to see you."}</h1>
        <p className="auth-intro">
          {isRegister
            ? "Create your account and get a clearer view of your money."
            : showRegistrationConfirmation
              ? "Continue by signing in to access SpendWise."
              : "Sign in to pick up where you left off."}
        </p>

        <form className="auth-form" onSubmit={handleSubmit}>
          {isRegister && (
            <label>
              Your name
              <input autoComplete="name" maxLength={80} name="name" required />
            </label>
          )}
          <label>
            Email address
            <input autoComplete="email" maxLength={254} name="email" required type="email" />
          </label>
          <label>
            Password
            <input
              autoComplete={isRegister ? "new-password" : "current-password"}
              maxLength={128}
              minLength={isRegister ? 12 : undefined}
              name="password"
              required
              type="password"
            />
          </label>
          {isRegister && (
            <p className="password-hint">Use 12+ characters with uppercase, lowercase, and a number.</p>
          )}
          {error && <p className="auth-error" role="alert">{error}</p>}
          <button className="auth-submit" disabled={pending} type="submit">
            {pending ? "Please wait…" : isRegister ? "Create account" : "Sign in"}
          </button>
        </form>

        <p className="auth-switch">
          {isRegister ? "Already have an account?" : "New to Spendwise?"}{" "}
          <Link href={isRegister ? "/login" : "/register"}>
            {isRegister ? "Sign in" : "Create an account"}
          </Link>
        </p>
      </section>
      <p className="auth-footer">Your finances are personal. Your data should be too.</p>
    </main>
  );
}

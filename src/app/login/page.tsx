import { auth } from "@/auth";
import AuthForm from "@/components/auth-form";
import { redirect } from "next/navigation";
import { Suspense } from "react";

export default function LoginPage() {
  return (
    <Suspense fallback={<main className="auth-page">Loading…</main>}>
      <LoginContent />
    </Suspense>
  );
}

async function LoginContent() {
  const session = await auth();
  if (session?.user?.id) redirect("/");
  return <AuthForm mode="login" />;
}

import { auth } from "@/auth";
import AuthForm from "@/components/auth-form";
import { redirect } from "next/navigation";
import { Suspense } from "react";

export default function RegisterPage() {
  return (
    <Suspense fallback={<main className="auth-page">Loading…</main>}>
      <RegisterContent />
    </Suspense>
  );
}

async function RegisterContent() {
  const session = await auth();
  if (session?.user?.id) redirect("/");
  return <AuthForm mode="register" />;
}

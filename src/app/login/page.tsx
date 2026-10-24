import { auth } from "@/auth";
import AuthForm from "@/components/auth-form";
import { redirect } from "next/navigation";
import { Suspense } from "react";

type LoginPageProps = {
  searchParams: Promise<{ registered?: string | string[] }>;
};

export default function LoginPage({ searchParams }: LoginPageProps) {
  return (
    <Suspense fallback={<main className="auth-page">Loading…</main>}>
      <LoginContent searchParams={searchParams} />
    </Suspense>
  );
}

async function LoginContent({ searchParams }: LoginPageProps) {
  const session = await auth();
  if (session?.user?.id) redirect("/");
  const params = await searchParams;
  return (
    <AuthForm
      mode="login"
      showRegistrationConfirmation={params.registered === "1"}
    />
  );
}

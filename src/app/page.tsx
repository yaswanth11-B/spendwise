import Dashboard from "@/components/dashboard";
import { auth } from "@/auth";
import { redirect } from "next/navigation";
import { Suspense } from "react";
import { getDashboardAnalytics } from "@/lib/analytics";

export default function Home() {
  return (
    <Suspense fallback={<main className="auth-page">Loading your dashboard…</main>}>
      <AuthenticatedDashboard />
    </Suspense>
  );
}

async function AuthenticatedDashboard() {
  const session = await auth();
  if (!session?.user?.id) redirect("/login");

  const now = new Date();
  const month = `${now.getUTCFullYear()}-${String(now.getUTCMonth() + 1).padStart(2, "0")}`;
  const analytics = await getDashboardAnalytics(session.user.id, month);

  return <Dashboard userName={session.user.name ?? "there"} initialData={analytics} />;
}

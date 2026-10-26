import { privateJson } from "@/lib/api-auth";
import { loginMobileUser } from "@/lib/mobile-auth";
import { mobileLoginSchema } from "@/lib/validation";

const invalidCredentials = () =>
  privateJson({ error: "Email or password is incorrect." }, { status: 401 });

export async function POST(request: Request) {
  let body: unknown;
  try {
    body = await request.json();
  } catch (error) {
    if (error instanceof SyntaxError) return invalidCredentials();
    throw error;
  }

  const parsed = mobileLoginSchema.safeParse(body);
  if (!parsed.success) return invalidCredentials();

  const tokens = await loginMobileUser(parsed.data.email, parsed.data.password);
  if (!tokens) return invalidCredentials();

  return privateJson({
    tokenType: "Bearer",
    ...tokens,
  });
}

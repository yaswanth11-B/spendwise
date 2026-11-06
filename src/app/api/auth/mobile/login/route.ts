import { privateJson } from "@/lib/api-auth";
import { loginMobileUser } from "@/lib/mobile-auth";
import { readBoundedJson } from "@/lib/request-body";
import { mobileLoginSchema } from "@/lib/validation";

const invalidCredentials = () =>
  privateJson({ error: "Email or password is incorrect." }, { status: 401 });

export async function POST(request: Request) {
  const body = await readBoundedJson(request, 8 * 1024);
  if (!body.ok) return invalidCredentials();
  const parsed = mobileLoginSchema.safeParse(body.value);
  if (!parsed.success) return invalidCredentials();

  const tokens = await loginMobileUser(parsed.data.email, parsed.data.password);
  if (!tokens) return invalidCredentials();

  return privateJson({
    tokenType: "Bearer",
    ...tokens,
  });
}

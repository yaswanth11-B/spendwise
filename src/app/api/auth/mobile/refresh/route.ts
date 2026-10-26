import { privateJson } from "@/lib/api-auth";
import { rotateMobileRefreshToken } from "@/lib/mobile-auth";
import { mobileRefreshSchema } from "@/lib/validation";

const invalidRefreshToken = () =>
  privateJson({ error: "Refresh credential is invalid or expired." }, { status: 401 });

export async function POST(request: Request) {
  let body: unknown;
  try {
    body = await request.json();
  } catch (error) {
    if (error instanceof SyntaxError) return invalidRefreshToken();
    throw error;
  }

  const parsed = mobileRefreshSchema.safeParse(body);
  if (!parsed.success) return invalidRefreshToken();

  const tokens = await rotateMobileRefreshToken(parsed.data.refreshToken);
  if (!tokens) return invalidRefreshToken();

  return privateJson({
    tokenType: "Bearer",
    ...tokens,
  });
}

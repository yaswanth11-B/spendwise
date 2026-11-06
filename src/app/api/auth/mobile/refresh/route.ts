import { privateJson } from "@/lib/api-auth";
import { rotateMobileRefreshToken } from "@/lib/mobile-auth";
import { readBoundedJson } from "@/lib/request-body";
import { mobileRefreshSchema } from "@/lib/validation";

const invalidRefreshToken = () =>
  privateJson({ error: "Refresh credential is invalid or expired." }, { status: 401 });

export async function POST(request: Request) {
  const body = await readBoundedJson(request, 2 * 1024);
  if (!body.ok) return invalidRefreshToken();
  const parsed = mobileRefreshSchema.safeParse(body.value);
  if (!parsed.success) return invalidRefreshToken();

  const tokens = await rotateMobileRefreshToken(parsed.data.refreshToken);
  if (!tokens) return invalidRefreshToken();

  return privateJson({
    tokenType: "Bearer",
    ...tokens,
  });
}

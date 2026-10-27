import { privateJson } from "@/lib/api-auth";
import { revokeMobileSessionByRefreshToken } from "@/lib/mobile-auth";
import { mobileRefreshSchema } from "@/lib/validation";

export async function POST(request: Request) {
  let body: unknown;
  try {
    body = await request.json();
  } catch (error) {
    if (error instanceof SyntaxError) {
      return privateJson({ success: true });
    }
    throw error;
  }

  const parsed = mobileRefreshSchema.safeParse(body);
  if (parsed.success) {
    await revokeMobileSessionByRefreshToken(parsed.data.refreshToken);
  }

  return privateJson({ success: true });
}

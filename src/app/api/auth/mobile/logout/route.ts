import { privateJson } from "@/lib/api-auth";
import { revokeMobileSessionByRefreshToken } from "@/lib/mobile-auth";
import { readBoundedJson } from "@/lib/request-body";
import { mobileRefreshSchema } from "@/lib/validation";

export async function POST(request: Request) {
  const body = await readBoundedJson(request, 2 * 1024);
  if (!body.ok) {
    return privateJson({ error: "Invalid logout request." }, { status: 400 });
  }
  const parsed = mobileRefreshSchema.safeParse(body.value);
  if (parsed.success) {
    await revokeMobileSessionByRefreshToken(parsed.data.refreshToken);
  }

  return privateJson({ success: true });
}

import { createHash, createHmac, randomBytes } from "node:crypto";
import argon2 from "argon2";
import { prisma } from "@/lib/prisma";
import { loginSchema } from "@/lib/validation";

const ACCESS_TOKEN_LIFETIME_MS = 15 * 60 * 1000;
const REFRESH_TOKEN_LIFETIME_MS = 30 * 24 * 60 * 60 * 1000;
const MOBILE_AUTH_WINDOW_MS = 15 * 60 * 1000;
const LOGIN_ATTEMPT_LIMIT = 8;
const TOKEN_PATTERN = /^[A-Za-z0-9_-]{43}$/;
const DUMMY_PASSWORD_HASH =
  "$argon2id$v=19$m=19456,p=1,t=2$1sSlgNMXB193rEoyw6ciXQ$m/kcIW9Z/05waaGh+N5AzPuSy40vZo6rtS3sJvvI5D8";

function createToken() {
  return randomBytes(32).toString("base64url");
}

function tokenHash(token: string) {
  return createHash("sha256").update(token).digest("hex");
}

function mobileRateLimitKey(action: "login" | "register", email: string) {
  const secret = process.env.AUTH_SECRET ?? process.env.NEXTAUTH_SECRET;
  if (!secret) {
    throw new Error("AUTH_SECRET must be configured for mobile authentication.");
  }
  return createHmac("sha256", secret)
    .update(`spendwise:mobile-${action}:${email}`)
    .digest("hex");
}

export async function consumeMobileLoginAttempt(email: string, now = new Date()) {
  return consumeMobileAccountAttempt("login", email, LOGIN_ATTEMPT_LIMIT, now);
}

export async function consumeMobileRegistrationAttempt(email: string, now = new Date()) {
  return consumeMobileAccountAttempt("register", email, 3, now);
}

async function consumeMobileAccountAttempt(
  action: "login" | "register",
  email: string,
  attemptLimit: number,
  now: Date,
) {
  const windowStart = new Date(now.getTime() - MOBILE_AUTH_WINDOW_MS);
  const rows = await prisma.$queryRaw<{ attempts: number }[]>`
    INSERT INTO "MobileAuthRateLimit" ("key", "attempts", "windowStartedAt")
    VALUES (${mobileRateLimitKey(action, email)}, 1, ${now})
    ON CONFLICT ("key") DO UPDATE SET
      "attempts" = CASE
        WHEN "MobileAuthRateLimit"."windowStartedAt" <= ${windowStart} THEN 1
        ELSE "MobileAuthRateLimit"."attempts" + 1
      END,
      "windowStartedAt" = CASE
        WHEN "MobileAuthRateLimit"."windowStartedAt" <= ${windowStart} THEN ${now}
        ELSE "MobileAuthRateLimit"."windowStartedAt"
      END
    RETURNING "attempts"
  `;
  return Number(rows[0]?.attempts ?? attemptLimit + 1) <= attemptLimit;
}

async function clearMobileLoginAttempts(email: string) {
  await prisma.mobileAuthRateLimit.deleteMany({
    where: { key: mobileRateLimitKey("login", email) },
  });
}

export async function createMobileSession(userId: string, now = new Date()) {
  const accessToken = createToken();
  const refreshToken = createToken();
  const accessExpiresAt = new Date(now.getTime() + ACCESS_TOKEN_LIFETIME_MS);
  const refreshExpiresAt = new Date(now.getTime() + REFRESH_TOKEN_LIFETIME_MS);

  await prisma.mobileSession.create({
    data: {
      userId,
      accessTokenHash: tokenHash(accessToken),
      accessExpiresAt,
      refreshExpiresAt,
      refreshTokens: {
        create: {
          tokenHash: tokenHash(refreshToken),
          expiresAt: refreshExpiresAt,
        },
      },
    },
  });

  return {
    accessToken,
    refreshToken,
    expiresIn: ACCESS_TOKEN_LIFETIME_MS / 1000,
  };
}

export async function loginMobileUser(email: string, password: string) {
  const parsed = loginSchema.safeParse({ email, password });
  if (!parsed.success) return null;
  if (!(await consumeMobileLoginAttempt(email))) return null;

  const user = await prisma.user.findUnique({
    where: { email: parsed.data.email },
    select: { id: true, passwordHash: true },
  });
  const passwordMatches = await argon2.verify(
    user?.passwordHash ?? DUMMY_PASSWORD_HASH,
    parsed.data.password,
  );
  if (!user || !passwordMatches) return null;

  await clearMobileLoginAttempts(parsed.data.email);
  return createMobileSession(user.id);
}

export async function rotateMobileRefreshToken(refreshToken: string, now = new Date()) {
  if (!TOKEN_PATTERN.test(refreshToken)) return null;

  const credential = await prisma.mobileRefreshCredential.findUnique({
    where: { tokenHash: tokenHash(refreshToken) },
    include: { session: true },
  });
  if (!credential) return null;

  if (credential.consumedAt) {
    await prisma.mobileSession.updateMany({
      where: { id: credential.sessionId, revokedAt: null },
      data: { revokedAt: now },
    });
    return null;
  }

  if (
    credential.expiresAt <= now ||
    credential.session.refreshExpiresAt <= now ||
    credential.session.revokedAt
  ) {
    return null;
  }

  const nextAccessToken = createToken();
  const nextRefreshToken = createToken();
  const accessExpiresAt = new Date(now.getTime() + ACCESS_TOKEN_LIFETIME_MS);
  const nextRefreshHash = tokenHash(nextRefreshToken);

  const rotated = await prisma.$transaction(async (transaction) => {
    const claimed = await transaction.mobileRefreshCredential.updateMany({
      where: { id: credential.id, consumedAt: null },
      data: { consumedAt: now },
    });
    if (claimed.count === 0) {
      await transaction.mobileSession.updateMany({
        where: { id: credential.sessionId, revokedAt: null },
        data: { revokedAt: now },
      });
      return false;
    }

    const updated = await transaction.mobileSession.updateMany({
      where: {
        id: credential.sessionId,
        revokedAt: null,
        refreshExpiresAt: { gt: now },
      },
      data: {
        accessTokenHash: tokenHash(nextAccessToken),
        accessExpiresAt,
      },
    });
    if (updated.count === 0) return false;

    await transaction.mobileRefreshCredential.create({
      data: {
        sessionId: credential.sessionId,
        tokenHash: nextRefreshHash,
        expiresAt: credential.session.refreshExpiresAt,
      },
    });
    return true;
  });

  if (!rotated) return null;
  return {
    accessToken: nextAccessToken,
    refreshToken: nextRefreshToken,
    expiresIn: ACCESS_TOKEN_LIFETIME_MS / 1000,
  };
}

export async function authenticateMobileAccessToken(token: string | null) {
  if (!token || !TOKEN_PATTERN.test(token)) return null;
  const session = await prisma.mobileSession.findUnique({
    where: { accessTokenHash: tokenHash(token) },
    select: {
      userId: true,
      accessExpiresAt: true,
      revokedAt: true,
    },
  });
  if (
    !session ||
    session.revokedAt ||
    session.accessExpiresAt <= new Date()
  ) {
    return null;
  }
  return session.userId;
}

export async function revokeMobileSessionByRefreshToken(refreshToken: string) {
  if (!TOKEN_PATTERN.test(refreshToken)) return;
  const credential = await prisma.mobileRefreshCredential.findUnique({
    where: { tokenHash: tokenHash(refreshToken) },
    select: { sessionId: true },
  });
  if (!credential) return;

  await prisma.mobileSession.updateMany({
    where: { id: credential.sessionId, revokedAt: null },
    data: { revokedAt: new Date() },
  });
}

export function bearerToken(request: Request) {
  const authorization = request.headers.get("authorization");
  const match = authorization?.match(/^Bearer ([A-Za-z0-9_-]{43})$/i);
  return match?.[1] ?? null;
}

export async function authenticatedMobileUserId(request: Request) {
  return authenticateMobileAccessToken(bearerToken(request));
}

import { createHash } from "node:crypto";
import { beforeEach, describe, expect, it, vi } from "vitest";

const { argon2Verify, prisma } = vi.hoisted(() => ({
  argon2Verify: vi.fn(),
  prisma: {
    $queryRaw: vi.fn(),
    $transaction: vi.fn(),
    user: { findUnique: vi.fn() },
    mobileAuthRateLimit: { deleteMany: vi.fn() },
    mobileSession: {
      create: vi.fn(),
      findUnique: vi.fn(),
      updateMany: vi.fn(),
    },
    mobileRefreshCredential: {
      create: vi.fn(),
      findUnique: vi.fn(),
      updateMany: vi.fn(),
    },
  },
}));

vi.mock("argon2", () => ({ default: { verify: argon2Verify } }));
vi.mock("@/lib/prisma", () => ({ prisma }));

import {
  authenticateMobileAccessToken,
  loginMobileUser,
  rotateMobileRefreshToken,
} from "@/lib/mobile-auth";

const hashToken = (token: string) => createHash("sha256").update(token).digest("hex");

describe("mobile authentication", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.stubEnv("AUTH_SECRET", "test-auth-secret");
    prisma.$queryRaw.mockResolvedValue([{ attempts: 1 }]);
    prisma.mobileAuthRateLimit.deleteMany.mockResolvedValue({ count: 1 });
    prisma.mobileSession.create.mockResolvedValue({ id: "mobile-session" });
    prisma.mobileRefreshCredential.findUnique.mockResolvedValue(null);
    prisma.mobileSession.findUnique.mockResolvedValue(null);
    argon2Verify.mockResolvedValue(true);
  });

  it("issues opaque tokens and stores only their hashes after successful credentials verification", async () => {
    prisma.user.findUnique.mockResolvedValue({
      id: "user-a",
      passwordHash: "$argon2id$stored",
    });

    const tokens = await loginMobileUser("person@example.com", "StrongPassword123");

    expect(tokens?.accessToken).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(tokens?.refreshToken).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(tokens?.accessToken).not.toBe(tokens?.refreshToken);
    expect(prisma.mobileSession.create).toHaveBeenCalledWith({
      data: expect.objectContaining({
        userId: "user-a",
        accessTokenHash: hashToken(tokens!.accessToken),
        refreshTokens: {
          create: {
            tokenHash: hashToken(tokens!.refreshToken),
            expiresAt: expect.any(Date),
          },
        },
      }),
    });
    expect(prisma.mobileAuthRateLimit.deleteMany).toHaveBeenCalledOnce();
  });

  it("performs Argon2 verification even when the account does not exist", async () => {
    prisma.user.findUnique.mockResolvedValue(null);

    expect(await loginMobileUser("missing@example.com", "wrong-password")).toBeNull();

    expect(argon2Verify).toHaveBeenCalledOnce();
    expect(argon2Verify.mock.calls[0][0]).toContain("$argon2id$v=19$m=19456");
    expect(prisma.mobileSession.create).not.toHaveBeenCalled();
  });

  it("blocks login attempts after the durable account limit is reached", async () => {
    prisma.$queryRaw.mockResolvedValue([{ attempts: 9 }]);

    expect(await loginMobileUser("person@example.com", "StrongPassword123")).toBeNull();

    expect(prisma.user.findUnique).not.toHaveBeenCalled();
    expect(prisma.mobileSession.create).not.toHaveBeenCalled();
  });

  it("rotates refresh credentials atomically and retains the consumed hash for replay detection", async () => {
    const refreshToken = "R".repeat(43);
    const refreshExpiresAt = new Date(Date.now() + 60_000);
    prisma.mobileRefreshCredential.findUnique.mockResolvedValue({
      id: "refresh-old",
      sessionId: "session-a",
      tokenHash: hashToken(refreshToken),
      expiresAt: refreshExpiresAt,
      consumedAt: null,
      session: { refreshExpiresAt, revokedAt: null },
    });
    const transaction = {
      mobileRefreshCredential: {
        updateMany: vi.fn().mockResolvedValue({ count: 1 }),
        create: vi.fn().mockResolvedValue({ id: "refresh-new" }),
      },
      mobileSession: {
        updateMany: vi.fn().mockResolvedValue({ count: 1 }),
      },
    };
    prisma.$transaction.mockImplementation((callback) => callback(transaction));

    const tokens = await rotateMobileRefreshToken(refreshToken);

    expect(tokens?.accessToken).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(tokens?.refreshToken).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(transaction.mobileRefreshCredential.updateMany).toHaveBeenCalledWith({
      where: { id: "refresh-old", consumedAt: null },
      data: { consumedAt: expect.any(Date) },
    });
    expect(transaction.mobileRefreshCredential.create).toHaveBeenCalledWith({
      data: {
        sessionId: "session-a",
        tokenHash: hashToken(tokens!.refreshToken),
        expiresAt: refreshExpiresAt,
      },
    });
  });

  it("revokes the session when a consumed refresh credential is replayed", async () => {
    const refreshToken = "S".repeat(43);
    prisma.mobileRefreshCredential.findUnique.mockResolvedValue({
      id: "refresh-used",
      sessionId: "session-a",
      consumedAt: new Date(),
      expiresAt: new Date(Date.now() + 60_000),
      session: { refreshExpiresAt: new Date(Date.now() + 60_000), revokedAt: null },
    });
    prisma.mobileSession.updateMany.mockResolvedValue({ count: 1 });

    expect(await rotateMobileRefreshToken(refreshToken)).toBeNull();
    expect(prisma.mobileSession.updateMany).toHaveBeenCalledWith({
      where: { id: "session-a", revokedAt: null },
      data: { revokedAt: expect.any(Date) },
    });
  });

  it("derives an authenticated user only from a verified, unexpired access token", async () => {
    const token = "T".repeat(43);
    prisma.mobileSession.findUnique.mockResolvedValue({
      userId: "user-a",
      accessExpiresAt: new Date(Date.now() + 60_000),
      revokedAt: null,
    });

    expect(await authenticateMobileAccessToken(token)).toBe("user-a");
    expect(prisma.mobileSession.findUnique).toHaveBeenCalledWith({
      where: { accessTokenHash: hashToken(token) },
      select: { userId: true, accessExpiresAt: true, revokedAt: true },
    });
    expect(await authenticateMobileAccessToken("not-a-token")).toBeNull();
  });
});

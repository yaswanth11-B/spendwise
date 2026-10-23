import argon2 from "argon2";
import { prisma } from "@/lib/prisma";
import { loginSchema } from "@/lib/validation";

export async function authorizeCredentials(input: unknown) {
  const parsed = loginSchema.safeParse(input);
  if (!parsed.success) return null;

  const user = await prisma.user.findUnique({
    where: { email: parsed.data.email },
    select: { id: true, name: true, email: true, passwordHash: true },
  });
  if (!user || !(await argon2.verify(user.passwordHash, parsed.data.password))) {
    return null;
  }

  return { id: user.id, name: user.name, email: user.email };
}

import { Prisma } from "@prisma/client";
import argon2 from "argon2";
import { privateJson } from "@/lib/api-auth";
import { consumeMobileRegistrationAttempt } from "@/lib/mobile-auth";
import { readBoundedJson } from "@/lib/request-body";
import { registerSchema } from "@/lib/validation";
import { prisma } from "@/lib/prisma";

const genericConfirmation = () =>
  privateJson(
    { success: true, message: "If registration can be completed, sign in with your credentials." },
    { status: 202 },
  );

export async function POST(request: Request) {
  const body = await readBoundedJson(request, 8 * 1024);
  if (!body.ok) {
    return privateJson({ error: "Invalid registration request." }, { status: 400 });
  }

  const parsed = registerSchema.safeParse(body.value);
  if (!parsed.success) {
    return privateJson({ error: "Invalid registration request." }, { status: 400 });
  }

  if (!(await consumeMobileRegistrationAttempt(parsed.data.email))) {
    return genericConfirmation();
  }

  const passwordHash = await argon2.hash(parsed.data.password, {
    type: argon2.argon2id,
    memoryCost: 19456,
    timeCost: 2,
    parallelism: 1,
  });

  try {
    await prisma.user.create({
      data: {
        name: parsed.data.name,
        email: parsed.data.email,
        passwordHash,
        categories: {
          create: [
            { name: "Home & bills", color: "#286c56" },
            { name: "Food & dining", color: "#79a995" },
            { name: "Shopping", color: "#edbb73" },
            { name: "Transport", color: "#dd896f" },
            { name: "Other", color: "#dce5df" },
          ],
        },
      },
    });
  } catch (error) {
    if (
      !(error instanceof Prisma.PrismaClientKnownRequestError) ||
      error.code !== "P2002"
    ) {
      console.error("Mobile account registration failed");
      throw error;
    }
  }

  return genericConfirmation();
}

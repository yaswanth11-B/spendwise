import { Prisma } from "@prisma/client";
import argon2 from "argon2";
import { NextResponse } from "next/server";
import { prisma } from "@/lib/prisma";
import { registerSchema } from "@/lib/validation";
import { isSameOrigin } from "@/lib/api-auth";

export async function POST(request: Request) {
  if (!isSameOrigin(request)) {
    return NextResponse.json({ error: "Invalid request origin" }, { status: 403 });
  }

  let body: unknown;
  try {
    body = await request.json();
  } catch (error) {
    if (error instanceof SyntaxError) {
      return NextResponse.json({ error: "Invalid request body" }, { status: 400 });
    }
    throw error;
  }

  const parsed = registerSchema.safeParse(body);
  if (!parsed.success) {
    return NextResponse.json(
      { error: "Please check the registration details", issues: parsed.error.flatten().fieldErrors },
      { status: 400 },
    );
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

    return NextResponse.json({ success: true }, { status: 201 });
  } catch (error) {
    if (
      error instanceof Prisma.PrismaClientKnownRequestError &&
      error.code === "P2002"
    ) {
      return NextResponse.json({ success: true }, { status: 201 });
    }
    console.error(
      "Account registration failed",
      error instanceof Prisma.PrismaClientKnownRequestError
        ? error.code
        : error instanceof Error
          ? error.name
          : "Unknown error",
    );
    return NextResponse.json({ error: "Unable to create account" }, { status: 500 });
  }
}

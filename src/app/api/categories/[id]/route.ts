import { Prisma } from "@prisma/client";
import { NextResponse } from "next/server";
import { authenticatedUserId, isSameOrigin, privateJson } from "@/lib/api-auth";
import { prisma } from "@/lib/prisma";
import { categoryUpdateSchema, resourceIdSchema } from "@/lib/validation";

type RouteContext = { params: Promise<{ id: string }> };

export async function PATCH(request: Request, context: RouteContext) {
  const userId = await authenticatedUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  if (!isSameOrigin(request)) {
    return NextResponse.json({ error: "Invalid request origin" }, { status: 403 });
  }

  const { id } = await context.params;
  if (!resourceIdSchema.safeParse(id).success) {
    return NextResponse.json({ error: "Category not found" }, { status: 404 });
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
  const parsed = categoryUpdateSchema.safeParse(body);
  if (!parsed.success) {
    return NextResponse.json(
      { error: "Invalid category", issues: parsed.error.flatten().fieldErrors },
      { status: 400 },
    );
  }

  let result;
  try {
    result = await prisma.category.updateMany({
      where: { id, userId },
      data: parsed.data,
    });
  } catch (error) {
    if (
      error instanceof Prisma.PrismaClientKnownRequestError &&
      error.code === "P2002"
    ) {
      return NextResponse.json({ error: "Category already exists" }, { status: 409 });
    }
    throw error;
  }
  if (result.count === 0) {
    return NextResponse.json({ error: "Category not found" }, { status: 404 });
  }
  const category = await prisma.category.findFirst({ where: { id, userId } });
  return privateJson({ category });
}

export async function DELETE(request: Request, context: RouteContext) {
  const userId = await authenticatedUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  if (!isSameOrigin(request)) {
    return NextResponse.json({ error: "Invalid request origin" }, { status: 403 });
  }

  const { id } = await context.params;
  if (!resourceIdSchema.safeParse(id).success) {
    return NextResponse.json({ error: "Category not found" }, { status: 404 });
  }

  try {
    const result = await prisma.category.deleteMany({ where: { id, userId } });
    if (result.count === 0) {
      return NextResponse.json({ error: "Category not found" }, { status: 404 });
    }
    return privateJson({ success: true });
  } catch (error) {
    if (
      error instanceof Prisma.PrismaClientKnownRequestError &&
      error.code === "P2003"
    ) {
      return NextResponse.json(
        { error: "Category is used by one or more transactions" },
        { status: 409 },
      );
    }
    console.error("Category deletion failed");
    return NextResponse.json({ error: "Unable to delete category" }, { status: 500 });
  }
}

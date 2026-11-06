import { Prisma } from "@prisma/client";
import { privateJson } from "@/lib/api-auth";
import { authenticatedMobileUserId } from "@/lib/mobile-auth";
import { prisma } from "@/lib/prisma";
import { categoryUpdateSchema, resourceIdSchema } from "@/lib/validation";

type RouteContext = { params: Promise<{ id: string }> };

export async function PATCH(request: Request, context: RouteContext) {
  const userId = await authenticatedMobileUserId(request);
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });

  const { id } = await context.params;
  if (!resourceIdSchema.safeParse(id).success) {
    return privateJson({ error: "Category not found" }, { status: 404 });
  }
  let body: unknown;
  try {
    body = await request.json();
  } catch (error) {
    if (error instanceof SyntaxError) {
      return privateJson({ error: "Invalid request body" }, { status: 400 });
    }
    throw error;
  }
  const parsed = categoryUpdateSchema.safeParse(body);
  if (!parsed.success) {
    return privateJson(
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
    if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === "P2002") {
      return privateJson({ error: "Category already exists" }, { status: 409 });
    }
    throw error;
  }
  if (result.count === 0) {
    return privateJson({ error: "Category not found" }, { status: 404 });
  }
  const category = await prisma.category.findFirst({ where: { id, userId } });
  return privateJson({ category });
}

export async function DELETE(request: Request, context: RouteContext) {
  const userId = await authenticatedMobileUserId(request);
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });

  const { id } = await context.params;
  if (!resourceIdSchema.safeParse(id).success) {
    return privateJson({ error: "Category not found" }, { status: 404 });
  }

  try {
    const result = await prisma.category.deleteMany({ where: { id, userId } });
    if (result.count === 0) {
      return privateJson({ error: "Category not found" }, { status: 404 });
    }
    return privateJson({ success: true });
  } catch (error) {
    if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === "P2003") {
      return privateJson(
        { error: "Category is used by one or more transactions" },
        { status: 409 },
      );
    }
    console.error("Category deletion failed");
    return privateJson({ error: "Unable to delete category" }, { status: 500 });
  }
}

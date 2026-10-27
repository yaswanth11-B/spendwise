import { createHash } from "node:crypto";
import { Prisma } from "@prisma/client";
import { privateJson } from "@/lib/api-auth";
import { authenticatedMobileUserId } from "@/lib/mobile-auth";
import { readBoundedJson } from "@/lib/request-body";
import { autopilotSyncSchema } from "@/lib/validation";
import { prisma } from "@/lib/prisma";

const MAX_SYNC_BODY_BYTES = 32 * 1024;
const MAX_EXTERNAL_ID_LENGTH = 200;

function externalIdForCandidate(candidate: {
  candidateId: string;
  sourceKind: string;
  sourceEventId?: string;
}) {
  const id = candidate.sourceEventId
    ? `event:${candidate.sourceEventId}`
    : `candidate:${candidate.candidateId}`;
  const externalId = `autopilot:v1:${candidate.sourceKind}:${id}`;
  if (externalId.length > MAX_EXTERNAL_ID_LENGTH) {
    throw new Error("Validated AutoPilot external ID exceeds the supported length.");
  }
  return externalId;
}

function fingerprint(input: {
  merchant: string;
  amount: number;
  type: string;
  timestamp: Date;
}) {
  const normalizedMerchant = input.merchant
    .normalize("NFKC")
    .trim()
    .toLocaleLowerCase("en-US")
    .replace(/\s+/g, " ");
  const minute = Math.floor(input.timestamp.getTime() / 60_000);
  const canonical = [
    normalizedMerchant,
    "INR",
    Math.round(input.amount * 100),
    input.type,
    minute,
  ].join("|");
  return createHash("sha256").update(canonical).digest("hex");
}

async function possibleFingerprintMatch(
  transactionClient: Prisma.TransactionClient,
  userId: string,
  candidate: {
    merchant: string;
    amount: number;
    type: "INCOME" | "EXPENSE";
    sourceTransactionAt?: string;
    detectedAt: string;
  },
  excludeTransactionId?: string,
) {
  const timestamp = new Date(candidate.sourceTransactionAt ?? candidate.detectedAt);
  const minuteStart = new Date(Math.floor(timestamp.getTime() / 60_000) * 60_000);
  const minuteEnd = new Date(minuteStart.getTime() + 60_000);
  const matches = await transactionClient.transaction.findMany({
    where: {
      userId,
      ...(excludeTransactionId ? { id: { not: excludeTransactionId } } : {}),
      amount: new Prisma.Decimal(String(candidate.amount)),
      type: candidate.type,
      date: { gte: minuteStart, lt: minuteEnd },
    },
    select: {
      id: true,
      merchant: true,
      amount: true,
      type: true,
      sourceTransactionAt: true,
      date: true,
    },
    take: 101,
  });
  const candidateFingerprint = fingerprint({
    ...candidate,
    timestamp,
  });
  const matchingIds = matches.flatMap((existing) =>
    fingerprint({
      merchant: existing.merchant,
      amount: Number(existing.amount),
      type: existing.type,
      timestamp: existing.sourceTransactionAt ?? existing.date,
    }) === candidateFingerprint
      ? [existing.id]
      : [],
  );
  return {
    transactionIds: matchingIds.slice(0, 10),
    truncated: matchingIds.length > 10 || matches.length > 100,
  };
}

export async function POST(request: Request) {
  const userId = await authenticatedMobileUserId(request);
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });

  const body = await readBoundedJson(request, MAX_SYNC_BODY_BYTES);
  if (!body.ok) {
    return privateJson({ error: body.reason === "too_large" ? "Request is too large" : "Invalid request body" }, { status: 400 });
  }
  const parsed = autopilotSyncSchema.safeParse(body.value);
  if (!parsed.success) {
    return privateJson({ error: "Invalid transaction candidates" }, { status: 400 });
  }

  const results = [];
  for (const candidate of parsed.data.candidates) {
    const externalId = externalIdForCandidate(candidate);
    const sourceTransactionAt = candidate.sourceTransactionAt
      ? new Date(candidate.sourceTransactionAt)
      : null;
    const detectedAt = new Date(candidate.detectedAt);
    const reportingDate = sourceTransactionAt ?? detectedAt;
    const candidateFingerprint = fingerprint({
      merchant: candidate.merchant,
      amount: candidate.amount,
      type: candidate.type,
      timestamp: sourceTransactionAt ?? detectedAt,
    });
    const lockKey = `spendwise:autopilot:${userId}:${candidateFingerprint}`;

    try {
      const result = await prisma.$transaction(async (transactionClient) => {
        await transactionClient.$queryRaw`
          SELECT pg_advisory_xact_lock(hashtextextended(${lockKey}, 0))
        `;

        const existing = await transactionClient.transaction.findFirst({
          where: { userId, externalId },
          select: { id: true, reviewStatus: true },
        });
        if (existing) {
          const possibleDuplicates = await possibleFingerprintMatch(
            transactionClient,
            userId,
            candidate,
            existing.id,
          );
          return {
            transaction: existing,
            created: false,
            possibleDuplicates,
          };
        }

        const possibleDuplicates = await possibleFingerprintMatch(
          transactionClient,
          userId,
          candidate,
        );
        const transaction = await transactionClient.transaction.create({
          data: {
            userId,
            externalId,
            sourceKind: candidate.sourceKind,
            merchant: candidate.merchant,
            amount: new Prisma.Decimal(String(candidate.amount)),
            type: candidate.type,
            reviewStatus: "NEEDS_REVIEW",
            date: reportingDate,
            sourceTransactionAt,
            sourceTransactionAtOriginal: candidate.sourceTransactionAt ?? null,
            detectedAt,
            locationLatitude:
              candidate.locationConsent && typeof candidate.latitude === "number"
                ? new Prisma.Decimal(String(candidate.latitude))
                : null,
            locationLongitude:
              candidate.locationConsent && typeof candidate.longitude === "number"
                ? new Prisma.Decimal(String(candidate.longitude))
                : null,
            locationCapturedAt:
              candidate.locationConsent && typeof candidate.latitude === "number"
                ? detectedAt
                : null,
          },
          select: { id: true, reviewStatus: true },
        });
        return { transaction, created: true, possibleDuplicates };
      });
      results.push({
        candidateId: candidate.candidateId,
        transactionId: result.transaction.id,
        reviewStatus: result.transaction.reviewStatus,
        created: result.created,
        possibleDuplicate:
          result.possibleDuplicates.transactionIds.length > 0 ||
          result.possibleDuplicates.truncated,
        possibleDuplicateTransactionIds: result.possibleDuplicates.transactionIds,
      });
    } catch (error) {
      if (!(error instanceof Prisma.PrismaClientKnownRequestError) || error.code !== "P2002") {
        throw error;
      }
      const raced = await prisma.transaction.findFirst({
        where: { userId, externalId },
        select: { id: true, reviewStatus: true },
      });
      if (!raced) throw error;
      const possibleRacedDuplicates = await prisma.$transaction((transactionClient) =>
        possibleFingerprintMatch(transactionClient, userId, candidate, raced.id),
      );
      results.push({
        candidateId: candidate.candidateId,
        transactionId: raced.id,
        reviewStatus: raced.reviewStatus,
        created: false,
        possibleDuplicate:
          possibleRacedDuplicates.transactionIds.length > 0 ||
          possibleRacedDuplicates.truncated,
        possibleDuplicateTransactionIds: possibleRacedDuplicates.transactionIds,
      });
    }
  }

  return privateJson({ results });
}

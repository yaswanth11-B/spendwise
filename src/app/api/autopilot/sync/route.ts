 import { Prisma } from "@prisma/client";
 import {
   hashSourceReference,
   normalizeMerchant,
   possibleFingerprintMatch,
 } from "@/lib/autopilot-duplicates";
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
    const classification = candidate.classification ??
      (candidate.alertKind === "REFUND"
        ? "REFUND"
        : candidate.alertKind === "REVERSAL"
          ? "REVERSAL"
          : "PAYMENT");
    const sourceReferenceHash = candidate.referenceId
      ? hashSourceReference(candidate.referenceId)
      : null;
    const sourceTransactionAt = candidate.sourceTransactionAt
      ? new Date(candidate.sourceTransactionAt)
      : null;
    const detectedAt = new Date(candidate.detectedAt);
    const reportingDate = sourceTransactionAt ?? detectedAt;
    const lockKey = [
      "spendwise:autopilot",
      userId,
      normalizeMerchant(candidate.merchant),
      Math.round(candidate.amount * 100),
      candidate.type,
      classification,
    ].join(":");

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
        const automaticallyConfirmed =
          candidate.confidence === "HIGH" &&
          candidate.confidenceReason === "complete_parse_unique_reference" &&
          classification === "PAYMENT" &&
          Boolean(candidate.referenceId) &&
          Boolean(candidate.sourceTransactionAt) &&
          (candidate.sourceKind === "SMS" || candidate.sourceKind === "NOTIFICATION") &&
          possibleDuplicates.transactionIds.length === 0 &&
          !possibleDuplicates.truncated;
        const assessmentReason = automaticallyConfirmed
          ? candidate.confidenceReason
          : possibleDuplicates.transactionIds.length > 0 ||
              possibleDuplicates.truncated
            ? "possible_duplicate_requires_review"
            : candidate.confidenceReason;
        const description = [
          candidate.alertKind && candidate.alertKind !== "TRANSACTION"
            ? `Alert classification: ${candidate.alertKind.toLowerCase()}.`
            : null,
          classification !== "PAYMENT"
            ? `Transaction classification: ${classification.toLowerCase()}.`
            : null,
          assessmentReason
            ? `Capture assessment: ${assessmentReason.replaceAll("_", " ")}.`
            : null,
        ].filter((part): part is string => part !== null).join(" ");
        const suggestedCategory = candidate.suggestedCategory
          ? await transactionClient.category.findFirst({
              where: {
                userId,
                name: candidate.suggestedCategory,
              },
              select: { id: true },
            })
          : null;
        const transaction = await transactionClient.transaction.create({
          data: {
            userId,
            externalId,
            sourceKind: candidate.sourceKind,
            ...(suggestedCategory ? { categoryId: suggestedCategory.id } : {}),
            merchant: candidate.merchant,
            description: description || null,
            amount: new Prisma.Decimal(String(candidate.amount)),
            type: candidate.type,
            classification,
            sourceReferenceHash,
            reviewStatus: automaticallyConfirmed ? "CONFIRMED" : "NEEDS_REVIEW",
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
        possibleDuplicateMatchesTruncated: result.possibleDuplicates.truncated,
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
        possibleDuplicateMatchesTruncated: possibleRacedDuplicates.truncated,
      });
    }
  }

  return privateJson({ results });
}

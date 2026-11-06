ALTER TYPE "TransactionReviewStatus" ADD VALUE 'REJECTED';
CREATE TYPE "TransactionReviewActionType" AS ENUM ('CONFIRM', 'REJECT', 'CORRECT', 'REVIEW_LATER');

CREATE UNIQUE INDEX "Transaction_id_userId_key" ON "Transaction"("id", "userId");

CREATE TABLE "TransactionReviewAction" (
    "id" TEXT NOT NULL,
    "transactionId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "action" "TransactionReviewActionType" NOT NULL,
    "idempotencyKey" VARCHAR(128) NOT NULL,
    "reason" VARCHAR(240),
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "TransactionReviewAction_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "TransactionReviewAction_transactionId_userId_fkey"
        FOREIGN KEY ("transactionId", "userId")
        REFERENCES "Transaction"("id", "userId")
        ON DELETE CASCADE ON UPDATE CASCADE
);

CREATE UNIQUE INDEX "TransactionReviewAction_userId_idempotencyKey_key"
    ON "TransactionReviewAction"("userId", "idempotencyKey");
CREATE INDEX "TransactionReviewAction_transactionId_userId_createdAt_idx"
    ON "TransactionReviewAction"("transactionId", "userId", "createdAt");

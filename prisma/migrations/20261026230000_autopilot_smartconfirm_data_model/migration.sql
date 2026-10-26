CREATE TYPE "TransactionReviewStatus" AS ENUM ('CONFIRMED', 'NEEDS_REVIEW');
CREATE TYPE "TransactionSourceKind" AS ENUM ('SMS', 'NOTIFICATION', 'STATEMENT_IMPORT', 'MANUAL');

ALTER TABLE "Transaction"
ADD COLUMN "reviewStatus" "TransactionReviewStatus" NOT NULL DEFAULT 'CONFIRMED',
ADD COLUMN "sourceKind" "TransactionSourceKind",
ADD COLUMN "sourceTransactionAt" TIMESTAMPTZ(3),
ADD COLUMN "sourceTransactionAtOriginal" TEXT,
ADD COLUMN "detectedAt" TIMESTAMPTZ(3),
ADD COLUMN "locationLatitude" DECIMAL(9,6),
ADD COLUMN "locationLongitude" DECIMAL(9,6),
ADD COLUMN "locationCapturedAt" TIMESTAMPTZ(3);

ALTER TABLE "Transaction"
ADD CONSTRAINT "Transaction_location_coordinates_check"
CHECK (
  ("locationLatitude" IS NULL AND "locationLongitude" IS NULL)
  OR (
    "locationLatitude" IS NOT NULL
    AND "locationLongitude" IS NOT NULL
    AND "locationLatitude" BETWEEN -90 AND 90
    AND "locationLongitude" BETWEEN -180 AND 180
  )
);

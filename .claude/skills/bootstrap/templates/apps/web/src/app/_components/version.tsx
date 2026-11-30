"use client";

import { catchError } from "next/error";

import { Commit } from "./commit";

// catchError passes redirect() and notFound() on to Next.js, which a hand-written boundary would catch.
// The version is for the owner, so a failed read renders nothing.
const VersionErrorBoundary = catchError(() => null);

export function Version() {
  return (
    <VersionErrorBoundary>
      <Commit />
    </VersionErrorBoundary>
  );
}

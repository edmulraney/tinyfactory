"use client";

import { catchError } from "next/error";

import { Commit } from "./commit";

// The version is for the owner, so a failed read renders nothing (decisions S692a).
const VersionErrorBoundary = catchError(() => null);

export function Version() {
  return (
    <VersionErrorBoundary>
      <Commit />
    </VersionErrorBoundary>
  );
}

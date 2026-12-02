import type { ReactNode } from "react";

type ErrorMessageProps = { children: ReactNode };

export function ErrorMessage({ children }: ErrorMessageProps) {
  return (
    <p role="alert" className="text-sm text-destructive">
      {children}
    </p>
  );
}

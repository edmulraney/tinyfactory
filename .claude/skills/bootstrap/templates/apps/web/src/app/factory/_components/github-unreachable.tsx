import { ErrorMessage } from "./error-message";
import { Button } from "@/components/ui/button";

type GitHubUnreachableProps = { onRetry: () => void };

export function GitHubUnreachable({ onRetry }: GitHubUnreachableProps) {
  return (
    <div className="flex flex-col items-start gap-3">
      <ErrorMessage>GitHub could not be read.</ErrorMessage>
      <Button variant="outline" onClick={onRetry}>
        Retry
      </Button>
    </div>
  );
}

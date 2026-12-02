import Markdown from "react-markdown";
import remarkGfm from "remark-gfm";

import type { ConversationMessage } from "@/domain/factory";

type OperatorMessageProps = { message: ConversationMessage };

/** One message: the owner's as written, or the operator's answer as Markdown, with what it did and why it stopped short. */
export function OperatorMessage({ message: { from, text, actions, error } }: OperatorMessageProps) {
  return (
    <li className="flex flex-col gap-1.5">
      <p className="text-xs font-medium text-muted-foreground">{from === "owner" ? "You" : "Operator"}</p>
      {from === "owner" ? (
        <p className="text-sm whitespace-pre-wrap">{text}</p>
      ) : (
        // react-markdown renders no HTML a reply holds, only Markdown: GitHub's text reaches the reply through the model.
        <div className="flex flex-col gap-2 text-sm break-words [&_a]:underline [&_a]:underline-offset-4 [&_code]:font-mono [&_ol]:list-decimal [&_ol]:pl-5 [&_pre]:overflow-x-auto [&_table]:block [&_table]:overflow-x-auto [&_ul]:list-disc [&_ul]:pl-5">
          <Markdown remarkPlugins={[remarkGfm]}>{text}</Markdown>
        </div>
      )}
      {actions.length > 0 && (
        <ul aria-label="What the operator did" className="flex flex-col gap-0.5 text-xs text-muted-foreground">
          {actions.map((action, i) => (
            <li key={i}>{action}</li>
          ))}
        </ul>
      )}
      {error && <p className="text-sm text-destructive">{error}</p>}
    </li>
  );
}

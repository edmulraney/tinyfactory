# transcript($file): a saved session's id and its requests to the model, for measures.sh and metrics.sh to count the
# same turns (#869). Claude Code prints a message for each block of a reply, each with that request's usage, so a request
# is counted once by its message id. A transcript that continues an earlier session holds the same session id.
def transcript($file):
  (if type == "array" then . else [.] end) as $all
  | {session: (first($all[] | select(.type == "system" and .subtype == "init") | .session_id) // $file),
     requests: [$all[] | select(.type == "assistant" and .message.usage != null and .message.id != null)
                | {id: .message.id,
                   read: (.message.usage | (.input_tokens // 0) + (.cache_creation_input_tokens // 0) + (.cache_read_input_tokens // 0))}]};

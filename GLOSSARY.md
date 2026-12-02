# Glossary

The domain language of the factory: use these names everywhere, in code, tickets and skills. Add a row before introducing a new concept.

| Term | Meaning |
|---|---|
| Project | A repository that `npx tinyfactory` set up |
| Owner | The GitHub account that owns the repository |
| Ticket | A GitHub issue written to a template. The `ready` label starts its build |
| Manifest | The list of paths the factory owns in every project |
| Seed | A template a project edits after setup |
| Fix round | A fresh session that fixes a pull request after a failed check or review |
| Retro | The agent that finds the cause of what went wrong in the factory's work, such as a fix round, a failed workflow run or a defect met in use, and may propose a change to the factory |
| Slot | One of the limited number of tickets the factory builds at once, which `in-progress.sh` counts and the repository variable `IN_PROGRESS_LIMIT` sets. A ticket takes a slot when its build starts |
| Factory console | The pages at `/factory` of a project's app where the owner follows the factory: Needs me, In progress, and Cost and time, beside the operator's panel |
| Needs me | What waits for the owner in the factory console: pull requests, ideas, flagged tickets and retro proposals |
| Operator | The agent the owner talks to in the factory console's panel, which reads the factory and files, comments on, labels and starts tickets as the owner |
| Conversation | An issue labelled `console` that holds the owner's messages to the operator and its replies; no ticket. "New conversation" closes it |

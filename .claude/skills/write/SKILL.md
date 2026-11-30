---
name: write
description: The kind of document to choose, and the numbered patterns to cut from anything written. `TASTE.md` imports it into every session.
disable-model-invocation: true
---

# Writing

Write the shortest text that lets the next reader act. These rules apply to everything written, code comments and commit messages included.

## Choose the kind of document first

A document is one kind. When it needs two, split it and link one to the other.

- **How-to:** the steps to one goal, for a reader who knows the basics. It holds only actions, each condition before the step it guards. A skill is a how-to.
- **Reference:** facts to look up, such as a glossary, a list of files or a script's usage. It describes and never argues, and it follows the shape of the thing it describes.
- **Explanation:** why one bounded thing is as it is: the constraint, the decision, what was tried. Opinion goes here and nowhere else.

## Patterns to cut

A review cites a pattern by its number. A pattern keeps its number, and a deleted pattern leaves its number unused.

1. Cut a line no agent needs to do its work well, to avoid a mistake or to save tokens. Move a fact that only some tasks need to the document those tasks read.
2. Cut a sentence that says nothing particular to its subject: one that could stand unchanged in another project's documents.
3. Use the word an engineer would say out loud, and invent none. Write the real name of a file, command or flag, not a description of it.
4. Give one thing one name, the name of what it is, and keep it.
5. Use a list or a table where it does a paragraph's job, with one line for each thing a file lists.
6. Say the thing itself, and never point at it: no "see below", "as follows" or "the steps above".
7. Write one idea in each sentence, in the active voice, with its articles and verbs. Write words, not an arrow, "w/" or "e.g.".
8. Write a number with what it measures, and with its limit when there is one: "a contrast ratio of 5.5:1, where the standard asks for 4.5:1", never "(5.5:1)" alone.
9. Name the failure, the mechanism or the number, not a vague effect: "a renamed column fails the build", not "schema changes can cause issues".
10. Cut filler: write "to" for "in order to", and cut "it is important to note that", "note that", "simply" and "please".
11. Use the plain word: "use", not "utilize" or "leverage"; "is", not "serves as"; "also", not "additionally". Cut "crucial", "robust", "seamless" and "comprehensive".
12. Cut a trailing "-ing" phrase that adds no fact, such as ", ensuring the build passes".
13. Use the literal word, not a metaphor: no "surface", "harness", "primitive" or "north star", and no code that "wants" or "knows".
14. Cut "not just X, but Y", a list padded to three, and "from X to Y" where X and Y sit on no scale.
15. Hedge once at most, with "may".
16. Cut a closing line that repeats what came before or states no plan or fact.
17. Point "it", "this" and "which" at one named thing, never at a whole clause.
18. Cut a greeting, praise or offer to the reader: "Great question", "I hope this helps", "Let me know if".

When a rule makes a sentence worse, leave the sentence.

# Filing the slices

1. **Change the slices** as the owner answered.
2. **File each slice, in order.** Pick its type and write its title and body as steps 1, 2, 4, 5 and 6 of the `ticket` skill say, in `.refine/<slice>.md`.
   - File each criterion as you believe it should read: you cannot change a filed ticket.
   - An Initiative's "Scope" holds what is in, what is out and each decision of yours the engineer cannot read from the criteria; it restates no criterion.
   - Its "States" rows are the map's, and the journey file's, for its screens, each screen and state worded as there; a row another slice builds says "unchanged". It lists `product/journeys/<name>.md` under "Docs to update": the first slice writes the journey there, and later ones update it. `file-slice.sh` rejects any other.
   - The body holds a line `After #<n>` on its own for each earlier slice whose code, table, screen, behaviour or finding it needs; slices that only change the same file get none. #584's eleven slices, filed as one chain, made about eight hours of builds in order, where they were four independent chains that could run side by side.
   - A slice whose screen Dara designed says in its body that it builds that design, with the address of its HTML file from her latest comment.
   - `.tinyfactory/scripts/file-slice.sh <idea> <type> "<title>" .refine/<slice>.md` files the ticket, says so on the idea and prints the ticket's number, or prints what its template rejects. Never file a slice the idea already says was filed.
3. **Say what you filed,** with `propose.sh`: one comment listing the tickets in order, what the owner answered and what that changed, and each criterion you corrected and why. It leaves the owner no criterion to read or correct. Only where you cannot tell what one should say, file your best reading and ask the owner to answer in a comment on that ticket, which its engineer reads.

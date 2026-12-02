// Lines a person reads past: the link that closes the ticket, and the line saying what wrote it.
const BOILERPLATE = /^(closes #\d+|🤖 generated with .*)$/i;

/**
 * The paragraphs of `markdown` as plain text, with its headings and the lines nobody reads for the
 * point left out. With `section`, those of the section under the heading `## <section>` alone.
 */
export function summarise(markdown: string, section?: string): string[] {
  let lines = markdown.replace(/<!--[\s\S]*?-->/g, "").split(/\r?\n/);
  if (section) {
    const start = lines.findIndex((line) => line.trim() === `## ${section}`);
    if (start >= 0) {
      const after = lines.slice(start + 1);
      const end = after.findIndex((line) => /^#{1,2} /.test(line));
      lines = end >= 0 ? after.slice(0, end) : after;
    }
  }
  return lines
    .filter((line) => !/^#+ /.test(line))
    .join("\n")
    .split(/\n\s*\n/)
    .map((paragraph) => paragraph.trim())
    .filter((paragraph) => paragraph && !BOILERPLATE.test(paragraph));
}

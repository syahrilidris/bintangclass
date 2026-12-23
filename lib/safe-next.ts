/** Only allow redirects to paths on this site. */
export function safeNext(next: unknown, fallback = '/app'): string {
  // Browsers read a backslash as a slash, so "/\\evil.com" would leave the site too.
  return typeof next === 'string' && next.startsWith('/') && !next.startsWith('//') && !next.includes('\\') ? next : fallback
}

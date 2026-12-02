const USD = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" });

/** Dollars to the cent, as "$1,204.50". */
export const usd = (amount: number) => USD.format(amount);

/** A span of time in its two largest units, as "1d 3h", "3h 41m" or "12m". */
export function duration(seconds: number): string {
  const minutes = Math.floor(seconds / 60);
  const [days, hours] = [Math.floor(minutes / 1440), Math.floor(minutes / 60) % 24];
  if (days > 0) return `${days}d ${hours}h`;
  if (hours > 0) return `${hours}h ${minutes % 60}m`;
  return `${minutes}m`;
}

/**
 * Which calendar day an instant belongs to, for the person rather than the
 * machine.
 *
 * Vercel runs in UTC and the owner does not. Reading a date off a UTC clock
 * files everything between midnight and 02:00 under yesterday, and shifts the
 * logical day's 03:00 cutoff to 05:00 in summer — so the browser's totals and
 * the phone's, which both use local time, disagreed with the server's.
 *
 * There is no time zone on the account, so this is one setting for the
 * deployment. Imports nothing, so it can be tested as arithmetic.
 */
export const APP_TIME_ZONE = process.env.APP_TIME_ZONE?.trim() || "Europe/Berlin";

const HOUR_MS = 3_600_000;
const formats = new Map<string, Intl.DateTimeFormat>();

/** The wall clock in [timeZone] at [instant], written as if it were UTC. */
function wallClock(instant: number, timeZone: string): number {
  let format = formats.get(timeZone);
  if (!format) {
    format = new Intl.DateTimeFormat("en-US", {
      timeZone,
      hourCycle: "h23",
      year: "numeric",
      month: "numeric",
      day: "numeric",
      hour: "numeric",
      minute: "numeric",
      second: "numeric",
    });
    formats.set(timeZone, format);
  }
  const part: Record<string, number> = {};
  for (const { type, value } of format.formatToParts(instant)) {
    part[type] = Number(value);
  }
  return Date.UTC(
    part.year,
    part.month - 1,
    part.day,
    part.hour,
    part.minute,
    part.second,
  );
}

/** "YYYY-MM-DD" on the calendar in [timeZone]. */
export function zonedDateKey(instant: Date, timeZone = APP_TIME_ZONE): string {
  return new Date(wallClock(instant.getTime(), timeZone))
    .toISOString()
    .slice(0, 10);
}

/** The logical day an instant counts towards: before [dayStartHour] it is
 *  still the previous one. */
export function zonedLogicalDay(
  instant: Date,
  dayStartHour: number,
  timeZone = APP_TIME_ZONE,
): string {
  const wall = wallClock(instant.getTime(), timeZone) - dayStartHour * HOUR_MS;
  return new Date(wall).toISOString().slice(0, 10);
}

/** The instant [hour] o'clock strikes on [dateKey] in [timeZone]. */
export function zonedDayStart(
  dateKey: string,
  hour: number,
  timeZone = APP_TIME_ZONE,
): Date {
  const wall = Date.parse(`${dateKey}T00:00:00.000Z`) + hour * HOUR_MS;
  // The offset depends on the instant being looked for. Guess, then correct
  // once with the offset that holds at the guess, which settles it on every
  // day including the two a year the clocks change.
  let instant = wall;
  for (let pass = 0; pass < 2; pass++) {
    const offset = wallClock(instant, timeZone) - instant;
    instant = wall - offset;
  }
  return new Date(instant);
}

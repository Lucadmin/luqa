/** Records what would have been pushed to Google Calendar. */
export const pushed = [];
export async function pushEntryCreate(...args) {
  pushed.push(["create", ...args]);
}
export async function pushEntryUpdate(...args) {
  pushed.push(["update", ...args]);
}
export async function pushEntryDelete(...args) {
  pushed.push(["delete", ...args]);
}

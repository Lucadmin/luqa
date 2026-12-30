/** Who the browser session belongs to, as far as a test is concerned. */
let userId = null;
export function signInAs(id) {
  userId = id;
}
export async function getUserId() {
  return userId;
}

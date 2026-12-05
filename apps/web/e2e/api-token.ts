/**
 * The API token the web app under test sends to the stub of the server: the
 * Playwright config passes it to the app as SERVER_API_TOKEN, and the stub
 * accepts only it. A fixed test value, never a real token.
 */
export const serverApiToken = "e2e-web-api-token-0123456789abcdef";

// googleapis wrappers + error mapping.

// Wspólny import z googleapis dodaje do paczki także klientów nieużywanych usług.
import { OAuth2Client } from "google-auth-library";
import { gmail, type gmail_v1 } from "googleapis/build/src/apis/gmail/index.js";
import { calendar, type calendar_v3 } from "googleapis/build/src/apis/calendar/index.js";
import { drive, type drive_v3 } from "googleapis/build/src/apis/drive/index.js";
import { docs, type docs_v1 } from "googleapis/build/src/apis/docs/index.js";
import { sheets, type sheets_v4 } from "googleapis/build/src/apis/sheets/index.js";
import { slides, type slides_v1 } from "googleapis/build/src/apis/slides/index.js";
import { MCGoogleError, MCPToolError } from "../types.js";

function credentials(accessToken: string): OAuth2Client {
  const auth = new OAuth2Client();
  auth.setCredentials({ access_token: accessToken });
  return auth;
}

export function createGmailClient(accessToken: string): gmail_v1.Gmail {
  return gmail({ version: "v1", auth: credentials(accessToken) });
}

export function createCalendarClient(accessToken: string): calendar_v3.Calendar {
  return calendar({ version: "v3", auth: credentials(accessToken) });
}

export function createDriveClient(accessToken: string): drive_v3.Drive {
  return drive({ version: "v3", auth: credentials(accessToken) });
}

export function createDocsClient(accessToken: string): docs_v1.Docs {
  return docs({ version: "v1", auth: credentials(accessToken) });
}

export function createSheetsClient(accessToken: string): sheets_v4.Sheets {
  return sheets({ version: "v4", auth: credentials(accessToken) });
}

export function createSlidesClient(accessToken: string): slides_v1.Slides {
  return slides({ version: "v1", auth: credentials(accessToken) });
}

/**
 * Maps googleapis errors to MCPToolError with proper taxonomy.
 * Wrap every Google API call in this to get consistent errors up the stack.
 */
export async function callGoogleApi<T>(label: string, fn: () => Promise<T>): Promise<T> {
  try {
    return await fn();
  } catch (err: unknown) {
    throw mapGoogleError(label, err);
  }
}

function mapGoogleError(label: string, err: unknown): MCPToolError {
  const anyErr = err as { code?: number; status?: number; message?: string; errors?: unknown[] };
  const status = anyErr.code ?? anyErr.status;
  const message = anyErr.message ?? String(err);

  if (status === 401) {
    return new MCPToolError(
      MCGoogleError.TOKEN_EXPIRED,
      `${label}: HTTP 401 — access token rejected, likely expired or revoked`,
      err,
    );
  }
  if (status === 403) {
    if (message.toLowerCase().includes("insufficient")) {
      return new MCPToolError(
        MCGoogleError.PERMISSION_DENIED,
        `${label}: HTTP 403 — insufficient OAuth scope. Reconnect via plugin with fresh consent.`,
        err,
      );
    }
    return new MCPToolError(
      MCGoogleError.PERMISSION_DENIED,
      `${label}: HTTP 403 — ${message}`,
      err,
    );
  }
  if (status === 429) {
    return new MCPToolError(
      MCGoogleError.RATE_LIMITED,
      `${label}: HTTP 429 — Google API rate limit. Retry with backoff.`,
      err,
    );
  }
  if (typeof status === "number" && status >= 500) {
    return new MCPToolError(
      MCGoogleError.NETWORK_ERROR,
      `${label}: HTTP ${status} — Google server error (transient, retry may succeed)`,
      err,
    );
  }
  if (message.toLowerCase().includes("quota")) {
    return new MCPToolError(MCGoogleError.QUOTA_EXCEEDED, `${label}: ${message}`, err);
  }
  return new MCPToolError(
    MCGoogleError.UNKNOWN,
    `${label}: ${message}`,
    err,
  );
}

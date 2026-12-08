import { NextResponse } from "next/server";
import { getAccessToken } from "@/lib/auth/sessions";

/**
 * Hands the browser a short-lived database token for the signed-in person, which Realtime and
 * client-side queries use so row-level security applies to them. It only answers same-origin requests.
 */
export async function GET(request: Request) {
  const site = request.headers.get("sec-fetch-site");
  if (site && site !== "same-origin" && site !== "none") {
    return NextResponse.json({ error: "Forbidden" }, { status: 403 });
  }
  const access = await getAccessToken();
  return NextResponse.json(
    { token: access?.token ?? null, expiresAt: access?.expiresAt ?? null },
    { headers: { "Cache-Control": "no-store" } },
  );
}

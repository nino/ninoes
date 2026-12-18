import type { LoaderFunctionArgs } from "react-router";

/**
 * The Lean service that builds the feed (`lean/`). It runs next to this server
 * on the same machine and listens on localhost only; see `scripts/start.sh`.
 */
const daysSinceUrl = process.env.DAYS_SINCE_URL ?? "http://127.0.0.1:3001";

/**
 * `/calendar?title=…&start_date=YYYY-MM-DD&interval=N` — a "days since" feed
 * with an event every `interval` days. Validation and the feed itself are in
 * Lean (`lean/DaysSince/Calendar.lean`); this loader forwards the query and
 * adds the caching header.
 */
export const loader = async ({ request }: LoaderFunctionArgs): Promise<Response> => {
   // Re-encoding through URLSearchParams percent-encodes characters such as `\`
   // that browsers send raw but Lean's strict URI parser rejects.
   const query = new URLSearchParams(new URL(request.url).searchParams).toString();

   let upstream: Response;
   try {
      upstream = await fetch(`${daysSinceUrl}/calendar?${query}`, {
         signal: AbortSignal.timeout(5000),
      });
   } catch {
      return new Response("The calendar service isn’t responding.", { status: 502 });
   }

   const headers = new Headers({
      "Content-Type":
         upstream.headers.get("Content-Type") ?? "text/plain; charset=utf-8",
   });
   if (upstream.ok) headers.set("Cache-Control", "public, max-age=86400");
   return new Response(await upstream.text(), { status: upstream.status, headers });
};

import { afterEach, expect, test } from "bun:test";
import type { LoaderFunctionArgs } from "react-router";
import { loader } from "./calendar-ics";

const realFetch = globalThis.fetch;

afterEach(() => {
   globalThis.fetch = realFetch;
});

function stubFetch(
   handler: (url: string) => Response | Promise<Response>,
): Array<string> {
   const urls: Array<string> = [];
   globalThis.fetch = Object.assign(
      async (input: string | URL | Request): Promise<Response> => {
         const url = input instanceof Request ? input.url : input.toString();
         urls.push(url);
         return handler(url);
      },
      { preconnect: realFetch.preconnect },
   );
   return urls;
}

function load(url: string): Promise<Response> {
   return loader({ request: new Request(url) } as unknown as LoaderFunctionArgs);
}

test("forwards the query to the Lean service and adds the caching header", async () => {
   const urls = stubFetch(
      () =>
         new Response("BEGIN:VCALENDAR\r\n", {
            headers: { "Content-Type": "text/calendar; charset=utf-8" },
         }),
   );
   const response = await load(
      "https://ninoes.fly.dev/calendar?title=a+b%5Cc&start_date=2024-02-01&interval=7",
   );
   expect(urls).toEqual([
      "http://127.0.0.1:3001/calendar?title=a+b%5Cc&start_date=2024-02-01&interval=7",
   ]);
   expect(response.status).toBe(200);
   expect(response.headers.get("Content-Type")).toBe("text/calendar; charset=utf-8");
   expect(response.headers.get("Cache-Control")).toBe("public, max-age=86400");
   expect(await response.text()).toBe("BEGIN:VCALENDAR\r\n");
});

test("percent-encodes characters the browser sent raw", async () => {
   const urls = stubFetch(() => new Response(""));
   await load("http://localhost/calendar?title=a\\b&start_date=2024-02-01&interval=7");
   expect(urls[0]).toContain("title=a%5Cb");
});

test("passes validation errors through without caching them", async () => {
   stubFetch(() => Response.json({ errors: "title is required" }, { status: 400 }));
   const response = await load("http://localhost/calendar");
   expect(response.status).toBe(400);
   expect(response.headers.get("Cache-Control")).toBeNull();
   expect(await response.json()).toEqual({ errors: "title is required" });
});

test("answers 502 when the Lean service is down", async () => {
   stubFetch(() => Promise.reject(new TypeError("connection refused")));
   const response = await load("http://localhost/calendar?title=x");
   expect(response.status).toBe(502);
});

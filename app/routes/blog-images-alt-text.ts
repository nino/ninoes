import { writeAltText } from "~/server/alt-text.server";
import {
   BlogImageError,
   readStoredFile,
   requireNino,
} from "~/server/blog-images.server";
import { AltTextRequestSchema } from "~/utils/blog-images";
import type { Route } from "./+types/blog-images-alt-text";

/**
 * Takes `{ storage, key }` for a JPEG or PNG that /blog-images uploaded and
 * returns `{ alt }`, written by Claude. Nino only.
 */
export async function action({ request }: Route.ActionArgs): Promise<Response> {
   await requireNino(request);
   const parsed = AltTextRequestSchema.safeParse(await request.json().catch(() => null));
   if (!parsed.success) return Response.json({ error: "Bad request" }, { status: 400 });
   try {
      const alt = await writeAltText(await readStoredFile(parsed.data));
      return Response.json({ alt }, { headers: { "Cache-Control": "no-store" } });
   } catch (error) {
      if (!(error instanceof BlogImageError)) console.error(error);
      const message =
         error instanceof BlogImageError ? error.message : "Couldn’t write alt text.";
      return Response.json({ error: message }, { status: 502 });
   }
}

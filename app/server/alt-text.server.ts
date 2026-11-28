import { betaZodOutputFormat } from "@anthropic-ai/sdk/helpers/beta/zod";
import { z } from "zod";
import { getAnthropic } from "./anthropic.server";

const AltTextSchema = z.object({
   alt: z.string().describe("The alt text, without quotation marks."),
});

const system = `You write alt text for photos in posts on ninoan.com, a personal blog.

You get one photo. Write the alt text a screen reader would read out in its place.

- Describe what someone reading the post would want to know: the subject, what's happening, and any detail that stands out. Leave out what doesn't matter.
- One sentence, or two short ones at most. Aim for under 150 characters.
- Don't start with "Image of", "Photo of" or "Picture of"; say it's a photo only if that matters, such as a screenshot or a drawing.
- Name text that's legible and relevant, but don't transcribe long passages.
- Don't guess at who people are, or at their feelings beyond what's plain to see.
- Write British English, plainly, without flourishes.`;

/** Alt text for an image, written by Claude Sonnet 5.5. */
export async function writeAltText(image: {
   bytes: Uint8Array;
   contentType: string;
}): Promise<string> {
   if (image.contentType !== "image/jpeg" && image.contentType !== "image/png") {
      throw new Error(`Can't describe ${image.contentType}`);
   }
   const response = await getAnthropic().beta.messages.parse({
      model: "claude-sonnet-5-5",
      max_tokens: 16000,
      // If the model declines, the API retries on a fallback model in the same call.
      betas: ["server-side-fallback-2026-07-01"],
      fallbacks: "default",
      output_config: { effort: "low", format: betaZodOutputFormat(AltTextSchema) },
      system,
      messages: [
         {
            role: "user",
            content: [
               {
                  type: "image",
                  source: {
                     type: "base64",
                     media_type: image.contentType,
                     data: Buffer.from(image.bytes).toString("base64"),
                  },
               },
               { type: "text", text: "Write alt text for this photo." },
            ],
         },
      ],
   });

   if (response.stop_reason === "refusal") {
      throw new Error(
         `Alt text refused (${response.stop_details?.category ?? "unknown"})`,
      );
   }
   const alt = response.parsed_output?.alt.trim();
   if (alt == null || alt === "") {
      throw new Error(`Alt text came back empty (${response.stop_reason})`);
   }
   return alt;
}

# The Lean service behind /calendar (lean/). Lean's executables link against
# glibc, so the final image is Bun's Debian slim one rather than Alpine.
FROM debian:bookworm-slim AS lean-build
RUN apt-get update \
   && apt-get install -y --no-install-recommends ca-certificates curl zstd \
   && rm -rf /var/lib/apt/lists/*
# Straight from the GitHub release named in lean-toolchain, so the toolchain is
# cached as its own layer and only rebuilt when the version changes.
COPY lean/lean-toolchain /tmp/lean-toolchain
RUN version="$(sed 's/.*:v//' /tmp/lean-toolchain)" \
   && curl -sSfL "https://github.com/leanprover/lean4/releases/download/v${version}/lean-${version}-linux.tar.zst" \
      | tar --zstd -x -C /opt \
   && mv "/opt/lean-${version}-linux" /opt/lean
ENV PATH=/opt/lean/bin:$PATH
COPY lean/ /lean/
WORKDIR /lean
# Also runs the #guard checks in DaysSince/Tests.lean; a failing one fails the build.
RUN lake build

FROM oven/bun:1.4.4-alpine AS development-dependencies-env
COPY package.json bun.lock /app/
WORKDIR /app
RUN bun install --frozen-lockfile

FROM oven/bun:1.4.4-alpine AS build-env
# Define build arguments
ARG VITE_SUPABASE_URL
ARG VITE_SUPABASE_ANON_KEY
ARG VITE_POSTHOG_KEY
ARG VITE_POSTHOG_HOST
# Only set for PR previews; see react-router.config.mts
ARG PREVIEW_HOST
# Set them as environment variables
ENV VITE_SUPABASE_URL=$VITE_SUPABASE_URL
ENV VITE_SUPABASE_ANON_KEY=$VITE_SUPABASE_ANON_KEY
ENV VITE_POSTHOG_KEY=$VITE_POSTHOG_KEY
ENV VITE_POSTHOG_HOST=$VITE_POSTHOG_HOST
COPY . /app/
COPY --from=development-dependencies-env /app/node_modules /app/node_modules
WORKDIR /app
RUN bun run build

FROM oven/bun:1.4.4-slim
ENV NODE_ENV=production
# Define build arguments again for the final stage
ARG VITE_SUPABASE_URL
ARG VITE_SUPABASE_ANON_KEY
ARG VITE_POSTHOG_KEY
ARG VITE_POSTHOG_HOST
# Set them as environment variables
ENV VITE_SUPABASE_URL=$VITE_SUPABASE_URL
ENV VITE_SUPABASE_ANON_KEY=$VITE_SUPABASE_ANON_KEY
ENV VITE_POSTHOG_KEY=$VITE_POSTHOG_KEY
ENV VITE_POSTHOG_HOST=$VITE_POSTHOG_HOST
COPY ./package.json bun.lock /app/
COPY --from=build-env /app/node_modules /app/node_modules
COPY --from=build-env /app/build /app/build
COPY --from=lean-build /lean/.lake/build/bin/days-since /usr/local/bin/days-since
COPY scripts/start.sh /app/scripts/start.sh
WORKDIR /app
CMD ["/app/scripts/start.sh"]

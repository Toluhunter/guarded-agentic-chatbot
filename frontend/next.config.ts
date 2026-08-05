import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  reactStrictMode: true,
  // Trimmed server bundle for the Dockerfile's "runner" stage, so it only needs to copy
  // .next/standalone rather than the full node_modules tree.
  output: "standalone",
  // Native file-watching doesn't see changes through the docker-compose bind mount (see
  // frontend/Dockerfile's "dev" stage), so poll instead, harmless outside Docker too.
  watchOptions: {
    pollIntervalMs: 500,
  },
  // Next's dev-server cross-origin check compares against the Origin header's hostname only
  // (port stripped, see node_modules/next/dist/server/lib/router-utils/block-cross-site-dev.js),
  // so entries here must be bare hostnames, never host:port. "localhost" is already allowed by
  // Next's own hardcoded default; "127.0.0.1" is not, and docker-compose's port mapping (3000
  // inside the container, 3100 on the host) means that's exactly what the browser sends.
  allowedDevOrigins: ["127.0.0.1"],
};

export default nextConfig;

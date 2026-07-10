export default defineNuxtConfig({
  ssr: true,
  compatibilityDate: "2025-01-01",
  devtools: { enabled: true },
  runtimeConfig: {
    databaseUrl: process.env.DATABASE_URL,
    redisUrl: process.env.REDIS_URL,
    jwtSecret: process.env.JWT_SECRET,
    public: {
      apiBase: process.env.NUXT_PUBLIC_API_BASE || "/api",
    }
  },
  nitro: {
    routeRules: {
      "/api/**": { cors: true }
    }
  }
});

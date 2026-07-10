export const config = {
  databaseUrl: process.env.DATABASE_URL,
  redisUrl: process.env.REDIS_URL,
  jwtSecret: process.env.JWT_SECRET,
  paymentToken: process.env.PAYMENT_TOKEN
};

console.log("Boot config", {
  databaseUrlSet: Boolean(process.env.DATABASE_URL),
  redisUrlSet: Boolean(process.env.REDIS_URL),
  paymentTokenSet: Boolean(process.env.PAYMENT_TOKEN),
  jwtSecretSet: Boolean(process.env.JWT_SECRET),
  nodeEnv: process.env.NODE_ENV || "development"
});
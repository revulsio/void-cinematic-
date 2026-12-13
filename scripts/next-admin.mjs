import { createInterface } from "node:readline/promises";
import { closeDatabase, createUser } from "../server/db.mjs";
import { hashPassword } from "../server/auth.mjs";

const input = createInterface({ input: process.stdin, output: process.stdout });
try {
  const email = (await input.question("Administrator email: ")).trim().toLowerCase();
  const name = (await input.question("Display name: ")).trim();
  const password = process.env.VOID_ADMIN_PASSWORD;
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254 || !name || name.length > 100
    || !password || password.length < 10 || password.length > 128) {
    throw new Error("Provide a valid email, name, and VOID_ADMIN_PASSWORD (10–128 characters).");
  }
  const user = await createUser({ email, name, password: await hashPassword(password), admin: true });
  if (!user) throw new Error("An account already exists with this email.");
  console.log("Administrator created.");
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
} finally {
  input.close();
  await closeDatabase();
}

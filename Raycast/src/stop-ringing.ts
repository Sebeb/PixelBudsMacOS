import { run } from "./bridge";

export default async function command() {
  await run("stop-ringing");
}

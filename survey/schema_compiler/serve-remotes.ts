// Serves the suite's remotes/ at http://localhost:1234/, as the suite expects.
const suite = process.env.JSON_SCHEMA_TEST_SUITE;
if (!suite) throw new Error("set JSON_SCHEMA_TEST_SUITE to a JSON-Schema-Test-Suite checkout");
const root = `${suite}/remotes`;
Bun.serve({
  port: 1234,
  async fetch(req) {
    const path = new URL(req.url).pathname;
    const file = Bun.file(root + path);
    return (await file.exists()) ? new Response(file) : new Response("not found", { status: 404 });
  },
});
console.log("serving remotes on 1234");

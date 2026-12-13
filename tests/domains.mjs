// Run from repository root with node --test tests/domains.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";

const html = readFileSync("index.html","utf8");
const script = html.split("<script>")[1].split("</script>")[0];
const normalize = runInNewContext(script.slice(script.indexOf("function normalize("),script.indexOf("function add(")) + "\nnormalize", {URL});

test("Extract host, keep subdomain, support IDN", () => {
  assert.equal(normalize("https://WWW.Example.org:443/watch?id=1"), "www.example.org");
  assert.equal(normalize("example.org."), "example.org");
  assert.equal(normalize("пример.рф"), "xn--e1afmkfd.xn--p1ai");
});
test("Reject unsupported and malformed input", () => {
  for (const item of ["","localhost","127.0.0.1","*.example.org","a..org","-bad.org",
    "example.org;echo","https://user:pass@example.org","<script>","ftp://example.org",
    "a".repeat(64)+".org","a b.org"]) assert.throws(()=>normalize(item), "Input: "+item);
});

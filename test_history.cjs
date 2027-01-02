// Run the production history code offline with node --test test_history.cjs.
const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

process.env.TZ = "America/Los_Angeles";
const html = fs.readFileSync(path.join(__dirname, "index.html"), "utf8");
const fragment = html
  .split("<!-- dotmail:history -->")[1]
  .split("<!-- /dotmail:history -->")[0];
const source = fragment.match(/<script>([\s\S]*?)<\/script>/)[1];
const history = vm.runInNewContext(source + "\nMailHistory");
const cleaners = html.match(
  /const receiptRequest\s*=[\s\S]*?(?=function receiptState\()/,
)[0];
const { cleanText, ack, receiptRequest } = vm.runInNewContext(
  cleaners + "\n({cleanText,ack,receiptRequest})",
);

const at = (day, hour = 12) => +new Date(2026, 2, day, hour);
const message = (id, mine, text, options = {}) => ({
  gmailId: id,
  mid: "<" + id + "@example.org>",
  mine,
  text,
  date: at(6),
  ...options,
});
const thread = (...messages) => ({
  id: "t",
  title: "Location budget",
  messages,
});
const collect = (t) => history.exchanges([t], cleanText, ack);

test("Reply headers take priority over adjacency, and receipts and quotes stay out of cards", () => {
  const budget = message("q", true, "Budget?\n" + receiptRequest);
  const receipt = message(
    "r",
    false,
    "Dot received this.\n\nOn Monday Dot wrote:\n> Budget?",
    { parent: budget.mid },
  );
  const other = message("other", true, "When?");
  const answer = message(
    "a",
    false,
    "$320 left.\r\n\r\nOn Monday Dot wrote:\r\n> Budget?",
    { parent: budget.mid },
  );
  const orphan = message("o", false, "Go at dusk.", {
    parent: "<missing@example.org>",
  });
  const { items, byId } = collect(
    thread(budget, receipt, other, answer, orphan),
  );
  assert.equal(items.length, 3);
  assert.equal(byId.has("r"), false);
  assert.equal(byId.get("a").q, "Budget?");
  assert.equal(byId.get("a").a, "$320 left.");
  assert.equal(byId.get("o").q, "");
  assert.ok(items.includes(byId.get("other")));
  assert.ok(!items.includes(byId.get("q")));
});

test("Cross-midnight exchanges stay on both days even after a newer reply and draft", () => {
  const question = message("question", true, "When?", { date: at(6, 23) });
  const answer = message("answer", false, "At dusk.", { date: at(7, 1) });
  const t = thread(question, answer);
  const original = collect(t).items[0];
  t.messages.push(message("new", true, "Where?", { date: at(9) }));
  t.updated = at(20);
  const { items, byId } = collect(t);
  const days = history.buckets(items, 0);
  assert.deepEqual(
    Array.from(days, (g) => g.date),
    [at(9, 0), at(7, 0), at(6, 0)],
  );
  assert.equal(byId.get(original.id).a, "At dusk.");
  assert.equal(byId.get(original.id).q, "When?");
  assert.ok(byId.get(original.id).later);
  assert.ok(byId.get("question").answered);
});

test("Day, Monday week, month, and year use local dates across spring DST", () => {
  assert.equal(at(9, 0) - at(8, 0), 23 * 3600000);
  const rows = [
    at(9),
    at(8, 23),
    at(8, 1),
    at(7),
    +new Date(2026, 1, 19),
    +new Date(2025, 11, 31),
  ].map((date) => ({ date }));
  assert.deepEqual(
    [0, 1, 2, 3].map((level) => history.buckets(rows, level).length),
    [5, 4, 3, 2],
  );
  assert.equal(history.start(at(8, 23), 1), at(2, 0));
  assert.equal(history.start(at(9), 1), at(9, 0));
  assert.equal(history.start(at(8, 23), 2), at(1, 0));
  assert.equal(history.start(at(9), 3), +new Date(2026, 0, 1));
});

test("Search anchors an older matching answer and ignores quoted copies and receipts", () => {
  const t = thread(
    message("a", false, "Long text ".repeat(30) + "PIER permit cost $320."),
    message(
      "b",
      false,
      "Pier lights.\nOn Monday Dot wrote:\n> PIER permit cost $320.",
      { date: at(7) },
    ),
    message("r", false, "Dot received this.", { date: at(8) }),
  );
  const result = history.match(t, ["pier", "permit"], cleanText, ack);
  assert.equal(result.id, "a");
  assert.match(result.snippet, /PIER permit/);
  assert.ok(result.snippet.length < 160);
  assert.ok(!history.match(t, ["received"], cleanText, ack));
  assert.ok(!history.match(t, [""], cleanText, ack));
});

test("Snapshot exports only selected mail fields and resolvable message links", () => {
  const q = message("q", true, "Budget?\n" + receiptRequest);
  const t = thread(
    q,
    message("r", false, "Dot received this."),
    message("a", false, "$320.", {
      parent: q.mid,
      delivery: "internal",
      refs: [q.mid],
    }),
  );
  Object.assign(t, {
    draft: "draft-private",
    threadId: "internal",
    archived: true,
  });
  const state = {
    threads: [t, { ...thread(), id: "unsent", draft: "draft-private" }],
    csrf: "private",
    owner: "private",
    attempts: ["internal"],
  };
  const desk = {
    notes: ["a", "missing", "r"],
    stacks: [
      {
        id: "day",
        date: at(6, 0),
        messages: ["q", "a", "missing"],
        extra: "internal",
      },
      { id: "empty", date: at(1, 0), messages: ["r"] },
    ],
  };
  const snapshot = JSON.parse(
    JSON.stringify(history.exportHistory(state, desk, cleanText, ack)),
  );
  assert.deepEqual(snapshot, {
    v: 1,
    format: "dotmail-history",
    threads: [
      {
        id: "t",
        title: "Location budget",
        label: "",
        action: false,
        unread: false,
        pinned: false,
        archived: true,
        messages: [
          { id: "q", date: at(6), mine: true, text: "Budget?" },
          { id: "a", date: at(6), mine: false, text: "$320." },
        ],
      },
    ],
    notes: ["a"],
    stacks: [{ id: "day", date: at(6, 0), messages: ["q", "a"] }],
  });
});

test("Recap prompts prioritize recent excerpts, stay within the server limit and preserve Unicode", () => {
  const rows = Array.from({ length: 30 }, (_, i) => ({
    date: at(9) - i,
    t: thread(),
    q: "Question " + i + "\u0001" + "x".repeat(600),
    a: "x".repeat(998) + "🌜🌜",
  }));
  const text = history.prompt(rows);
  assert.ok(text.length <= 6000);
  assert.ok(text.isWellFormed());
  assert.doesNotMatch(text, /\u0001|Question 29/);
  assert.ok(text.includes("Question 0"));
  assert.ok(
    text.indexOf("Question 1") >= 0 &&
      text.indexOf("Question 1") < text.indexOf("Question 0"),
  );
});

test("Offline examples span multiple years and have stable, unique links including archived mail", () => {
  assert.doesNotMatch(source, /\b(fetch|localStorage|XMLHttpRequest)\b/);
  const { threads } = history.examples();
  const { items, byId } = history.exchanges(threads, cleanText, ack);
  assert.ok(history.buckets(items, 3).length >= 2);
  assert.ok(items.some((row) => row.t.archived));
  assert.equal(byId.size, threads.flatMap((t) => t.messages).length);
  const budget = items.find((row) => row.a.includes("$320"));
  assert.ok(budget.later);
  assert.equal(
    history
      .exchanges(history.examples().threads, cleanText, ack)
      .byId.get(budget.id).a,
    budget.a,
  );
});

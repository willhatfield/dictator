// Optional, isolated DOM check. Only a new headless Chrome profile and a local
// document, over anonymous pipes. Never connect to a running browser, post a
// keystroke, read a user's clipboard, or request macOS accessibility access.
const { spawn } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const assert = require("node:assert/strict");

const chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
fs.accessSync(chrome, fs.constants.X_OK);
const folder = fs.mkdtempSync(path.join(os.tmpdir(), "dictator-editor-fixture-"));
const child = spawn(chrome, [
  "--headless", "--disable-gpu", "--user-data-dir=" + folder, "--remote-debugging-pipe",
  "--no-first-run", "--no-default-browser-check", "--disable-extensions",
  "--disable-background-networking", "--disable-sync", "--disable-default-apps",
  "--disable-notifications", "--disable-component-update", "--disable-breakpad",
  "--disable-client-side-phishing-detection", "--disable-domain-reliability",
  "--disable-features=MediaRouter,OptimizationHints,Translate",
  "--use-mock-keychain", "--password-store=basic", "--mute-audio",
  "--host-resolver-rules=MAP * ~NOTFOUND", "about:blank"
], { stdio: ["ignore", "ignore", "inherit", "pipe", "pipe"] });

let sequence = 0, buffer = "", sessionId;
const pending = new Map();
const timeout = setTimeout(() => {
  child.kill();
  process.exitCode = 1;
}, 20000);
child.on("exit", () => {
  clearTimeout(timeout);
  for (const request of pending.values()) request.reject(new Error("Browser stopped early"));
  fs.rmSync(folder, { recursive: true, force: true, maxRetries: 3 });
});
child.stdio[4].setEncoding("utf8");
child.stdio[4].on("data", chunk => {
  buffer += chunk;
  for (let index; (index = buffer.indexOf("\0")) !== -1;) {
    const message = JSON.parse(buffer.slice(0, index));
    buffer = buffer.slice(index + 1);
    const request = pending.get(message.id);
    if (!request) continue;
    pending.delete(message.id);
    if (message.error) request.reject(new Error(message.error.message));
    else request.resolve(message.result);
  }
});

function send(method, params = {}) {
  const id = ++sequence;
  return new Promise((resolve, reject) => {
    pending.set(id, { resolve, reject });
    child.stdio[3].write(JSON.stringify({ id, method, params, sessionId }) + "\0");
  });
}
async function evaluate(expression) {
  const response = await send("Runtime.evaluate", { expression, returnByValue: true });
  if (response.exceptionDetails) throw new Error(response.exceptionDetails.exception.description);
  return response.result.value;
}
async function focused() {
  const { nodes } = await send("Accessibility.getFullAXTree");
  const relevant = nodes.filter(n => n.properties?.some(p => p.name === "focused" && p.value.value));
  const node = relevant.find(n => n.role.value !== "RootWebArea");
  assert.ok(node, "The fixture needs a focused control");
  const editable = node.properties.find(p => p.name === "editable")?.value.value;
  return { id: node.nodeId, role: node.role.value, editable };
}
async function check() {
  const { targetId } = await send("Target.createTarget", { url: "about:blank" });
  ({ sessionId } = await send("Target.attachToTarget", { targetId, flatten: true }));
  await send("Accessibility.enable");
  await evaluate('document.body.innerHTML = \'<button id="send">Send</button><div id="prompt-textarea" class="ProseMirror" contenteditable="true" aria-label="Ask anything"><p><br></p></div><input id="second">\';' +
    'window.box = document.getElementById("prompt-textarea"); box.focus();');
  const empty = await focused();
  assert.equal(empty.editable, "richtext");
  console.log("Empty editable", empty.role, empty.editable);
  await send("Input.insertText", { text: "Dictator." });
  assert.equal(await evaluate("box.textContent"), "Dictator.");
  await evaluate('box.innerHTML = "<p>One <strong>two</strong></p><p>Three.</p>";' +
    'getSelection().collapse(box.querySelector("strong").firstChild, 2)');
  const nested = await focused();
  assert.equal(empty.id, nested.id);
  await send("Input.insertText", { text: "!" });
  assert.equal(await evaluate('box.querySelector("strong").textContent'), "tw!o");
  console.log("Nested cursor stayed with its original editor");
  await evaluate('const replacement = box.cloneNode(true); box.replaceWith(replacement);' +
    'window.box = replacement; box.focus(); getSelection().collapse(box.querySelector("strong").firstChild, 3);');
  const remounted = await focused();
  assert.notEqual(empty.id, remounted.id);
  assert.equal(remounted.editable, "richtext");
  console.log("A replacement with the same DOM id got a different accessibility identity");
  await evaluate('document.getElementById("second").focus()');
  const other = await focused();
  assert.notEqual(other.id, remounted.id);
  assert.equal(other.role, "textbox");
  await evaluate('document.getElementById("send").focus()');
  const button = await focused();
  assert.equal(button.role, "button");
  assert.equal(button.editable, undefined);
  console.log("Independent text box and non-editable button distinguished");
  await evaluate('box.focus(); getSelection().collapse(box.querySelector("strong").firstChild, 3)');
  assert.equal((await focused()).id, remounted.id);
  await send("Input.insertText", { text: "X" });
  assert.equal(await evaluate('box.querySelector("strong").textContent'), "tw!Xo");
  assert.equal(await evaluate('document.getElementById("second").value'), "");
  console.log("Returning from the button preserved the requested insertion position");
  await evaluate('box.outerHTML = "<textarea id=prompt-textarea></textarea>";' +
    'window.box = document.getElementById("prompt-textarea"); box.focus()');
  const simple = await focused();
  assert.equal(simple.role, "textbox");
  assert.notEqual(simple.id, remounted.id);
  await send("Input.insertText", { text: "Second sentence. " });
  assert.equal(await evaluate("box.value"), "Second sentence. ");
  console.log("Plain text area preserved sentence spacing");
  console.log("Chrome local DOM fixture passed. macOS delivery was not exercised.");
}
check().catch(err => { process.exitCode = 1; console.error(err); }).finally(async () => {
  sessionId = undefined;
  if (child.exitCode === null && !child.signalCode) {
    try { await send("Browser.close"); } catch { child.kill(); }
  }
});

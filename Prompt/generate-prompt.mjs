// Builds the system prompts a cloud model gets, from the library spec the Swift package exports: the whole
// library's, for a drawn mark (system-prompt.txt), and a small one for a written word's panel (panel-prompt.txt),
// made the same way from only the components a panel needs and the options' `panel` section.
//
//   node generate-prompt.mjs            write ../Sources/OrphneOpenUI/Resources/system-prompt.txt, panel-prompt.txt
//                                       and their inputs file
//   node generate-prompt.mjs --check    exit 1 if the committed prompt is not what this would write
//   node generate-prompt.mjs --stdout   print the prompt and write nothing
//
// The Swift SDK has no prompt generator, so the prompt comes from lang-core's generateSystemPrompt, which reads
// the same spec (openui-spec.json, kept current by the package's spec test). The library is static, so this
// runs at build time and the result is committed. The package's tests fail when the committed prompt is stale.
//
// Install with scripts off (the .npmrc here does it): `npm install`. Nothing here uses the network.

import { createHash } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

// lang-core's runtime telemetry is opt-in. These make sure it stays off whatever the environment says.
process.env.DO_NOT_TRACK = "1";
process.env.OPENUI_TELEMETRY_DISABLED = "1";
delete process.env.OPENUI_RUNTIME_TELEMETRY_ENABLED;

const here = dirname(fileURLToPath(import.meta.url));
const resources = join(here, "..", "Sources", "OrphneOpenUI", "Resources");
const paths = {
  spec: join(resources, "openui-spec.json"),
  options: join(here, "prompt-options.json"),
  generator: fileURLToPath(import.meta.url),
  prompt: join(resources, "system-prompt.txt"),
  panel: join(resources, "panel-prompt.txt"),
  inputs: join(resources, "system-prompt.inputs.json"),
};

const sha256 = (path) => createHash("sha256").update(readFileSync(path)).digest("hex");
const langCoreVersion = JSON.parse(
  readFileSync(join(here, "node_modules", "@openuidev", "lang-core", "package.json"), "utf8"),
).version;

const { generateSystemPrompt } = await import("@openuidev/lang-core");

const spec = JSON.parse(readFileSync(paths.spec, "utf8"));
const options = JSON.parse(readFileSync(paths.options, "utf8"));
const prompt =
  generateSystemPrompt({
    library: spec,
    promptOptions: {
      preamble: options.preamble.join("\n"),
      additionalRules: options.rules,
      examples: options.examples.map((lines) => lines.join("\n")),
      editMode: true, // answer with a patch for mergeStatements
      bindings: true, // $variables
      toolCalls: false, // no Query or Mutation: nothing here calls a tool
      builtinFunctions: false, // @Sum, @Count... are for data apps
    },
  }) + "\n";

// A written word's panel: the same generator over the few components a panel is made of. No edit-mode section:
// the reply only adds, and its rules say how root is written.
const few = new Set(options.panel.components);
const panelWhole = generateSystemPrompt({
  library: {
    ...spec,
    components: Object.fromEntries(Object.entries(spec.components).filter(([name]) => few.has(name))),
    componentGroups: spec.componentGroups
      .map((group) => ({ ...group, components: group.components.filter((name) => few.has(name)) }))
      .filter((group) => group.components.length > 0),
  },
  promptOptions: {
    preamble: options.panel.preamble.join("\n"),
    additionalRules: options.panel.rules,
    examples: options.panel.examples.map((lines) => lines.join("\n")),
    editMode: false,
    bindings: true,
    toolCalls: false,
    builtinFunctions: false,
  },
});

// lang-core always adds its advice for whole apps: write root first, pick tables for comparisons. A panel is
// written leader first, so each fader can be shown as its line arrives, and root last. Those sections are taken
// out by their headings, and so are the syntax rules a panel never uses. If lang-core renames one, this stops
// here and nothing is written.
function without(text, from, to) {
  const start = text.indexOf(from);
  const end = to === null ? text.length : text.indexOf(to, start + from.length);
  if (start < 0 || end < 0) throw new Error(`panel prompt: lang-core no longer has "${start < 0 ? from : to}"`);
  return text.slice(0, start) + text.slice(end);
}
let panelText = without(panelWhole, "## Hoisting & Streaming (CRITICAL)", "## Examples");
const rulesAt = panelText.indexOf("## Important Rules");
const ownRules = options.panel.rules.map((rule) => `- ${rule}`).join("\n");
if (rulesAt < 0 || !panelText.endsWith(ownRules)) throw new Error("panel prompt: lang-core's closing sections moved");
panelText = panelText.slice(0, rulesAt) + "## Rules\n\n" + ownRules;
for (const unused of options.panel.unusedSyntax) {
  const line = panelText.split("\n").find((candidate) => /^\d+\. /.test(candidate) && candidate.includes(unused));
  if (!line) throw new Error(`panel prompt: no syntax rule mentions "${unused}"`);
  panelText = panelText.replace(line + "\n", "");
}
let kept = 0;
panelText = panelText
  .split("\n")
  .map((line, index, lines) => {
    const inSyntax = lines.slice(0, index).lastIndexOf("## Syntax Rules") > lines.slice(0, index).lastIndexOf("## Component Signatures");
    return inSyntax && /^\d+\. /.test(line) ? line.replace(/^\d+/, String(++kept)) : line;
  })
  .join("\n");
const panelPrompt = panelText + "\n";

// What the prompt was built from. The Swift tests compare these hashes with the files, so a stale prompt fails
// there even on a machine with no Node.
const inputs =
  JSON.stringify(
    {
      langCore: langCoreVersion,
      spec: sha256(paths.spec),
      options: sha256(paths.options),
      generator: sha256(paths.generator),
    },
    null,
    2,
  ) + "\n";

const mode = process.argv[2] ?? "";
if (mode === "--stdout") {
  process.stdout.write(prompt);
} else if (mode === "--stdout-panel") {
  process.stdout.write(panelPrompt);
} else if (mode === "--check") {
  const stale = [];
  if (readFileSync(paths.prompt, "utf8") !== prompt) stale.push("system-prompt.txt");
  if (readFileSync(paths.panel, "utf8") !== panelPrompt) stale.push("panel-prompt.txt");
  if (readFileSync(paths.inputs, "utf8") !== inputs) stale.push("system-prompt.inputs.json");
  if (stale.length) {
    console.error(`Stale: ${stale.join(", ")}. Run \`npm run generate\` in Packages/OrphneOpenUI/Prompt and commit.`);
    process.exit(1);
  }
  console.log(
    `The committed prompts are current (${prompt.length} and ${panelPrompt.length} characters, lang-core ${langCoreVersion}).`,
  );
} else if (mode === "") {
  writeFileSync(paths.prompt, prompt);
  writeFileSync(paths.panel, panelPrompt);
  writeFileSync(paths.inputs, inputs);
  console.log(
    `Wrote system-prompt.txt (${prompt.length} characters) and panel-prompt.txt (${panelPrompt.length} characters, lang-core ${langCoreVersion}).`,
  );
} else {
  console.error(`Unknown option ${mode}. Use --check, --stdout, --stdout-panel or nothing.`);
  process.exit(2);
}

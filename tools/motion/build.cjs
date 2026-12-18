// Only needed to update the vendored browser helper. From this directory run
// npm ci --ignore-scripts && npm run build. The Swift build stays offline.
const {buildSync} = require("esbuild");
const {readFileSync} = require("node:fs");
const {join} = require("node:path");
const {version} = require("twgl.js/package.json");
const license = readFileSync(require.resolve("twgl.js/LICENSE.md"), "utf8").trim();
buildSync({
  stdin: {contents: 'export {createProgramInfo, setUniforms} from "twgl.js"', resolveDir: __dirname},
  outfile: join(__dirname, "../../Sources/WingmirrorPanel/Resources/web/sdk/twgl.min.js"),
  bundle: true, format: "iife", globalName: "wmTWGL", minify: true,
  target: "safari17", legalComments: "none",
  banner: {js: "/*! TWGL.js " + version + " · https://github.com/greggman/twgl.js\n" + license + "\n*/"}
});

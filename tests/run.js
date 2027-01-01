const { WASI } = require("wasi"), fs = require("fs"), [file, ...args] = process.argv.slice(2);
const w = new WASI({ version: "preview1", args: [file, ...args], env: {}, returnOnExit: true });
process.exitCode = w.start(new WebAssembly.Instance(new WebAssembly.Module(fs.readFileSync(file)), w.getImportObject()));

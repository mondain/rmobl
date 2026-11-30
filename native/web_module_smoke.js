// Loads the browser module under Node and round-trips an announce through it.
const assert = require('node:assert');
const path = require('node:path');

// Older Emscripten releases try to fetch() the .wasm file by path under Node
// 18 and newer. Without fetch they read it from disk.
delete globalThis.fetch;

require(path.resolve(process.argv[2]))().then((module) => {
  const packet = module._malloc(500);
  const own = module._malloc(16);
  const heard = module._malloc(16);
  const bytes = (address, size) =>
    Buffer.from(module.HEAPU8.slice(address, address + size));

  assert.strictEqual(module._rmobl_node_start(), 1);
  assert.strictEqual(module._rmobl_node_destination(own), 1);
  const size = module._rmobl_node_announce(1700000000, packet, 500);
  assert.ok(size > 0 && size <= 500);
  assert.strictEqual(module._rmobl_node_read_announce(packet, size, heard), 1);
  assert.deepStrictEqual(bytes(heard, 16), bytes(own, 16));
}).catch((error) => {
  console.error(error);
  process.exit(1);
});

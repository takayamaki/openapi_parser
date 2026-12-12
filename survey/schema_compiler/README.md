# Survey: compiling a schema into a validator tree

This directory is a survey, not part of the gem.
Nothing under `lib/` is changed.

`compiler.rb` reads an `OpenAPIParser::Schemas::Schema` once and builds a tree of small validator objects.
Each node responds to `call(value)` and returns an error or `nil`.
The goal is to see whether the current validator can be replaced by this shape without changing its behavior, and how much faster it is.

Only `coerce_value: false` (the default) is covered.
`unevaluatedProperties`, `unevaluatedItems`, `$dynamicRef`, `$dynamicAnchor` and `discriminator` are refused at compile time.

## Scripts

Run them from this directory with the gem's `lib` on the load path.

| Script | What it does |
|---|---|
| `equiv.rb` | Breaks the records of docs A and B in many ways and checks that the compiled tree gives the same result as `SchemaValidator`, down to the error class and message |
| `suite.rb` | Runs the JSON Schema Test Suite (draft2020-12, without `optional/`) through both and compares them |
| `ref_order.rb` | `$ref` with a sibling keyword: when both fail, the one with `type` reports first |
| `bench2.rb` | Time and allocations of both on docs A to D and on the suite tests |
| `serve-remotes.ts` | Serves the suite's `remotes/` at `http://localhost:1234/`, which the suite expects (Bun) |

```sh
ruby -I../../lib equiv.rb
ruby -I../../lib ref_order.rb

export JSON_SCHEMA_TEST_SUITE=/path/to/JSON-Schema-Test-Suite
bun serve-remotes.ts &
ruby -I../../lib suite.rb
ruby -I../../lib bench2.rb
ruby --yjit -I../../lib bench2.rb
```

`suite.rb` wraps each schema in an OpenAPI 3.1.0 document at `#/components/schemas/Target`.
A `$ref` starting with `#` is rewritten to start from there, so that it points into the schema.
Both validators get the same rewritten schema.

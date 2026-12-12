# Two documents: A (the earlier one) and B (refs, oneOf, formats, enum).
def doc_a
  item = { "type" => "object", "required" => ["id"], "properties" => {
    "id" => { "type" => "integer" }, "name" => { "type" => "string", "maxLength" => 50 },
    "tags" => { "type" => "array", "items" => { "type" => "string" } },
    "owner" => { "allOf" => [{ "type" => "object", "properties" => { "login" => { "type" => "string" } } }] } } }
  doc = { "openapi" => "3.1.0", "info" => { "title" => "t", "version" => "1" }, "paths" => {},
          "components" => { "schemas" => { "List" => { "type" => "array", "items" => item } } } }
  s = OpenAPIParser.parse(doc, strict_reference_validation: false).components.schemas["List"]
  v = Array.new(200) { |i| { "id" => i, "name" => "n#{i}", "tags" => %w[a b c], "owner" => { "login" => "x" } } }
  [s, v]
end

def doc_b(sibling = false)
  schemas = {
    "Address" => { "type" => "object", "required" => ["city"], "properties" => {
      "city" => { "type" => "string" }, "zip" => { "type" => "string", "pattern" => "^[0-9]{3}-[0-9]{4}$" } },
      "additionalProperties" => false },
    "Cat" => { "type" => "object", "required" => ["kind"], "properties" => { "kind" => { "const" => "cat" }, "lives" => { "type" => "integer", "minimum" => 0 } } },
    "Dog" => { "type" => "object", "required" => ["kind"], "properties" => { "kind" => { "const" => "dog" }, "bark" => { "type" => "boolean" } } },
    "User" => { "type" => "object", "required" => %w[id email], "properties" => {
      "id" => { "type" => "string", "format" => "uuid" },
      "email" => { "type" => "string", "format" => "email" },
      "created_at" => { "type" => "string", "format" => "date-time" },
      "role" => { "type" => "string", "enum" => %w[admin member guest] },
      "score" => { "type" => ["number", "null"] },
      "address" => (sibling ? { "$ref" => "#/components/schemas/Address", "maxProperties" => 5 } : { "$ref" => "#/components/schemas/Address" }),
      "pet" => { "oneOf" => [{ "$ref" => "#/components/schemas/Cat" }, { "$ref" => "#/components/schemas/Dog" }] },
      "meta" => { "type" => "object", "additionalProperties" => { "type" => "string" } } } },
    "Users" => { "type" => "array", "items" => { "$ref" => "#/components/schemas/User" } }
  }
  doc = { "openapi" => "3.1.0", "info" => { "title" => "t", "version" => "1" }, "paths" => {}, "components" => { "schemas" => schemas } }
  s = OpenAPIParser.parse(doc, strict_reference_validation: false).components.schemas["Users"]
  v = Array.new(200) do |i|
    { "id" => "123e4567-e89b-12d3-a456-42661417#{format('%04d', i)}", "email" => "u#{i}@example.com",
      "created_at" => "2026-12-01T10:00:00Z", "role" => "member", "score" => (i.even? ? 1.5 : nil),
      "address" => { "city" => "Tokyo", "zip" => "100-0001" },
      "pet" => (i.even? ? { "kind" => "cat", "lives" => 9 } : { "kind" => "dog", "bark" => true }),
      "meta" => { "a" => "x", "b" => "y" } }
  end
  [s, v]
end

# B with a keyword next to $ref (SchemaWithRef)
def doc_c = doc_b(true)

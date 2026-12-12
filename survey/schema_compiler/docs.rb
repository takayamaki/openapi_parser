# Documents for the comparisons: A (the earlier one), B (refs, oneOf, formats, enum),
# C (B with a keyword next to $ref) and D (the keywords added later).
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

# D: the keywords added in this round (patternProperties, propertyNames, if/then/else,
# dependentSchemas, contains/maxContains, $ref with a sibling).
def doc_d
  schemas = {
    "Item" => { "type" => "object", "required" => %w[sku qty], "properties" => {
      "sku" => { "type" => "string" }, "qty" => { "type" => "integer", "minimum" => 1 }, "gift" => { "type" => "boolean" } } },
    "Order" => {
      "type" => "object", "required" => %w[id kind items],
      "properties" => {
        "id" => { "type" => "string", "pattern" => "^ord-[0-9]+$" },
        "kind" => { "enum" => %w[retail wholesale] },
        "tax_id" => { "type" => "string" },
        "discount" => { "type" => "number", "maximum" => 50 },
        "coupon" => { "type" => "string" },
        "items" => { "type" => "array", "minItems" => 1, "items" => { "$ref" => "#/components/schemas/Item", "maxProperties" => 3 },
                     "contains" => { "required" => ["gift"], "properties" => { "gift" => { "const" => true } } },
                     "minContains" => 0, "maxContains" => 2 } },
      "patternProperties" => { "^x-" => { "type" => "string" } },
      "propertyNames" => { "maxLength" => 20 },
      "dependentSchemas" => { "discount" => { "required" => ["coupon"] } },
      "if" => { "properties" => { "kind" => { "const" => "wholesale" } } },
      "then" => { "required" => ["tax_id"] }
    },
    "Orders" => { "type" => "array", "items" => { "$ref" => "#/components/schemas/Order" } }
  }
  doc = { "openapi" => "3.1.0", "info" => { "title" => "t", "version" => "1" }, "paths" => {}, "components" => { "schemas" => schemas } }
  s = OpenAPIParser.parse(doc, strict_reference_validation: false).components.schemas["Orders"]
  v = Array.new(200) do |i|
    order = { "id" => "ord-#{i}", "kind" => (i % 3).zero? ? "wholesale" : "retail",
              "items" => [{ "sku" => "a", "qty" => 1 }, { "sku" => "b", "qty" => 2, "gift" => true }, { "sku" => "c", "qty" => 3, "gift" => false }],
              "x-note" => "n#{i}" }
    order["tax_id"] = "T#{i}" if order["kind"] == "wholesale"
    order.merge!("discount" => 10, "coupon" => "C#{i}") if i.even?
    order
  end
  [s, v]
end

# B with a keyword next to $ref (SchemaWithRef)
def doc_c = doc_b(true)

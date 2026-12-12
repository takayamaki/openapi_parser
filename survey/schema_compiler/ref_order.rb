# frozen_string_literal: true
# $ref with a sibling: when both fail, the one with `type` reports first.
require "openapi_parser"
require_relative "compiler"
OPTS = OpenAPIParser::SchemaValidator::Options.new
schemas = {
  "Short" => { "type" => "string", "maxLength" => 2 },
  "TypedTarget" => { "$ref" => "#/components/schemas/Short", "minLength" => 5 },
  "Untyped" => { "maxLength" => 2 },
  "TypedSibling" => { "$ref" => "#/components/schemas/Untyped", "type" => "string", "minLength" => 5 },
}
doc = { "openapi" => "3.1.0", "info" => { "title" => "t", "version" => "1" }, "paths" => {}, "components" => { "schemas" => schemas } }
root = OpenAPIParser.parse(doc, strict_reference_validation: false)
%w[TypedTarget TypedSibling].each do |name|
  s = root.components.schemas[name]
  cur = begin
    OpenAPIParser::SchemaValidator.validate("abc", s, OPTS)
    nil
  rescue OpenAPIParser::OpenAPIError => e
    e.class.name.split("::").last
  end
  com = OAPCompile::Compiler.new.compile(s).call("abc")&.class&.name&.split("::")&.last
  puts "#{name}: current #{cur} / compiled #{com} / #{cur == com ? 'same' : 'DIFFERENT'}"
end

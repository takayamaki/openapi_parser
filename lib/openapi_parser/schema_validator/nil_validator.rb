class OpenAPIParser::SchemaValidator
  class NilValidator < Base
    include ::OpenAPIParser::SchemaValidator::Enumable

    NULL_TYPE = 'null'.freeze

    # @param [Object] value
    # @param [OpenAPIParser::Schemas::Schema] schema
    def coerce_and_validate(value, schema, _keyword_args = NO_KEYWORDS)
      return [value, nil] if legacy_nullable?(schema)
      # 3.1: `type: "null"` makes nil the only valid value for the schema.
      return check_enum_include(value, schema) if schema.type == NULL_TYPE
      # 3.1: `type: [..., "null"]` lets nil coexist with another primitive.
      return check_enum_include(value, schema) if schema.type.is_a?(Array) && schema.type.include?(NULL_TYPE)
      # A schema without `type` accepts null, as in JSON Schema. `enum` still applies.
      return check_enum_include(value, schema) if schema.type.nil?

      [nil, OpenAPIParser::NotNullError.new(schema.object_reference)]
    end
  end
end

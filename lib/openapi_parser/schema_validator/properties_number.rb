class OpenAPIParser::SchemaValidator
  module PropertiesNumber
    # check minProperties and manProperties value by schema
    # @param [Object] value
    # @param [OpenAPIParser::Schemas::Schema] schema
    def check_properties_number(value, schema)
      include_properties_num = schema.minProperties || schema.maxProperties
      return [value, nil] unless include_properties_num

      error = properties_number_error(value, schema)
      error ? [nil, error] : [value, nil]
    end

    private

      # @return [OpenAPIParser::OpenAPIError, nil]
      def properties_number_error(value, schema)
        reference = schema.object_reference

        if schema.minProperties && (value.size < schema.minProperties)
          return OpenAPIParser::LessThanMinProperties.new(value, reference)
        end

        if schema.maxProperties && (value.size > schema.maxProperties)
          return OpenAPIParser::MoreThanMaxProperties.new(value, reference)
        end
        nil
      end
  end
end
